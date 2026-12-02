#!/usr/bin/env python3
"""SA2 segment-11 rewrite engine.

Starts from experiments/sa2/harden2/<name>.sa2 and applies the four mandatory
utilization rules, verifying every accepted candidate by expand + sa check +
runtime probe.  Nothing is written to sa_std: the candidate .sa2 lives in
experiments/sa2/util/ and expansion output goes to a temp file beside the
original source (so relative @import paths resolve).

Usage:
  rewrite.py plan   <name>            # list candidate edits, apply none
  rewrite.py run    <name> <out.sa2>  # apply accepted edits, write result
"""
import os
import re
import subprocess
import sys
from collections import defaultdict

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../../.."))
EXP = os.path.join(ROOT, "experiments/sa2/out/sa2expand")
SA = os.path.join(ROOT, "zig-out/bin/sa")
UTIL = os.path.join(ROOT, "experiments/sa2/util")
HARDEN2 = os.path.join(ROOT, "experiments/sa2/harden2")

SRC = {
    "hashmap": ("sa_std/collections/hashmap/hashmap.sa", "map_next_capacity(17)"),
    "binary_heap": ("sa_std/collections/heap/binary_heap.sa", "binary_heap_next_capacity(17)"),
    "vec_deque": ("sa_std/collections/deque/vec_deque.sa", "vec_deque_next_capacity(17)"),
}

LABEL = re.compile(r"^L[A-Za-z0-9_%]+:\s*$")
BR = re.compile(r"^\s*br\s+(\S+)\s*->\s*(\S+)\s*,\s*(\S+)\s*$")
JMP = re.compile(r"^\s*jmp\s+(\S+)\s*$")
FUNC = re.compile(r"^@(?:export\s+)?([A-Za-z_]\w*)\s*\(")
MACRO = re.compile(r"^\s*\[MACRO\]")
END_MACRO = re.compile(r"^\s*\[END_MACRO\]")
ASSIGN = re.compile(r"^\s*([A-Za-z_]\w*)\s*=\s*(.*?)\s*$")
BANG = re.compile(r"^\s*!([A-Za-z_]\w*)\s*$")
TERM = re.compile(r"^\s*(return|ret|panic)\b")
OPS = re.compile(r"(?<![<>=!])([+\-*/%&^|]|<<|>>|==|!=|<=|>=|<|>)(?![=])")
CALL = re.compile(r"\bcall\s+@[A-Za-z_]\w*\s*\(")
# Segment 13: `u`-prefixed unsigned operators are single tokens, lexed before
# the generic identifier rule (same rule as expand.zig next()).
UOP = re.compile(r"u<=|u>=|u<|u>|u/|u%")

OPS_SET = {"add", "sub", "mul", "sdiv", "srem", "eq", "ne", "slt", "sle",
           "sgt", "sge", "udiv", "urem", "ult", "ule", "ugt", "uge", "and",
           "or", "xor", "shl", "shr", "bitcast", "ptr_add", "load", "store",
           "stack_alloc", "alloc", "call", "take", "neg", "not", "as", "zext", "sext"}

# Segment 12: bitwise SA opcode forms that now have an SA2 expression-layer
# counterpart (verified against sa_std in expand.zig opInstr / SA2-DESIGN §25).
# Only these five are translated; every other opcode stays verbatim.
BITWISE_INFIX = {"and": "&", "or": "|", "xor": "^", "shl": "<<", "shr": ">>"}
BITWISE_OPCODE = re.compile(r"^(and|or|xor|shl|shr)\s+(\S+)\s*,\s*(\S+)\s*$")

# Segment 13: unsigned SA opcode forms with an SA2 expression-layer counterpart
# (verified against sa_std in expand.zig opInstr / SA2-DESIGN §29). The SA2
# surface is one uniform rule: prefix `u` to the signed operator symbol.
UNSIGNED_INFIX = {"ult": "u<", "ule": "u<=", "ugt": "u>", "uge": "u>=",
                  "udiv": "u/", "urem": "u%"}
UNSIGNED_OPCODE = re.compile(r"^(ult|ule|ugt|uge|udiv|urem)\s+(\S+)\s*,\s*(\S+)\s*$")

# Segment 17: signed arithmetic / signed comparison opcode forms have SA2
# infix counterparts from phases 3/6 (add->+, mul->*, eq->==, ult handled
# above, ...).  Generated SLA SA emits `tmp_N = mul a, b` rather than infix;
# without this translation such a line cannot serve as an R1 fold consumer.
# This is a mechanical opcode->infix spelling change only — no new operator,
# no new SA instruction, no semantics change.
SIGNED_INFIX = {"add": "+", "sub": "-", "mul": "*", "sdiv": "/", "srem": "%",
                "eq": "==", "ne": "!=", "slt": "<", "sle": "<=", "sgt": ">", "sge": ">="}
SIGNED_OPCODE = re.compile(
    r"^(add|sub|mul|sdiv|srem|eq|ne|slt|sle|sgt|sge)\s+(\S+)\s*,\s*(\S+)\s*$")


def opcode_to_infix(s):
    """`op a, b` -> `a <sym> b` for mapped opcode forms; else None."""
    t = s.strip()
    m = BITWISE_OPCODE.match(t)
    if m:
        return "%s %s %s" % (m.group(2), BITWISE_INFIX[m.group(1)], m.group(3))
    m = UNSIGNED_OPCODE.match(t)
    if m:
        return "%s %s %s" % (m.group(2), UNSIGNED_INFIX[m.group(1)], m.group(3))
    m = SIGNED_OPCODE.match(t)
    if m:
        return "%s %s %s" % (m.group(2), SIGNED_INFIX[m.group(1)], m.group(3))
    return None


