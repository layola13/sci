// JS runtime chunk (moved from src/emit_js.zig).
// Pure data: the emitted JS source text for one runtime piece.
pub const policy_runtime_js =
    \\// ---- sa policy (16_policy phase 1; JS port of sa_policy.zig) ----
    \\// Same policy JSON, same SA_POLICY_* env vars, same audit JSONL shape
    \\// and decision semantics as the native runtime. Lazily initialized on
    \\// first gated call; with no policy configured the backend stays in
    \\// an uninitialized state; gated operations deny, as on native.
    \\const __sa_policy = (() => {
    \\  let state = null;
    \\  const CATS = ['net', 'fs', 'env', 'run', 'time', 'random'];
    \\  function env(name) {
    \\    try {
    \\      const p = globalThis.process;
    \\      if (p && p.env && typeof p.env[name] === 'string') return p.env[name];
    \\    } catch (e) {}
    \\    return null;
    \\  }
    \\  function fail(msg, code) {
    \\    try { console.error('[sa-policy] ' + msg); } catch (e) {}
    \\    try { globalThis.process.exit(code); } catch (e) {}
    \\    throw new Error(msg);
    \\  }
    \\  function auditPathOf(policy) {
    \\    const f = env('SA_AUDIT_FILE');
    \\    if (f) return f;
    \\    if (policy && typeof policy.audit_sink === 'string' && policy.audit_sink.startsWith('file://')) return policy.audit_sink.slice(7);
    \\    return null;
    \\  }
    \\  function stringList(v) {
    \\    if (!Array.isArray(v)) fail('InvalidPolicy', 2);
    \\    for (const s of v) if (typeof s !== 'string') fail('InvalidPolicy', 2);
    \\    return v.slice();
    \\  }
    \\  function parseCategory(v, category) {
    \\    if (v === null || typeof v !== 'object' || Array.isArray(v)) fail('InvalidPolicy', 2);
    \\    const out = { mode: null, allow: [], read: [], write: [] };
    \\    let hasLists = false;
    \\    for (const k of Object.keys(v)) {
    \\      if (k === 'mode') {
    \\        if (['allow', 'deny', 'allow-list', 'audit', 'ask'].indexOf(v.mode) < 0) fail('InvalidPolicy', 2);
    \\        out.mode = v.mode;
    \\      } else if (k === 'allow') {
    \\        if (category === 'fs' || category === 'time' || category === 'random') fail('InvalidPolicy', 2);
    \\        out.allow = stringList(v.allow); hasLists = true;
    \\      } else if (k === 'read') {
    \\        if (category !== 'fs') fail('InvalidPolicy', 2);
    \\        out.read = stringList(v.read); hasLists = true;
    \\      } else if (k === 'write') {
    \\        if (category !== 'fs') fail('InvalidPolicy', 2);
    \\        out.write = stringList(v.write); hasLists = true;
    \\      } else fail('InvalidPolicy', 2);
    \\    }
    \\    if (out.mode === null) out.mode = hasLists ? 'allow-list' : 'deny';
    \\    return out;
    \\  }
    \\  function parsePolicy(text) {
    \\    let root;
    \\    try { root = JSON.parse(text); } catch (e) { fail('InvalidPolicy', 2); }
    \\    if (root === null || typeof root !== 'object' || Array.isArray(root)) fail('InvalidPolicy', 2);
    \\    const policy = { audit_sink: null };
    \\    for (const k of Object.keys(root)) {
    \\      if (k === 'permissions') {
    \\        const perms = root.permissions;
    \\        if (perms === null || typeof perms !== 'object' || Array.isArray(perms)) fail('InvalidPolicy', 2);
    \\        for (const name of Object.keys(perms)) {
    \\          if (CATS.indexOf(name) < 0) fail('InvalidPolicy', 2);
    \\          policy[name] = parseCategory(perms[name], name);
    \\        }
    \\      } else if (k === 'audit') {
    \\        const a = root.audit;
    \\        if (a === null || typeof a !== 'object' || Array.isArray(a)) fail('InvalidPolicy', 2);
    \\        for (const ak of Object.keys(a)) {
    \\          if (ak === 'sink') { if (typeof a.sink !== 'string') fail('InvalidPolicy', 2); policy.audit_sink = a.sink; }
    \\          else if (ak === 'events') { if (!Array.isArray(a.events)) fail('InvalidPolicy', 2); }
    \\          else fail('InvalidPolicy', 2);
    \\        }
    \\      } else fail('InvalidPolicy', 2);
    \\    }
    \\    for (const c of CATS) if (!policy[c]) policy[c] = { mode: 'deny', allow: [], read: [], write: [] };
    \\    return policy;
    \\  }
    \\  function init() {
    \\    if (state !== null) return state;
    \\    if (env('SA_POLICY_ALLOW_ALL') === '1') {
    \\      if (env('SA_POLICY_JSON') !== null || env('SA_POLICY_FILE') !== null) fail('explicit trusted mode conflicts with a supplied policy', 2);
    \\      const allowAll = { audit_sink: null };
    \\      for (const c of CATS) allowAll[c] = { mode: 'allow', allow: [], read: [], write: [] };
    \\      state = { policy: allowAll, auditPath: auditPathOf(null) };
    \\      try { console.error('[sa-policy] allow-all policy engaged via SA_POLICY_ALLOW_ALL (audit trace)'); } catch (e) {}
    \\      audit('run', 'SA_POLICY_ALLOW_ALL', 'allow-all', 'env');
    \\      return state;
    \\    }
    \\    let text = env('SA_POLICY_JSON');
    \\    if (text === null) {
    \\      const f = env('SA_POLICY_FILE');
    \\      if (f !== null) {
    \\        const fs = __sa_node_builtin('node:fs');
    \\        if (fs === null) fail('SA_POLICY_FILE is set but cannot be opened', 2);
    \\        try { text = fs.readFileSync(f, 'utf8'); } catch (e) { fail('SA_POLICY_FILE is set but cannot be opened', 2); }
    \\      }
    \\    }
    \\    if (text !== null) {
    \\      const policy = parsePolicy(text);
    \\      state = { policy: policy, auditPath: auditPathOf(policy) };
    \\      return state;
    \\    }
    \\    if (env('SA_POLICY_REQUIRED') === '1') fail('SA_POLICY_REQUIRED is set but no policy was provided (set SA_POLICY_JSON, SA_POLICY_FILE, or SA_POLICY_ALLOW_ALL=1)', 1);
    \\    state = { policy: null, auditPath: null };
    \\    return state;
    \\  }
    \\  function audit(category, resource, decision, source) {
    \\    if (!state || !state.auditPath) return;
    \\    const fs = __sa_node_builtin('node:fs');
    \\    if (fs === null) return;
    \\    const ts = (BigInt(Date.now()) * 1000000n).toString();
    \\    const line = '{"ts_ns":' + ts + ',"context":1,"category":' + JSON.stringify(category) + ',"resource":' + JSON.stringify(resource) + ',"decision":' + JSON.stringify(decision) + ',"source":' + JSON.stringify(source) + '}' + String.fromCharCode(10);
    \\    try { fs.appendFileSync(state.auditPath, line); } catch (e) {}
    \\  }
    \\  function fsIsSep(c, windows) { return c === '/' || (windows && c === '\\'); }
    \\  function normalizeFsPath(rawIn, windows) {
    \\    // Lexical normal form only (muse 55177), mirror of sa_policy.zig:
    \\    // dot segments resolve, Windows separators/drive/UNC/case fold
    \\    // only under Windows semantics, invalid forms return null.
    \\    if (typeof rawIn !== 'string' || rawIn.length === 0 || rawIn.indexOf('\0') >= 0) return null;
    \\    let raw = rawIn;
    \\    let forceUnc = false;
    \\    if (windows && raw.length >= 4 && fsIsSep(raw[0], true) && fsIsSep(raw[1], true) && raw[2] === '?' && fsIsSep(raw[3], true)) {
    \\      const rest = raw.slice(4);
    \\      if (rest.length >= 4 && rest.slice(0, 3).toLowerCase() === 'unc' && fsIsSep(rest[3], true)) { forceUnc = true; raw = rest.slice(4); }
    \\      else if (rest.length >= 2 && /[A-Za-z]/.test(rest[0]) && rest[1] === ':') raw = rest;
    \\      else return null;
    \\    }
    \\    const splitComps = (text) => text.split(windows ? /[\\/]+/ : /\/+/).filter((c) => c.length > 0);
    \\    let anchorKind = 'relative';
    \\    let anchor = '';
    \\    let comps;
    \\    if (windows && (forceUnc || (raw.length >= 2 && fsIsSep(raw[0], true) && fsIsSep(raw[1], true)))) {
    \\      comps = splitComps(raw);
    \\      if (comps.length < 2 || comps[0] === '.' || comps[0] === '?') return null;
    \\      anchorKind = 'unc';
    \\      anchor = '//' + comps[0] + '/' + comps[1] + '/';
    \\      comps = comps.slice(2);
    \\    } else if (windows && raw.length >= 2 && /[A-Za-z]/.test(raw[0]) && raw[1] === ':') {
    \\      if (raw.length > 2 && fsIsSep(raw[2], true)) { anchorKind = 'drive_absolute'; anchor = raw[0].toLowerCase() + ':/'; }
    \\      else { anchorKind = 'drive_relative'; anchor = raw[0].toLowerCase() + ':'; }
    \\      comps = splitComps(raw.slice(2));
    \\    } else if (raw.length > 0 && fsIsSep(raw[0], windows)) {
    \\      anchorKind = windows ? 'root_relative' : 'absolute';
    \\      anchor = '/';
    \\      comps = splitComps(raw);
    \\    } else {
    \\      comps = splitComps(raw);
    \\    }
    \\    const stack = [];
    \\    for (const comp of comps) {
    \\      if (comp === '.') continue;
    \\      if (comp === '..') {
    \\        if (stack.length > 0 && stack[stack.length - 1] !== '..') stack.pop();
    \\        else if (anchorKind === 'absolute' || anchorKind === 'drive_absolute' || anchorKind === 'root_relative') {}
    \\        else if (anchorKind === 'unc') return null;
    \\        else stack.push(comp);
    \\        continue;
    \\      }
    \\      stack.push(comp);
    \\    }
    \\    let out = anchor + stack.join('/');
    \\    if (windows) out = out.replace(/[A-Z]/g, (c) => c.toLowerCase());
    \\    return out;
    \\  }
    \\  function leadingDotDots(norm) {
    \\    let rest = norm;
    \\    if (rest.length >= 2 && rest[1] === ':') rest = rest.slice(2);
    \\    let count = 0;
    \\    while (true) {
    \\      if (rest === '..') return count + 1;
    \\      if (rest.startsWith('../')) { count += 1; rest = rest.slice(3); }
    \\      else return count;
    \\    }
    \\  }
    \\  function normalizedFsAllows(entry, path) {
    \\    if (entry.length === 0) {
    \\      if (path.length === 0) return true;
    \\      if (path[0] === '/') return false;
    \\      if (path.length >= 2 && path[1] === ':') return false;
    \\      return leadingDotDots(path) === 0;
    \\    }
    \\    if (entry === path) return true;
    \\    if (!path.startsWith(entry)) return false;
    \\    const entryDots = leadingDotDots(entry);
    \\    if (entryDots > 0 && leadingDotDots(path) !== entryDots) return false;
    \\    if (entry.endsWith('/')) return true;
    \\    if (entry.length === 2 && entry[1] === ':') return path.length > 2 && path[2] !== '/' && leadingDotDots(path) === 0;
    \\    return path.length > entry.length && path[entry.length] === '/';
    \\  }
    \\  function fsListAllows(list, path) {
    \\    let windows = false;
    \\    try { windows = !!(globalThis.process && globalThis.process.platform === 'win32'); } catch (e) {}
    \\    const pathNorm = normalizeFsPath(path, windows);
    \\    if (pathNorm === null) return false;
    \\    for (let entry of list) {
    \\      const entryNorm = normalizeFsPath(entry, windows);
    \\      if (entryNorm !== null && normalizedFsAllows(entryNorm, pathNorm)) return true;
    \\    }
    \\    return false;
    \\  }
    \\  function absolutizeFs(norm, windows) {
    \\    if (norm === '') norm = '.';
    \\    const isAbs = norm[0] === '/' || (windows && norm.length >= 2 && norm[1] === ':');
    \\    if (isAbs) return norm;
    \\    let cwd = '';
    \\    try { cwd = globalThis.process.cwd(); } catch (e) {}
    \\    const cwdNorm = normalizeFsPath(cwd, windows);
    \\    if (cwdNorm === null) return null;
    \\    return normalizeFsPath(cwdNorm + '/' + norm, windows);
    \\  }
    \\  function boundWithinGrant(entryNorm, pathNorm, windows) {
    \\    // Bound layer (muse 55630), JS mirror of the native bound
    \\    // collection as far as Node sync fs allows: the grant root
    \\    // itself must exist and not be a link (install-root rule),
    \\    // every existing component below it is lstat-walked and a
    \\    // symlink component or a device change (no_xdev) denies,
    \\    // an exact-file grant authorizes only itself. A missing
    \\    // tail passes the gate so the operation reports its own
    \\    // not-found/create semantics instead of a denial. Node has
    \\    // no dirfd-relative open, so a check-to-use race remains
    \\    // for name-based shims (registered residual); the deno
    \\    // read/write shims close the leaf race with fd identity.
    \\    let fs = null;
    \\    try { fs = (typeof __sa_node_builtin === 'function') ? __sa_node_builtin('node:fs') : globalThis.process.getBuiltinModule('node:fs'); } catch (e) {}
    \\    if (!fs) return false;
    \\    const rootAbs = absolutizeFs(entryNorm, windows);
    \\    const reqAbs = absolutizeFs(pathNorm, windows);
    \\    if (rootAbs === null || reqAbs === null) return false;
    \\    let rel;
    \\    if (reqAbs === rootAbs) rel = [];
    \\    else if (rootAbs === '/' && reqAbs[0] === '/') rel = reqAbs.slice(1).split('/');
    \\    else if (reqAbs.startsWith(rootAbs + '/')) rel = reqAbs.slice(rootAbs.length + 1).split('/');
    \\    else return false;
    \\    let rootStat;
    \\    try { rootStat = fs.lstatSync(rootAbs); } catch (e) { return false; }
    \\    if (rootStat.isSymbolicLink()) return false;
    \\    if (!rootStat.isDirectory()) return rel.length === 0;
    \\    let cur = rootAbs;
    \\    for (const comp of rel) {
    \\      cur = (cur === '/' ? '' : cur) + '/' + comp;
    \\      let st;
    \\      try { st = fs.lstatSync(cur); } catch (e) { return true; }
    \\      if (st.isSymbolicLink()) return false;
    \\      if (rootStat.dev && st.dev !== rootStat.dev) return false;
    \\    }
    \\    return true;
    \\  }
    \\  function fsBoundAllows(list, path) {
    \\    let windows = false;
    \\    try { windows = !!(globalThis.process && globalThis.process.platform === 'win32'); } catch (e) {}
    \\    const pathNorm = normalizeFsPath(path, windows);
    \\    if (pathNorm === null) return false;
    \\    for (let entry of list) {
    \\      const entryNorm = normalizeFsPath(entry, windows);
    \\      if (entryNorm !== null && normalizedFsAllows(entryNorm, pathNorm)
    \\          && boundWithinGrant(entryNorm, pathNorm, windows)) return true;
    \\    }
    \\    return false;
    \\  }
    \\  function runKey(raw, windows) {
    \\    // muse 55204 mirror of sa_policy runKeyAlloc: normal-form
    \\    // equality, bare PATH names distinct from cwd-relative
    \\    // paths, no .exe completion.
    \\    const norm = normalizeFsPath(raw, windows);
    \\    if (norm === null) return null;
    \\    let bare = raw !== '.' && raw !== '..';
    \\    if (windows && raw.length >= 2 && /[A-Za-z]/.test(raw[0]) && raw[1] === ':') bare = false;
    \\    for (let i = 0; i < raw.length; i++) if (fsIsSep(raw[i], windows)) bare = false;
    \\    return (bare ? '\x01' : '\x02') + norm;
    \\  }
    \\  function runListAllows(list, program) {
    \\    let windows = false;
    \\    try { windows = !!(globalThis.process && globalThis.process.platform === 'win32'); } catch (e) {}
    \\    const progKey = runKey(program, windows);
    \\    if (progKey === null) return false;
    \\    for (let entry of list) if (runKey(entry, windows) === progKey) return true;
    \\    return false;
    \\  }
    \\  function parseIpv4(t) {
    \\    const parts = t.split('.');
    \\    if (parts.length !== 4) return null;
    \\    let v = 0;
    \\    for (const part of parts) {
    \\      if (part.length === 0 || part.length > 3) return null;
    \\      const n = Number(part);
    \\      if (!Number.isInteger(n) || n < 0 || n > 255 || String(n) !== part) return null;
    \\      v = v * 256 + n;
    \\    }
    \\    return v;
    \\  }
    \\  function netEntryMatches(entry, host, port, direction) {
    \\    const prefix = (direction === 'listen' ? 'listen:' : 'connect:');
    \\    if (!entry.startsWith(prefix)) return false;
    \\    entry = entry.slice(prefix.length);
    \\    const colon = entry.lastIndexOf(':');
    \\    if (colon < 0) return false;
    \\    const eHost = entry.slice(0, colon);
    \\    const ePort = entry.slice(colon + 1);
    \\    if (ePort !== '*' && Number(ePort) !== port) return false;
    \\    const slash = eHost.indexOf('/');
    \\    if (slash >= 0) {
    \\      const prefixLen = Number(eHost.slice(slash + 1));
    \\      if (!Number.isInteger(prefixLen) || prefixLen < 0 || prefixLen > 32) return false;
    \\      const network = parseIpv4(eHost.slice(0, slash));
    \\      const hostIp = parseIpv4(host);
    \\      if (network === null || hostIp === null) return false;
    \\      if (prefixLen === 0) return true;
    \\      const div = Math.pow(2, 32 - prefixLen);
    \\      return Math.floor(network / div) === Math.floor(hostIp / div);
    \\    }
    \\    return eHost.toLowerCase() === host.toLowerCase();
    \\  }
    \\  function decide(category, resource) {
    \\    const cp = state.policy[category];
    \\    if (cp.mode === 'allow') return 'allow';
    \\    if (cp.mode === 'deny') return 'deny';
    \\    if (cp.mode === 'audit') return 'allow_audit';
    \\    if (cp.mode === 'ask') return 'deny_ask_unhandled';
    \\    // allow-list
    \\    if (resource.kind === 'net') return cp.allow.some((e) => netEntryMatches(e, resource.host, resource.port, resource.direction)) ? 'allow' : 'deny';
    \\    if (resource.kind === 'fs') return fsBoundAllows(resource.write ? cp.write : cp.read, resource.path) ? 'allow' : 'deny';
    \\    if (resource.kind === 'str' && category === 'run') return runListAllows(cp.allow, resource.value) ? 'allow' : 'deny';
    \\    if (resource.kind === 'str') return cp.allow.indexOf(resource.value) >= 0 ? 'allow' : 'deny';
    \\    return 'deny';
    \\  }
    \\  function resourceKey(category, resource) {
    \\    if (resource.kind === 'net') return (resource.direction === 'listen' ? 'listen:' : 'connect:') + resource.host + ':' + resource.port;
    \\    if (resource.kind === 'fs') return (resource.write ? 'write:' : 'read:') + resource.path;
    \\    if (resource.kind === 'str') return resource.value;
    \\    return category;
    \\  }
    \\  function check(category, resource) {
    \\    const st = init();
    \\    if (st.policy === null) return false;
    \\    const d = decide(category, resource);
    \\    if (d === 'allow') return true;
    \\    if (d === 'allow_audit') { audit(category, resourceKey(category, resource), 'allow', 'policy-audit'); return true; }
    \\    audit(category, resourceKey(category, resource), 'deny', d === 'deny_ask_unhandled' ? 'ask-unhandled' : 'policy');
    \\    return false;
    \\  }
    \\  function fsMode() { const st = init(); return st.policy === null ? 'deny' : st.policy.fs.mode; }
    \\  return { check: check, fsMode: fsMode };
    \\})();
    \\function __sa_policy_fs(path, write) { return __sa_policy.check('fs', { kind: 'fs', path: path, write: write }); }
    \\function __sa_policy_fs_mode() { return __sa_policy.fsMode(); }
    \\function __sa_policy_net(host, port, direction) { return __sa_policy.check('net', { kind: 'net', host: host, port: port, direction: direction === 'listen' ? 'listen' : 'connect' }); }
    \\function __sa_policy_net_url(url, direction) {
    \\  // URL-form net acquisition (http/ws/sse establishment): gate on the
    \\  // URL host and explicit-or-scheme-default port, before any DNS or
    \\  // socket work. An unparseable URL yields host '' port 0, which only
    \\  // an allow-mode policy passes (fail-closed under allow-list/deny).
    \\  let host = '', port = 0;
    \\  try {
    \\    const u = new URL(String(url));
    \\    host = u.hostname.replace(/^\[|\]$/g, '');
    \\    port = u.port ? Number(u.port) : ((u.protocol === 'https:' || u.protocol === 'wss:') ? 443 : 80);
    \\  } catch (e) {}
    \\  return __sa_policy_net(host, port, direction);
    \\}
    \\function __sa_policy_unit(category) { return __sa_policy.check(category, { kind: 'unit' }); }
    \\
;