def sa2_expr_text(s):
    """Return an SA2 spelling of `s` (bitwise/unsigned opcode -> infix), or None."""
    t = s.strip()
    bi = opcode_to_infix(t)
    if bi is not None:
        return bi
    return t if is_sa2_expr(t) else None


# ---- Segment 14: evaluation-order-safe temp-chain folding -----------------
#
# Folding `p = E` into a later `c = F(p, ...)` moves E from the producer line
# to the consumer line.  That is safe iff every line strictly between them is
# *transparent*: moving E across it cannot change E's value nor when E runs.
# An intervening line is transparent only when ALL of these hold:
#
#   1. it is not a control-flow boundary (label / br / jmp / return / ret /
#      panic / structured if/while/for/else / brace) — folding across a
#      boundary moves the computation into a different basic block;
#   2. it contains no `call` and no state-changing opcode (store / alloc /
#      stack_alloc / load / transfer / take / phi) — a call can observe or
#      mutate state, and a store/load can change the memory E reads;
#   3. if it is an assignment `x = ...`, x is not an operand of E — a
#      redefinition of an operand would change E's value;
#   4. if it is a release `!x`, x is not an operand of E — releasing an
#      operand before E is computed would be a use-after-release;
#   5. its RHS is a recognised pure form (SA2 infix expression, or a plain
#      literal/identifier with an optional `as <type>` cast).  A blank line or
#      comment is also transparent.
#
# Anything not explicitly vetted is NOT transparent: we keep the pair
# unfolded instead of guessing.  This predicate is the static half of the
# guarantee; every accepted fold still goes through full verification
# (expand + sa check + behavior probe).

CTRL_FLOW = re.compile(r"^\s*(if|while|for|else)\b|^\s*[{}]\s*$|^\s*L[A-Za-z0-9_%]+:\s*$")
STATE_OP = re.compile(
    r"\b(store|alloc|stack_alloc|load|transfer|take|phi|br_null|panic|ret|return|br|jmp|call)\b"
)
PURE_CAST = re.compile(r"^-?\w+(?:\s+as\s+\w+)?$")
# Segment 17: a literal producer has no operands, no call and no state — its
# value is the same immediate at every program point, so it may be duplicated
# into every consumer (multi-use fold) without any evaluation-order risk.
LITERAL = re.compile(r"^-?\d+(?:\s+as\s+\w+)?$")


def producer_operands(def_text):
    """Registers read by a producer RHS (SA2 infix / mapped opcode form).

    Returns None when the producer shape is not recognised; the caller must
    then refuse to fold (no guessing).
    """
    t = sa2_expr_text(def_text)
    if t is None:
        return None
    t = UOP.sub(" ", t)              # `u<` is an operator, not the register `u`
    t = CALL.sub("CALLPRIMARY", t)
    return {tok for tok in re.findall(r"[A-Za-z_]\w*", t)
            if tok not in ("as", "CALLPRIMARY")}


def transparent_between(lines, di, ui, operands):
    """True when no line in (di, ui) can change E's value or when E executes."""
    for k in range(di + 1, ui):
        text = lines[k]
        if not effective(text):
            continue
        if CTRL_FLOW.match(text) or STATE_OP.search(text):
            return False
        bm = BANG.match(text)
        if bm:
            if bm.group(1) in operands:
                return False
            continue
        am = ASSIGN.match(text)
        if am:
            if am.group(1) in operands:
                return False
            rhs = am.group(2).strip()
            if sa2_expr_text(rhs) is None and not PURE_CAST.match(rhs):
                return False
            continue
        # Unrecognised effective line: keep unfolded, never guess.
        return False
    return True


def effective(s):
    s = s.strip()
    return bool(s) and not s.startswith("//") and not s.startswith("/*") and not s.startswith("*")


def is_sa2_expr(s):
    """True when s is writable as an SA2 phase-3/4 expression."""
    s = s.strip()
    if not s or s.startswith("//"):
        return False
    if any(x in s for x in ("load ", " as ", "%out", "%in", "take ", "bitcast ", "zext ", "sext ")):
        return False
    # reject legacy SA opcode form `op a, b`
    m = re.match(r"^([A-Za-z_]\w*)\s+", s)
    if m and m.group(1) in OPS_SET:
        return False
    # call(...) is an opaque primary; strip those out before tokenizing
    masked = CALL.sub("CALLPRIMARY", s)
    # A `u`-prefixed operator must not look like `identifier whitespace word`
    # (that shape is reserved for legacy `op a, b` opcodes). Mask it with a
    # non-word placeholder only for this check; keep it intact for tokenizing.
    if re.search(r"[A-Za-z_]\w*\s+\w", UOP.sub("@@", masked)):
        return False
    # `u<=`/`u>=`/`u<`/`u>` and `<<`/`>>` must precede their single-char
    # alternatives so each stays one token (same lexing rule as expand.zig).
    toks = re.findall(r"\d+|u<=|u>=|u<|u>|u/|u%|[A-Za-z_]\w*|<<|>>|==|!=|<=|>=|[+\-*/%<>()?:&|^]", masked)
    if "".join(toks).replace("CALLPRIMARY", "") == "":
        return False
    allowed = set("+-*/%<>()?:&|^") | {"==", "!=", "<=", ">=", "<<", ">>",
                                       "u<", "u<=", "u>", "u>=", "u/", "u%"}
    for t in toks:
        if re.match(r"^\d+$", t) or re.match(r"^[A-Za-z_]\w*$", t):
            continue
        if t not in allowed:
            return False
    return True


def split_regions(lines):
    funcs, macros = [], []
    cur_name, cur = None, []
    in_macro = False
    for i, line in enumerate(lines):
        if MACRO.match(line):
            if cur_name is not None and cur:
                (macros if in_macro else funcs).append((cur_name, cur))
            in_macro = True
            cur_name = line.strip()[MACRO.match(line).end():].strip().split()[0]
            cur = [(i, line)]
            continue
        if in_macro:
            cur.append((i, line))
            if END_MACRO.match(line):
                macros.append((cur_name, cur))
                in_macro, cur_name, cur = False, None, []
            continue
        m = FUNC.match(line)
        if m:
            if cur_name is not None and cur:
                funcs.append((cur_name, cur))
            cur_name, cur = m.group(1), [(i, line)]
        elif cur_name is not None:
            cur.append((i, line))
    if cur_name is not None and cur:
        (macros if in_macro else funcs).append((cur_name, cur))
    return funcs, macros


def blocks(region):
    out, cur_label, cur = [], None, []
    for idx, text in region:
        if LABEL.match(text):
            if cur_label is not None or cur:
                out.append((cur_label, cur))
            cur_label, cur = text.strip().rstrip(":"), [(idx, text)]
        else:
            cur.append((idx, text))
    if cur_label is not None or cur:
        out.append((cur_label, cur))
    return out


def last_eff(body):
    for idx, text in reversed(body):
        if effective(text):
            return idx, text
    return None, None


def exit_of(block):
    idx, last = last_eff(block[1])
    if last is None:
        return ("empty", None)
    jm = JMP.match(last.strip())
    if jm:
        return ("jmp", jm.group(1))
    if TERM.match(last.strip()):
        return ("term", None)
    if BR.match(last.strip()):
        return ("br", None)
    return ("fall", None)


def body_lines(block, drop_labels=True):
    out = []
    for idx, text in block[1]:
        if LABEL.match(text):
            continue
        out.append(text)
    return out


class Harness:
    def __init__(self, name):
        self.name = name
        self.src_rel, self.call = SRC[name]
        self.src = os.path.join(ROOT, self.src_rel)
        self.srcdir = os.path.dirname(self.src)
        self.orig = open(self.src, encoding="utf-8", errors="replace").read().splitlines()

    def probe(self, sa_path):
        p = os.path.join(self.srcdir, "_util_probe_%s.sa" % self.name)
        lines = open(sa_path, encoding="utf-8", errors="replace").read().splitlines()
        probe = ["", "@main() -> i32:", "L_UTIL_PROBE:",
                 "    r = call @%s" % self.call, "    return r", ""]
        open(p, "w", encoding="utf-8").write("\n".join(lines + probe) + "\n")
        try:
            r = subprocess.run([SA, "run", p], capture_output=True)
            return (r.returncode, r.stdout.decode("utf-8", "replace"))
        finally:
            if os.path.exists(p):
                os.remove(p)

    def baseline(self):
        # The handwritten original never changes; recompiling and running it
        # on every candidate verification is the dominant cost for the large
        # files. Cache the one-time result (exit code + stdout).
        if getattr(self, "_baseline_cache", None) is None:
            p = os.path.join(self.srcdir, "_util_orig_%s.sa" % self.name)
            open(p, "w", encoding="utf-8").write("\n".join(self.orig) + "\n")
            try:
                self._baseline_cache = self.probe(p)
            finally:
                if os.path.exists(p):
                    os.remove(p)
        return self._baseline_cache

    def verify(self, lines, tag="cand"):
        sa2 = os.path.join(UTIL, "_util_%s_%s.sa2" % (self.name, tag))
        sa = os.path.join(self.srcdir, "_util_%s_%s.sa" % (self.name, tag))
        open(sa2, "w", encoding="utf-8").write("\n".join(lines) + "\n")
        try:
            r = subprocess.run([EXP, sa2, sa], capture_output=True, text=True)
            if r.returncode != 0:
                return False, "expand: " + r.stderr.strip().splitlines()[-1][:160]
            r = subprocess.run([SA, "check", sa], capture_output=True, text=True)
            chk = (r.stdout + r.stderr).splitlines()
            if r.returncode != 0 or not chk or not chk[0].startswith("check ok"):
                return False, "check: " + (chk[0][:160] if chk else "no output")
            got = self.probe(sa)
            want = self.baseline()
            if got != want:
                return False, "probe: got %s want %s" % (got, want)
            return True, "ok"
        finally:
            for p in (sa2, sa):
                if os.path.exists(p):
                    os.remove(p)


def candidate_edits(lines):
    """Return list of (start, end, new_lines, meta) edits for structuring."""
    funcs, _ = split_regions(lines)
    edits = []
    for fname, region in funcs:
        bl = blocks(region)
        labels = [lab for lab, _ in bl if lab]
        pos = {lab: i for i, lab in enumerate(labels)}
        # map label -> index in bl
        bl_of = {}
        k = 0
        for i, (lab, body) in enumerate(bl):
            if lab:
                bl_of[lab] = i
        for bi, (blab, bbody) in enumerate(bl):
            if not bbody:
                continue
            bidx, blast = last_eff(bbody)
            m = BR.match(blast.strip()) if blast else None
            if not m:
                continue
            cond, T, F = m.groups()
            if T not in bl_of or F not in bl_of:
                continue
            ti, fi = bl_of[T], bl_of[F]
            # only consider arms that are the next two blocks after B
            adjacent = sorted([ti, fi])
            if not (bi + 1 in adjacent and bi + 2 in adjacent):
                continue
            et, etarg = exit_of(bl[ti])
            ef, ftarg = exit_of(bl[fi])
            # condition def immediately before br?
            inline = None
            if bi > 0:
                bpos = [j for j, (idx, _) in enumerate(bbody) if idx == bidx]
                prev = bbody[:bpos[0]] if bpos else bbody[:-1]
                pidx, plast = last_eff(prev)
                pm = ASSIGN.match(plast.strip()) if plast else None
                if pm and pm.group(1) == cond:
                    # Segment 12: a bitwise opcode def can be inlined as an
                    # SA2 infix condition just like an arithmetic def.
                    ctext = sa2_expr_text(pm.group(2))
                    if ctext is not None:
                        inline = (pidx, ctext)
            # collect !cond lines in the involved blocks
            bang_idxs = [idx for idx, txt in bl[ti][1] + bl[fi][1]
                         if BANG.match(txt) and BANG.match(txt).group(1) == cond]
            if inline and bang_idxs:
                # only inline when every !cond is inside the two arms
                pass
            start = bl[bi][1][0][0] if bl[bi][1] else bidx
            end = max(bl[ti][1][-1][0], bl[fi][1][-1][0]) + 1

            def clean(block, drop_jmp_to=None, drop_cond_bang=False):
                out = []
                for idx, txt in block[1]:
                    if LABEL.match(txt):
                        continue
                    jm = JMP.match(txt.strip())
                    if jm and drop_jmp_to and jm.group(1) == drop_jmp_to:
                        continue
                    if BANG.match(txt) and BANG.match(txt).group(1) == cond and drop_cond_bang:
                        continue
                    out.append(txt)
                return out

            # ---- case A: both arms terminate ----
            if et == "term" and ef == "term":
                tb, fb = (bl[ti], bl[fi]) if ti < fi else (bl[fi], bl[ti])
                # preserve source order: then = ti block, else = fi block
                tb, fb = bl[ti], bl[fi]
                drop = bool(inline)
                pre = [txt for idx, txt in bbody if idx != bidx and
                       not (inline and idx == inline[0])]
                ctext = inline[1] if inline else cond
                new = pre + ["    if %s {" % ctext]
                new += ["    " + t if t.startswith("    ") else t for t in clean(tb, drop_cond_bang=drop)]
                new += ["    } else {"]
                new += ["    " + t if t.startswith("    ") else t for t in clean(fb, drop_cond_bang=drop)]
                new += ["    }"]
                edits.append((start, end, new, {"func": fname, "line": bidx + 1,
                                                "kind": "if-else-term", "inline": bool(inline)}))
                continue
            # ---- case B: true arm flows to F ----
            if et in ("jmp", "fall") and etarg == F:
                drop = bool(inline)
                pre = [txt for idx, txt in bbody if idx != bidx and
                       not (inline and idx == inline[0])]
                ctext = inline[1] if inline else cond
                new = pre + ["    if %s {" % ctext]
                new += ["    " + t if t.startswith("    ") else t for t in clean(bl[ti], drop_jmp_to=F, drop_cond_bang=drop)]
                new += ["    }"]
                edits.append((start, end, new, {"func": fname, "line": bidx + 1,
                                                "kind": "if-single-T", "inline": bool(inline)}))
                continue
            # ---- case C: false arm flows to T ----
            if ef in ("jmp", "fall") and ftarg == T:
                pre = [txt for idx, txt in bbody if idx != bidx]
                ctext = "%s == 0" % cond
                new = pre + ["    if %s {" % ctext]
                new += ["    " + t if t.startswith("    ") else t for t in clean(bl[fi], drop_jmp_to=T)]
                new += ["    }"]
                edits.append((start, end, new, {"func": fname, "line": bidx + 1,
                                                "kind": "if-single-F", "inline": False}))
                continue
            # ---- case D: diamond -> both arms to same join ----
            if et in ("jmp", "fall") and ef in ("jmp", "fall") and etarg == ftarg:
                join = etarg
                if join in bl_of and bl_of[join] == max(ti, fi) + 1:
                    drop = bool(inline)
                    pre = [txt for idx, txt in bbody if idx != bidx and
                           not (inline and idx == inline[0])]
                    ctext = inline[1] if inline else cond
                    new = pre + ["    if %s {" % ctext]
                    new += ["    " + t if t.startswith("    ") else t for t in clean(bl[ti], drop_jmp_to=join, drop_cond_bang=drop)]
                    new += ["    } else {"]
                    new += ["    " + t if t.startswith("    ") else t for t in clean(bl[fi], drop_jmp_to=join, drop_cond_bang=drop)]
                    new += ["    }"]
                    edits.append((start, end, new, {"func": fname, "line": bidx + 1,
                                                    "kind": "if-else-diamond", "inline": bool(inline)}))
    # de-overlap: keep edits that do not overlap; prefer earlier
    edits.sort(key=lambda e: e[0])
    chosen, last_end = [], -1
    for e in edits:
        if e[0] >= last_end:
            chosen.append(e)
            last_end = e[1]
    return chosen


def apply_edits(lines, edits):
    out = list(lines)
    for start, end, new, meta in sorted(edits, key=lambda e: -e[0]):
        out[start:end] = new
    return out


def use_indices(lines, region, var, def_idx):
    """Indices in region where var appears as an operand token."""
    out = []
    pat = re.compile(r"(?<![A-Za-z0-9_%])" + re.escape(var) + r"(?![A-Za-z0-9_%])")
    for idx, text in region:
        if idx == def_idx:
            continue
        s = text.strip()
        if not effective(s) or s.startswith("//"):
            continue
        if LABEL.match(s) or BANG.match(text):
            continue
        jm = JMP.match(s)
        br = BR.match(s)
        if jm or br:
            # jump targets are labels, but the condition token is an operand
            if br:
                out.extend([idx] * len(pat.findall(br.group(1))))
            continue
        # Count occurrences, not lines: folding a temp that appears twice on
        # one line would duplicate its definition expression (redundant work
        # in the expanded .sa even though check/probe still pass).
        out.extend([idx] * len(pat.findall(s)))
    return out


def generalized_candidates(lines):
    """R2: wrap non-adjacent single-arm / loop label regions in structured form.

    The wrapped region keeps its internal labels (indented), which SA accepts
    and the expander passes through verbatim; only the outer skeleton becomes
    `if` / `while`.  This is the mechanism that lets the big probe loops become
    structured without flattening them.
    """
    funcs, _ = split_regions(lines)
    edits = []
    for fname, region in funcs:
        bl = blocks(region)
        bl_of = {}
        for i, (lab, body) in enumerate(bl):
            if lab:
                bl_of[lab] = i
        for bi, (blab, bbody) in enumerate(bl):
            if not bbody or bi + 1 >= len(bl):
                continue
            bidx, blast = last_eff(bbody)
            br = BR.match(blast.strip()) if blast else None
            if not br:
                continue
            cond, T, F = br.groups()
            if T not in bl_of or F not in bl_of:
                continue
            ti, fi = bl_of[T], bl_of[F]
            nb = bl[bi + 1][0]
            if not nb:
                continue
            # cond def immediately before br?
            cdef = None
            bpos = [j for j, (idx, _) in enumerate(bbody) if idx == bidx]
            prev = bbody[:bpos[0]] if bpos else []
            pidx, plast = last_eff(prev) if prev else (None, None)
            pm = ASSIGN.match(plast.strip()) if plast else None
            cdef = None
            if pm and pm.group(1) == cond:
                # Segment 12: a bitwise opcode def is inlinable as an SA2
                # infix condition. A loop's cond-recompute line may still
                # assign the removed var (dead but harmless); verification
                # gates every candidate, so no special-casing is needed.
                ctext = sa2_expr_text(pm.group(2))
                if ctext is not None:
                    cdef = (pidx, ctext)
            inline = bool(cdef)
            ctext = cdef[1] if cdef else cond

            def make(bstart, bend, skip_label, is_loop=False):
                body = lines[bstart:bend]
                while body and not effective(body[-1]):
                    body = body[:-1]
                if not body:
                    return None
                # pure cond-recompute line must be safe to duplicate
                recompute = None
                if is_loop and cdef:
                    recompute = lines[cdef[0]].strip()
                    if CALL.search(recompute) or "alloc" in recompute or "store" in recompute:
                        return None
                edit_start = cdef[0] if (inline and cdef) else bidx
                pre = list(lines[edit_start:bstart])
                br_pos = bidx - edit_start
                kw = "while" if is_loop else "if"
                cc = ("%s == 0" % ctext) if is_loop else ctext
                pre[br_pos] = "    %s %s {" % (kw, cc)
                indented = ["    " + t if t.strip() else t for t in body]
                if inline:
                    indented = [t for t in indented
                                if not (BANG.match(t.strip()) and
                                        BANG.match(t.strip()).group(1) == cond)]
                new = pre + indented
                if is_loop and recompute:
                    new += ["    " + recompute]
                new += ["    }"]
                return (edit_start, bend, new, {"func": fname, "line": bidx + 1,
                                                "kind": "loop" if is_loop else "if-single-gen",
                                                "inline": inline, "T": T, "F": F})

            # body is the block right after B; skip/join is a later block
            if nb == F and ti > bi + 1:
                bstart = bl[bi + 1][1][0][0]
                bend = bl[ti][1][0][0]
                # last effective line of body region must flow to T
                body = lines[bstart:bend]
                le = None
                for k in range(len(body) - 1, -1, -1):
                    if effective(body[k]):
                        le = body[k].strip()
                        break
                jm = JMP.match(le) if le else None
                if jm and jm.group(1) == T:
                    e = make(bstart, bend, T)
                    if e:
                        edits.append(e)
                elif jm and jm.group(1) == blab:
                    e = make(bstart, bend, blab, is_loop=True)
                    if e:
                        edits.append(e)
            elif nb == T and fi > bi + 1:
                bstart = bl[bi + 1][1][0][0]
                bend = bl[fi][1][0][0]
                body = lines[bstart:bend]
                le = None
                for k in range(len(body) - 1, -1, -1):
                    if effective(body[k]):
                        le = body[k].strip()
                        break
                jm = JMP.match(le) if le else None
                if jm and jm.group(1) == F:
                    e = make(bstart, bend, F)
                    if e:
                        edits.append(e)
                elif jm and jm.group(1) == blab:
                    e = make(bstart, bend, blab, is_loop=True)
                    if e:
                        edits.append(e)
    # de-overlap
    edits.sort(key=lambda e: e[0])
    chosen, last_end = [], -1
    for e in edits:
        if e[0] >= last_end:
            chosen.append(e)
            last_end = e[1]
    return chosen


def _incoming_edges(region):
    """Count control-flow edges (br + jmp) that target each label in a region.

    A label with >=2 incoming edges is a *shared join* (or a shared loop
    header): more than one branch/loop converges on the same label.  Structuring
    must reuse that one label, never duplicate it into separate arms.
    """
    incoming = defaultdict(int)
    for idx, text in region:
        s = text.strip()
        jm = JMP.match(s)
        if jm:
            incoming[jm.group(1)] += 1
        br = BR.match(s)
        if br:
            incoming[br.group(2)] += 1
            incoming[br.group(3)] += 1
    return incoming


def _incoming_edges_with_fall(region):
    """Like `_incoming_edges`, plus genuine fall-through predecessors.

    A block that ends in a plain assignment / structured if falls through to
    the next labelled block; such an edge is a real predecessor of that join.
    A `br`'s false edge is already counted by `_incoming_edges`, so br blocks
    must not add a second (phantom) fall-through edge (that would inflate the
    pool the way the segment-16 baseline counter did).
    """
    inc = _incoming_edges(region)
    bl = blocks(region)
    for i, (lab, body) in enumerate(bl):
        _, last = last_eff(body)
        if last is None or JMP.match(last.strip()) or BR.match(last.strip()):
            continue
        if i + 1 < len(bl) and bl[i + 1][0]:
            inc[bl[i + 1][0]] += 1
    return inc


def shared_join_candidates(lines):
    """R5 (segment 15): structure a br whose join label is shared.

    Shape handled (the safe, provable one):

        B:   ... cond = E
             br cond -> T, S       # S is a shared join: >=2 incoming edges
        S:   <continuation>        # S is the *immediately next* block
        ...
        T:   <terminal body>       # single incoming edge, ends in return/panic

    Rewrite:

        B:   ... cond = E
             if cond { <terminal body of T> }
        S:   <continuation>        # the SAME label, reused by all other edges
        ...

    The true arm T is moved into an `if`; its terminating instruction stays.
    The false path falls through into S, so the br line disappears and the
    shared join label is preserved verbatim for every other predecessor.  No
    join point is ever duplicated or merged with a different one.

    Strict preconditions (unlisted shapes are refused, never guessed):
      * the false arm S is a shared join (>=2 incoming edges) AND the next
        block after B, so fall-through lands exactly on S;
      * the true arm T has exactly one incoming edge (single-entry), ends in a
        terminator, and contains no internal label and no other control flow;
      * every effective line of T's body is a plain SA/SA2 line (no labels), so
        it can be relocated into the if without losing a jump target.

    Every candidate still goes through the full verify gate (expand + sa check
    + behavior probe); the static predicate only selects what to attempt.
    """
    funcs, _ = split_regions(lines)
    edits = []
    for fname, region in funcs:
        bl = blocks(region)
        bl_of = {lab: i for i, (lab, _) in enumerate(bl) if lab}
        incoming = _incoming_edges(region)
        for bi, (blab, bbody) in enumerate(bl):
            if not bbody:
                continue
            bidx, blast = last_eff(bbody)
            br = BR.match(blast.strip()) if blast else None
            if not br:
                continue
            cond, T, F = br.groups()
            # F must be a shared join and the immediately next block, so the
            # false path falls through onto exactly that label.
            if incoming.get(F, 0) < 2 or bl_of.get(F) != bi + 1:
                continue
            # T must be a single-entry, self-contained terminal block.
            if T not in bl_of or incoming.get(T, 0) != 1:
                continue
            ti = bl_of[T]
            tet, _ = exit_of(bl[ti])
            if tet != "term":
                continue
            tbody = bl[ti][1]
            # blocks() stores the block's own label as tbody[0]; only *extra*
            # labels inside the arm would lose their single textual definition
            # when the arm is relocated, so refuse those.
            if any(LABEL.match(txt) for _, txt in tbody[1:]):
                continue
            # No internal control flow in the moved arm (the only terminator
            # is the last effective line, already checked by exit_of).
            if any(CTRL_FLOW.match(txt) for _, txt in tbody[1:] if effective(txt)):
                continue
            t_idxs = {idx for idx, _ in tbody}
            start = bidx
            end = tbody[-1][0] + 1
            new = []
            for idx, txt in region:
                if idx < start or idx >= end:
                    continue
                if idx == bidx:
                    new.append("    if %s {" % cond)
                    for _, tline in tbody:
                        if not effective(tline) or LABEL.match(tline):
                            continue
                        new.append("    " + tline if tline.startswith("    ") else tline)
                    new.append("    }")
                elif idx in t_idxs:
                    continue
                else:
                    new.append(txt)
            edits.append((start, end, new, {"func": fname, "line": bidx + 1,
                                            "kind": "shared-join-if", "cond": cond,
                                            "join": F, "arm": T,
                                            "incoming": incoming[F]}))
    # Segment 17 (R5 widening): the mirror shape, where the *true* arm T is
    # the shared join and the false arm F is the single-entry next block.
    # Rewrite `br cond -> T, F` into `if cond == 0 { <F body> }` and let the
    # false path fall through into the one shared T label (reused verbatim).
    # Same §35-38 discipline: shared join is never duplicated or merged; F is
    # single-entry, carries no internal labels and no control-flow boundary
    # other than its own last effective line; cond is a plain identifier so
    # `cond == 0` is a phase-3-valid comparison (no operator precedence worry).
    for fname, region in funcs:
        bl = blocks(region)
        bl_of = {lab: i for i, (lab, _) in enumerate(bl) if lab}
        incoming = _incoming_edges_with_fall(region)
        for bi, (blab, bbody) in enumerate(bl):
            if not bbody or bi + 1 >= len(bl):
                continue
            bidx, blast = last_eff(bbody)
            br = BR.match(blast.strip()) if blast else None
            if not br:
                continue
            cond, T, F = br.groups()
            if not re.match(r"^[A-Za-z_]\w*$", cond):
                continue
            if T not in bl_of or incoming.get(T, 0) < 2:
                continue
            if bl_of.get(F) != bi + 1 or incoming.get(F, 0) != 1:
                continue
            fi = bl_of[F]
            fbody = bl[fi][1]
            # F stays in place (only wrapped in the if arm), so its internal
            # labels/structured blocks keep their single textual definition.
            # Refuse a second entry into the middle of F still: incoming==1
            # already guarantees single entry.
            start, end = bidx, fbody[-1][0] + 1
            new = []
            for idx, txt in region:
                if idx < start or idx >= end:
                    continue
                if idx == bidx:
                    new.append("    if %s == 0 {" % cond)
                elif idx in {j for j, _ in fbody}:
                    if LABEL.match(txt):
                        continue
                    new.append("    " + txt if txt.startswith("    ") else txt)
                else:
                    new.append(txt)
            new.append("    }")
            edits.append((start, end, new, {"func": fname, "line": bidx + 1,
                                            "kind": "shared-join-mirror-if",
                                            "cond": cond, "join": T, "arm": F,
                                            "incoming": incoming[T]}))
    edits.sort(key=lambda e: e[0])
    chosen, last_end = [], -1
    for e in edits:
        if e[0] >= last_end:
            chosen.append(e)
            last_end = e[1]
    return chosen


def ternary_candidates(lines):
    """R4: two arms storing the same slot with different values, then joining.

    Replaced by a single `v = cond ? a : b` plus one store, keeping any common
    release/cleanup lines (they must be textually identical in both arms).
    """
    store_re = re.compile(r"^\s*store\s+([A-Za-z_]\w*)\+([^\s,]+)\s*,\s*(.*?)\s+as\s+(\S+)\s*$")
    funcs, _ = split_regions(lines)
    edits = []
    for fname, region in funcs:
        bl = blocks(region)
        bl_of = {lab: i for i, (lab, _) in enumerate(bl) if lab}
        for bi, (blab, bbody) in enumerate(bl):
            if not bbody:
                continue
            bidx, blast = last_eff(bbody)
            br = BR.match(blast.strip()) if blast else None
            if not br or bi + 2 >= len(bl):
                continue
            cond, T, F = br.groups()
            if bl_of.get(T) != bi + 1 or bl_of.get(F) != bi + 2:
                continue

            def parse_arm(block):
                eff = []
                for idx, txt in block[1]:
                    if effective(txt) and not LABEL.match(txt):
                        eff.append((idx, txt))
                if not eff:
                    return None
                last = eff[-1][1].strip()
                jm = JMP.match(last)
                if not jm:
                    return None
                eff = eff[:-1]
                stores = [(idx, store_re.match(txt)) for idx, txt in eff]
                stores = [(idx, m) for idx, m in stores if m]
                if len(stores) != 1:
                    return None
                sidx, sm = stores[0]
                common = [txt.strip() for idx, txt in eff if idx != sidx]
                return sm.group(1), sm.group(3), sm.group(4), common, jm.group(1)

            at = parse_arm(bl[bi + 1])
            af = parse_arm(bl[bi + 2])
            if not at or not af:
                continue
            st, vt, ty, ct, jt = at
            sf, vf, tyf, cf, jf = af
            if st != sf or ty != tyf or ct != cf or jt != jf:
                continue
            if st not in [m.group(1) for _, t in region
                          for m in [re.match(r"^\s*([A-Za-z_]\w*)\s*=\s*stack_alloc\b", t)] if m]:
                continue
            if not (re.match(r"^[A-Za-z_]\w*$|^\d+$", vt.strip()) and
                    re.match(r"^[A-Za-z_]\w*$|^\d+$", vf.strip())):
                continue
            # fresh result name
            k = 0
            while True:
                vname = "util_sel_%d_%d" % (bidx + 1, k)
                if not any(vname in t for _, t in region):
                    break
                k += 1
            start = bidx
            end = bl[bi + 2][1][-1][0] + 1
            # trailing common cleanup from the true arm (same as false arm)
            new = ["    %s = %s ? %s : %s" % (vname, cond, vt.strip(), vf.strip()),
                   "    store %s+0, %s as %s" % (st, vname, ty)]
            new += ["    " + c for c in ct]
            new += ["    jmp %s" % jt]
            edits.append((start, end, new, {"func": fname, "line": bidx + 1,
                                            "kind": "ternary", "slot": st,
                                            "vname": vname}))
    edits.sort(key=lambda e: e[0])
    chosen, last_end = [], -1
    for e in edits:
        if e[0] >= last_end:
            chosen.append(e)
            last_end = e[1]
    return chosen


def fold_candidates(lines):
    """R1 (segment 17): fold a single-def temp into its consumer(s).

    Classes accepted (all verified by expand + sa check + probe):

    * single-use, producer/consumer SA2 expressions — segment 11;
    * single-use with a provably transparent gap — segment 14 (§31-34);
    * multi-use with a literal producer — segment 17.  A literal has no
      operands, no call and no state; its value is path-independent, so
      duplicating it into every consumer cannot change when/what is computed.
      All §31-34 hazards are vacuous (nothing to redefine, release or call).
    * multi-use with a non-literal producer — segment 17, only when EVERY
      (def, use) pair passes the full §31-34 transparency predicate and the
      producer has no call/state.  Unrecognised shapes are refused, never
      guessed (loud refusal).
    """
    funcs, _ = split_regions(lines)
    edits = []
    for fname, region in funcs:
        defs = {}
        for idx, text in region:
            m = ASSIGN.match(text)
            if m and effective(text) and not LABEL.match(text):
                defs.setdefault(m.group(1), []).append(idx)
        for var, dlist in defs.items():
            if len(dlist) != 1 or var in OPS_SET:
                continue
            di = dlist[0]
            dm = ASSIGN.match(lines[di].strip())
            if not dm:
                continue
            # Segment 12/17: opcode forms (`xor a, b`, `mul a, b`, `ult a, b`)
            # are first-class SA2 infix expressions; translate before folding.
            def_text = sa2_expr_text(dm.group(2))
            if def_text is None:
                continue
            uses = use_indices(lines, region, var, di)
            if not uses:
                continue

            # Classify every consumer.  Only an assignment RHS is accepted:
            # a raw `br <expr>` is not lowered by the expander (phase-3
            # condition expansion only applies inside structured if/while),
            # so folding into a br condition would emit invalid SA.  EXPAND
            # macro args, store/call args, ptr_add/load are hard refusals —
            # no guessing.
            consumers = {}
            for ui in set(uses):
                s = lines[ui].strip()
                um = ASSIGN.match(s)
                if um and um.group(1) != var:
                    ct = sa2_expr_text(um.group(2))
                    if ct is None:
                        break
                    consumers[ui] = ("assign", um, ct)
                else:
                    break
            if len(consumers) != len(set(uses)):
                continue

            is_literal = bool(LITERAL.match(dm.group(2).strip()))
            operands = producer_operands(dm.group(2))
            if operands is None:
                continue
            if CALL.search(dm.group(2)) or STATE_OP.search(dm.group(2)):
                # A call/state in the producer cannot be duplicated, and a
                # non-adjacent move across it is unsafe.  Adjacent single-use
                # calls were accepted before (evaluated exactly once); keep
                # that one case.
                if not (len(uses) == 1 and uses[0] == di + 1 and CALL.search(dm.group(2))):
                    continue
            # §31-34 for every non-adjacent, non-literal fold.
            if any(ui - di - 1 > 0 and not is_literal and
                   (CALL.search(consumers[ui][2]) or
                    not transparent_between(lines, di, ui, operands))
                   for ui in consumers):
                continue

            pat = re.compile(r"(?<![A-Za-z0-9_%])" + re.escape(var) + r"(?![A-Za-z0-9_%])")
            changed = {}
            for ui, (_, um_, cons_text) in consumers.items():
                indent = lines[ui][:len(lines[ui]) - len(lines[ui].lstrip())]
                newrhs = pat.sub("(" + def_text + ")", cons_text)
                changed[ui] = indent + um_.group(1) + " = " + newrhs

            bang_idxs = {idx for idx, text in region
                         if BANG.match(text) and BANG.match(text).group(1) == var}
            newlines = []
            for idx, text in region:
                if idx == di or idx in bang_idxs:
                    continue
                newlines.append(changed.get(idx, text))
            start = region[0][0]
            end = region[-1][0] + 1
            new = [t for t in newlines]
            edits.append((start, end, new, {"func": fname, "var": var,
                                            "def": di + 1,
                                            "use": ",".join(str(u + 1) for u in sorted(consumers)),
                                            "kind": "fold", "uses": len(uses),
                                            "literal": is_literal}))
    return edits


def bang_candidates(lines):
    """R3: eligible `!x` (x declared by alloc/call) that can be dropped."""
    funcs, _ = split_regions(lines)
    edits = []
    for fname, region in funcs:
        eligible = set()
        for idx, text in region:
            m = ASSIGN.match(text)
            if m and effective(text):
                rhs = m.group(2)
                if rhs.startswith("alloc ") or rhs.startswith("call "):
                    eligible.add(m.group(1))
        for idx, text in region:
            bm = BANG.match(text)
            if bm and bm.group(1) in eligible:
                new = list(lines)
                del new[idx]
                edits.append((idx, idx + 1, [], {"func": fname, "var": bm.group(1),
                                                 "line": idx + 1, "kind": "bang"}))
    return edits


def run_pass(h, lines, cand_fn, tag, stats):
    """Apply a pass greedily: batch first, fall back to one-at-a-time."""
    cur = list(lines)
    while True:
        cands = cand_fn(cur)
        if not cands:
            break
        trial = apply_edits(cur, cands)
        good, why = h.verify(trial, tag)
        if good:
            stats[tag] += len(cands)
            cur = trial
            continue
        progressed = False
        for c in cands:
            trial2 = cur[:c[0]] + c[2] + cur[c[1]:]
            good2, why2 = h.verify(trial2, tag)
            if good2:
                cur = trial2
                stats[tag] += 1
                progressed = True
                break
        if not progressed:
            break
    return cur


def main():
    cmd = sys.argv[1]
    name = sys.argv[2]
    h = Harness(name)
    base = open(os.path.join(HARDEN2, name + ".sa2"), encoding="utf-8").read().splitlines()
    print("name", name, "base_lines", len(base), "probe", h.baseline())
    stats = {"structure": 0, "general": 0, "ternary": 0, "fold": 0, "bang": 0,
             "shared": 0}
    cur = base
    if cmd == "foldfrom":
        # Segment 13: start from a previous segment's final .sa2 and apply
        # only the R1 fold pass with the newly mapped unsigned opcodes. Same
        # verify gate (expand + sa check + probe); isolates this segment's
        # contribution instead of re-optimising the earlier passes (which
        # changes greedy local optima for R2/R3).
        cur = open(sys.argv[3], encoding="utf-8").read().splitlines()
        cur = run_pass(h, cur, fold_candidates, "fold", stats)
    elif cmd == "sharedfrom":
        # Segment 15: start from the previous segment's terminal .sa2 and add
        # only the shared-merge-label channel. Same verify gate; isolates this
        # segment's R2 contribution instead of re-running the greedy passes.
        cur = open(sys.argv[3], encoding="utf-8").read().splitlines()
        cur = run_pass(h, cur, shared_join_candidates, "shared", stats)
    elif cmd in ("run", "all"):
        cur = run_pass(h, cur, ternary_candidates, "ternary", stats)
        cur = run_pass(h, cur, candidate_edits, "structure", stats)
        cur = run_pass(h, cur, generalized_candidates, "general", stats)
        cur = run_pass(h, cur, shared_join_candidates, "shared", stats)
        cur = run_pass(h, cur, fold_candidates, "fold", stats)
        cur = run_pass(h, cur, bang_candidates, "bang", stats)
    good, why = h.verify(cur, "final")
    print("stats", stats, "final_lines", len(cur), "verify", good, why)
    if cmd in ("run", "all", "foldfrom", "sharedfrom") and good:
        outpath = sys.argv[4] if cmd in ("foldfrom", "sharedfrom") else sys.argv[3]
        open(outpath, "w", encoding="utf-8").write("\n".join(cur) + "\n")
        print("wrote", outpath)


if __name__ == "__main__":
    main()
