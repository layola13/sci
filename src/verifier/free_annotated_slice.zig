const std = @import("std");
const builtin = @import("builtin");
const sio = @import("sio");
const call = @import("../referee/call.zig");
const cap = @import("../common/capability.zig");
const atomic = @import("../common/atomic.zig");
const gas = @import("../common/gas.zig");
const const_decl = @import("../common/const_decl.zig");
const inst = @import("../common/instruction.zig");
const pkg_manifest = @import("../pkg/manifest.zig");
const sig = @import("../common/signature.zig");
const trap = @import("../common/trap.zig");
const upstream = @import("../common/upstream_loc.zig");
const classifier = @import("../flattener/line_classifier.zig");
const symbol = @import("../flattener/symbol.zig");

const AnnotatedInstruction = @import("reg_state_change.zig").AnnotatedInstruction;
const CollectResult = @import("reg_state_change.zig").CollectResult;
const ParallelFunctionChunk = @import("reg_state_change.zig").ParallelFunctionChunk;
const ParallelVerifyContext = @import("reg_state_change.zig").ParallelVerifyContext;
const ParallelVerifyJob = @import("reg_state_change.zig").ParallelVerifyJob;
const ParallelVerifyWorker = @import("reg_state_change.zig").ParallelVerifyWorker;
const RegStateChange = @import("reg_state_change.zig").RegStateChange;
const SaxValidationContext = @import("reg_state_change.zig").SaxValidationContext;
const VerifyBodyResult = @import("reg_state_change.zig").VerifyBodyResult;
const VerifyOptions = @import("reg_state_change.zig").VerifyOptions;
const ContractCalleeSummary = @import("reg_state_change.zig").ContractCalleeSummary;
const ContractLoopInvariant = @import("reg_state_change.zig").ContractLoopInvariant;
const VerifyResult = @import("reg_state_change.zig").VerifyResult;
const VerifyStageReporter = @import("reg_state_change.zig").VerifyStageReporter;
const classifyInstructions = @import("reg_state_change.zig").classifyInstructions;
const cleanupParallelJobResults = @import("reg_state_change.zig").cleanupParallelJobResults;
const collectMetadata = @import("collect_metadata.zig").collectMetadata;
const collectPredecodedMetadata = @import("collect_metadata.zig").collectPredecodedMetadata;
const emptyRegStateDelta = @import("reg_state_change.zig").emptyRegStateDelta;
const freeAnnotated = @import("clear_borrow_ctx.zig").freeAnnotated;
const freeConstVtables = @import("clear_borrow_ctx.zig").freeConstVtables;
const freeFunctionStarts = @import("clear_borrow_ctx.zig").freeFunctionStarts;
const freeSigs = @import("clear_borrow_ctx.zig").freeSigs;
const isDecl = @import("const_trap.zig").isDecl;
const isExitLeakReport = @import("clear_borrow_ctx.zig").isExitLeakReport;
const metadataTrapHint = @import("collect_metadata.zig").metadataTrapHint;
const metadataTrapKind = @import("collect_metadata.zig").metadataTrapKind;
const metadataTrapMessage = @import("collect_metadata.zig").metadataTrapMessage;
const trapReportFromText = @import("sax_trap_report.zig").trapReportFromText;
const verifyBody = @import("verify_body.zig").verifyBody;
const contract_facts = @import("contract_facts.zig");

pub fn freeAnnotatedSlice(allocator: std.mem.Allocator, annotated: []AnnotatedInstruction) void {
    for (annotated) |item| {
        var owned = item;
        owned.deinit(allocator);
    }
    allocator.free(annotated);
}

pub fn buildVerifyChunks(
    allocator: std.mem.Allocator,
    instructions: []const inst.Instruction,
) ![]ParallelFunctionChunk {
    if (instructions.len == 0) {
        return try allocator.alloc(ParallelFunctionChunk, 0);
    }

    var chunks = std.array_list.Managed(ParallelFunctionChunk).init(allocator);
    errdefer chunks.deinit();

    var current_start: ?usize = null;
    var current_sig_index: usize = 0;
    var next_sig_index: usize = 0;
    var saw_decl = false;

    for (instructions, 0..) |item, idx| {
        if (isDecl(item.kind)) {
            saw_decl = true;
            if (current_start) |start| {
                try chunks.append(.{
                    .start = start,
                    .end = idx,
                    .sig_index = current_sig_index,
                });
            }
            current_start = idx;
            current_sig_index = next_sig_index;
            next_sig_index += 1;
            continue;
        }

        if (!saw_decl) {
            return try allocator.alloc(ParallelFunctionChunk, 0);
        }
    }

    if (current_start) |start| {
        try chunks.append(.{
            .start = start,
            .end = instructions.len,
            .sig_index = current_sig_index,
        });
    }

    return try chunks.toOwnedSlice();
}

/// Adaptive serial dispatch (LINE-VERIFY-MERGE-REDISPATCH): the parallel
/// path pays a fixed per-chunk cost of ~0.22-0.34 ms (worker job setup
/// through the thread-safe DebugAllocator plus stream-merge bookkeeping,
/// measured on the function-size sweep, InstaBox main, 4 workers), so on
/// modules made of many small functions it loses to the serial path at
/// every tier (2.0-2.8x at mean chunk size <= ~410 instructions). The
/// parallel path only wins once chunks are large (measured crossover
/// band: mean chunk size ~800-1,100 instructions) or there are too few
/// chunks for the fixed cost to accumulate. Force serial in the proven
/// loss zone only: many chunks AND small mean chunk size. Everywhere
/// else the requested worker count stands. This can only ever downgrade
/// to serial, never upgrade past the requested count.
// SEG-89 re-measurement on this box (ReleaseFast, isolated HOME, 8 CPUs,
// verdict cache cleared): for 964_multipart_checksum (21 chunks, ~20
// instructions/chunk) serial verify is ~6 ms vs ~26 ms parallel; for a
// JSON sa_dom driver (173 chunks, ~22 instructions/chunk) serial is
// ~55 ms vs ~107 ms parallel. The fixed per-chunk cost dominates even
// with far fewer than 256 chunks. Lower the chunk-count gate to 8 and
// use the measured loss-zone mean (<= 410). Large chunks stay on the
// parallel path; this can only downgrade to serial, never upgrade.
pub const adaptive_serial_min_chunks: usize = 8;
pub const adaptive_serial_max_mean_chunk_inst: usize = 410;

pub fn chooseVerifyWorkerCount(requested_jobs: ?usize, chunk_count: usize, total_instructions: usize) usize {
    if (chunk_count < 2) return 1;
    if (chunk_count >= adaptive_serial_min_chunks and
        total_instructions / chunk_count < adaptive_serial_max_mean_chunk_inst)
    {
        return 1;
    }
    if (requested_jobs) |jobs| {
        return if (jobs <= 1) 1 else @min(jobs, chunk_count);
    }
    const cpu_count = std.Thread.getCpuCount() catch 1;
    return if (cpu_count <= 1) 1 else @min(cpu_count, chunk_count);
}

pub fn verifyWorker(context: *ParallelVerifyContext, worker_index: usize) void {
    defer _ = context.workers_done.fetchAdd(1, .release);
    const worker_allocator = context.workers[worker_index].allocator();
    while (true) {
        const chunk_index = context.next_chunk.fetchAdd(1, .monotonic);
        if (chunk_index >= context.chunks.len) return;

        const chunk = context.chunks[chunk_index];
        const job = &context.jobs[chunk_index];
        job.worker_index = worker_index;
        const result = verifyBody(
            worker_allocator,
            context.instructions[chunk.start..chunk.end],
            context.classified_lines[chunk.start..chunk.end],
            context.const_decls,
            context.metadata,
            chunk.sig_index,
            context.check_exit_leaks,
            context.package_grants,
            context.sax_context,
            context.default_immutable,
        ) catch |err| {
            job.err = err;
            job.state.store(3, .release);
            return;
        };
        job.result = result;
        job.state.store(switch (result) {
            .ok => 1,
            .trap => 2,
        }, .release);
    }
}

/// Merge one published chunk result into the final annotated list,
/// dup'ing per-instruction delta changes into `allocator`; the worker
/// copy is freed with the owning worker's allocator and the job is
/// marked consumed (state 4). Only called for .ok results.
pub fn mergeJobIntoList(
    allocator: std.mem.Allocator,
    workers: []ParallelVerifyWorker,
    job: *ParallelVerifyJob,
    annotated: *std.array_list.Managed(AnnotatedInstruction),
) !void {
    const ok = job.result.?.ok;
    defer {
        freeAnnotatedSlice(workers[job.worker_index].allocator(), ok.annotated);
        job.result = null;
        job.state.store(4, .release);
    }
    for (ok.annotated) |item| {
        const delta_changes = if (item.delta.changes.len == 0)
            emptyRegStateDelta().changes
        else
            try allocator.dupe(RegStateChange, item.delta.changes);
        var delta_owned = false;
        defer if (!delta_owned and delta_changes.len != 0) allocator.free(delta_changes);
        try annotated.append(.{
            .base = item.base,
            .delta = .{ .changes = delta_changes },
            .gas_step_cost = item.gas_step_cost,
        });
        delta_owned = true;
    }
}

pub fn verifyParallel(
    allocator: std.mem.Allocator,
    instructions: []const inst.Instruction,
    classified_lines: []const classifier.ClassifiedLine,
    const_decls: []const const_decl.ConstDecl,
    metadata: *const CollectResult,
    package_grants: []const pkg_manifest.RequireEntry,
    sax_context: ?SaxValidationContext,
    chunks: []const ParallelFunctionChunk,
    requested_jobs: ?usize,
    check_exit_leaks: bool,
    stage_reporter: ?VerifyStageReporter,
    default_immutable: bool,
) !VerifyBodyResult {
    const worker_count = chooseVerifyWorkerCount(requested_jobs, chunks.len, instructions.len);
    if (worker_count <= 1) {
        return verifyBody(allocator, instructions, classified_lines, const_decls, metadata, 0, check_exit_leaks, package_grants, sax_context, default_immutable);
    }

    if (stage_reporter) |reporter| reporter.report("parallel_start", worker_count, chunks.len);

    const jobs = try allocator.alloc(ParallelVerifyJob, chunks.len);
    for (jobs) |*job| {
        job.* = .{};
    }
    defer {
        allocator.free(jobs);
    }

    const workers = try allocator.alloc(ParallelVerifyWorker, worker_count);
    for (workers) |*worker| worker.* = .{};
    defer {
        for (workers) |*worker| worker.deinit();
        allocator.free(workers);
    }
    defer cleanupParallelJobResults(jobs, workers);
    if (stage_reporter) |reporter| reporter.report("parallel_after_worker_allocators", worker_count, chunks.len);

    var context = ParallelVerifyContext{
        .allocator = allocator,
        .instructions = instructions,
        .classified_lines = classified_lines,
        .const_decls = const_decls,
        .metadata = metadata,
        .package_grants = package_grants,
        .sax_context = sax_context,
        .chunks = chunks,
        .jobs = jobs,
        .workers = workers,
        .requested_jobs = requested_jobs,
        .check_exit_leaks = check_exit_leaks,
        .default_immutable = default_immutable,
        .next_chunk = std.atomic.Value(usize).init(0),
    };
    _ = context.allocator;
    _ = context.requested_jobs;

    const spawned_count = worker_count;
    var threads = try allocator.alloc(std.Thread, spawned_count);
    defer allocator.free(threads);
    var started_threads: usize = 0;
    errdefer {
        while (started_threads > 0) {
            started_threads -= 1;
            threads[started_threads].join();
        }
    }

    while (started_threads < spawned_count) : (started_threads += 1) {
        threads[started_threads] = try std.Thread.spawn(.{}, verifyWorker, .{ &context, started_threads });
    }

    var annotated = std.array_list.Managed(AnnotatedInstruction).init(allocator);
    errdefer freeAnnotated(allocator, &annotated);
    var gas_alloc_bytes: u64 = 0;
    var gas_steps: u64 = 0;
    var has_unbounded_loop = false;

    // STREAM-MERGE (LINE-OPT-VERIFY-STREAMMERGE): the calling thread
    // merges chunk results into the final annotated list in chunk
    // order at a watermark, freeing each worker-side copy as soon as
    // its chunk is consumed. Previously every chunk result stayed
    // resident in the workers' allocators until all bodies had
    // finished, and the merged copy was built only after the join, so
    // the verify in-body peak carried the full result payload plus
    // per-worker retained transients. Trap and error results are
    // never consumed here: the watermark stops at them, the workers
    // are joined, and the precedence scan below decides them exactly
    // as before; any chunk the stream did not reach is merged by the
    // tail loop after the join.
    var merged_count: usize = 0;
    stream: while (merged_count < jobs.len) {
        const job = &jobs[merged_count];
        switch (job.state.load(.acquire)) {
            1 => {
                const ok = job.result.?.ok;
                gas_alloc_bytes += ok.gas.max_alloc_bytes;
                switch (ok.gas.max_instruction_steps) {
                    .bounded => |steps| gas_steps += steps,
                    .unbounded => |unbounded| {
                        gas_steps += unbounded.bounded_prefix;
                        has_unbounded_loop = true;
                    },
                }
                if (ok.has_unbounded_loop) has_unbounded_loop = true;
                try mergeJobIntoList(allocator, workers, job, &annotated);
                merged_count += 1;
                if (stage_reporter) |reporter| {
                    if (merged_count == jobs.len or merged_count % 128 == 0) {
                        reporter.report("parallel_merge", merged_count, jobs.len);
                    }
                }
            },
            2, 3 => break :stream,
            else => {
                if (context.workers_done.load(.acquire) >= started_threads) break :stream;
                std.Thread.yield() catch {};
            },
        }
    }

    while (started_threads > 0) {
        started_threads -= 1;
        threads[started_threads].join();
    }
    if (stage_reporter) |reporter| reporter.report("parallel_after_body", chunks.len, chunks.len);

    // TRAP-PRECEDENCE (parallel path): chunks are single functions in
    // declaration order, so a plain first-trap merge lets an exit leak
    // in an early-declared callee pre-empt a trap that precedes it in
    // execution order (e.g. the call-site trap in its caller, verified
    // as a later chunk). Scan all chunk results first: the first
    // non-exit-leak trap wins; an exit leak is reported only when no
    // chunk raised anything else.
    {
        var deferred_leak: ?trap.TrapReport = null;
        for (jobs) |*job| {
            if (job.err) |err| return err;
            if (job.result == null) continue; // already consumed by the stream merge (was .ok)
            const result = job.result.?;
            switch (result) {
                .trap => |report| {
                    if (isExitLeakReport(report)) {
                        if (deferred_leak == null) deferred_leak = report;
                    } else {
                        freeAnnotated(allocator, &annotated);
                        return .{ .trap = report };
                    }
                },
                .ok => {},
            }
        }
        if (deferred_leak) |report| {
            freeAnnotated(allocator, &annotated);
            return .{ .trap = report };
        }
    }

    for (jobs, 0..) |*job, job_index| {
        if (job.err) |err| return err;
        const result = job.result orelse continue; // already consumed by the stream merge
        switch (result) {
            .trap => |report| {
                freeAnnotated(allocator, &annotated);
                return .{ .trap = report };
            },
            .ok => |ok| {
                defer {
                    freeAnnotatedSlice(workers[job.worker_index].allocator(), ok.annotated);
                    job.result = null;
                }
                for (ok.annotated) |item| {
                    const delta_changes = if (item.delta.changes.len == 0)
                        emptyRegStateDelta().changes
                    else
                        try allocator.dupe(RegStateChange, item.delta.changes);
                    var delta_owned = false;
                    defer if (!delta_owned and delta_changes.len != 0) allocator.free(delta_changes);
                    try annotated.append(.{
                        .base = item.base,
                        .delta = .{ .changes = delta_changes },
                        .gas_step_cost = item.gas_step_cost,
                    });
                    delta_owned = true;
                }
                gas_alloc_bytes += ok.gas.max_alloc_bytes;
                switch (ok.gas.max_instruction_steps) {
                    .bounded => |steps| gas_steps += steps,
                    .unbounded => |unbounded| {
                        gas_steps += unbounded.bounded_prefix;
                        has_unbounded_loop = true;
                    },
                }
                if (ok.has_unbounded_loop) {
                    has_unbounded_loop = true;
                }
            },
        }

        if (stage_reporter) |reporter| {
            const completed = job_index + 1;
            if (completed == jobs.len or completed % 128 == 0) {
                reporter.report("parallel_merge", completed, jobs.len);
            }
        }
    }

    const annotated_slice = try annotated.toOwnedSlice();
    return .{ .ok = .{
        .annotated = annotated_slice,
        .gas = .{
            .max_alloc_bytes = gas_alloc_bytes,
            .max_instruction_steps = if (has_unbounded_loop) .{ .unbounded = .{ .bounded_prefix = gas_steps } } else .{ .bounded = gas_steps },
            .call_depth = 0,
            .has_unbounded_loop = has_unbounded_loop,
        },
        .has_unbounded_loop = has_unbounded_loop,
    } };
}

/// GPU subset check (v1, spike): a function declared with kind `.gpu`
/// (@gpu) must stay inside the device-safe instruction subset. The rule
/// is a denylist; everything not listed is permitted (arithmetic/logic,
/// frame-local alloc/load/store, borrow/move/release, br/jmp, and calls
/// to other `.gpu` functions included):
///   - `call` to a function whose kind is not `.gpu` (host function,
///     @extern, @ffi_wrapper, plain @-function) — host calls cannot run
///     on a device;
///   - `call_indirect` — the target is not statically provable;
///   - `raw_cast` — the `*` raw-pointer downgrade leaves the verified
///     pointer model the device subset relies on;
///   - `native` — the $...$ native escape is host machine code by
///     definition;
///   - `panic` / `panic_msg` — the host trap path.
/// A callee that cannot be resolved to a declared signature is treated
/// as a host call (not provably a GPU function). Violations are
/// rejected with the named diagnostic GpuSubsetViolation (trap code
/// 1059). The check runs on the flattened instruction stream, so it
/// covers both the .sa text path and the SAB path (SAB decode
/// synthesizes call raw_text, see sab.zig synthesizeRawText).
pub fn checkGpuSubset(
    allocator: std.mem.Allocator,
    instructions: []const inst.Instruction,
    metadata: *const CollectResult,
) !?trap.TrapReport {
    const starts = metadata.function_starts.items;
    for (metadata.sigs.items, 0..) |gpu_sig, sig_idx| {
        if (gpu_sig.kind != .gpu) continue;
        const start = starts[sig_idx];
        const end = if (sig_idx + 1 < starts.len) starts[sig_idx + 1] else instructions.len;
        for (instructions[start..end]) |item| {
            const reason: ?[]const u8 = switch (item.kind) {
                .call_indirect => "indirect call target is not statically provable",
                .raw_cast => "raw pointer downgrade (*) leaves the GPU subset",
                .native => "native escape ($...$) is host-only",
                .panic, .panic_msg => "panic is a host trap path",
                .call => blk: {
                    // Structured form (same-module calls, and everything
                    // after a SAB round trip): operands[3] carries the
                    // callee as a .func symbol id. Text form: the callee
                    // is parsed out of the raw line.
                    var structured_name: ?[]const u8 = null;
                    if (item.operands[3] == .func) {
                        structured_name = metadata.symbols.lookupName(item.operands[3].func);
                    }
                    // SAB-decoded calls carry the call body as an operand
                    // text ("@pow2(m)"); the host check path does not
                    // synthesize raw_text for them, so read the callee
                    // straight from the body operand.
                    if (structured_name == null) {
                        for ([_]usize{ 1, 0 }) |op_idx| {
                            if (item.operands[op_idx] == .text) {
                                const body = std.mem.trim(u8, item.operands[op_idx].text, " \t");
                                if (body.len > 1 and body[0] == '@') {
                                    const open = std.mem.indexOfScalar(u8, body, '(') orelse body.len;
                                    structured_name = std.mem.trim(u8, body[1..open], " \t");
                                }
                            }
                            if (structured_name) |name| {
                                if (name.len != 0) break;
                                structured_name = null;
                            }
                        }
                    }
                    var parsed: ?call.ParsedCall = null;
                    defer if (parsed) |*p| p.deinit(allocator);
                    const callee_name: []const u8 = if (structured_name) |name|
                        name
                    else if (call.parseCall(allocator, item.raw_text)) |p| blk2: {
                        parsed = p;
                        break :blk2 p.callee;
                    } else |_| {
                        break :blk "call target could not be resolved to a @gpu function";
                    };
                    const callee_idx = metadata.sig_index_by_name.get(callee_name) orelse
                        break :blk "call target is not a declared @gpu function";
                    if (metadata.sigs.items[callee_idx].kind != .gpu)
                        break :blk "call target is not a @gpu function";
                    break :blk null;
                },
                else => null,
            };
            if (reason) |why| {
                return trapReportFromText(
                    .gpu_subset_violation,
                    item.expanded_line + 1,
                    item.source_line,
                    item.raw_text,
                    why,
                    "keep @gpu bodies to arithmetic, frame-local memory, branches, and calls to other @gpu functions",
                );
            }
        }
    }
    return null;
}

/// Subject-generation hook (muse 57213, extended 20261217): the name a
/// body instruction binds or mutates, or null. Plain and type-annotated
/// left values ("name = ...", "name: ty = ...") bind; store/atomic_store
/// write-through, memcpy/memset/memmove destinations and transfer
/// containers mutate; moves (^x) and releases (!x) consume the binding.
/// Comparisons (==) and declaration lines do not bind.
fn identAt(text: []const u8, start: usize) ?[]const u8 {
    var i = start;
    while (i < text.len and (text[i] == 32 or text[i] == 9)) i += 1;
    if (i >= text.len) return null;
    const c0 = text[i];
    if (!((c0 >= 65 and c0 <= 90) or (c0 >= 97 and c0 <= 122) or c0 == 95)) return null;
    const begin = i;
    i += 1;
    while (i < text.len) {
        const c = text[i];
        if (!((c >= 65 and c <= 90) or (c >= 97 and c <= 122) or (c >= 48 and c <= 57) or c == 95)) break;
        i += 1;
    }
    return text[begin..i];
}

fn mutatedSubjectName(instruction: inst.Instruction) ?[]const u8 {
    const raw_text = instruction.raw_text;
    switch (instruction.kind) {
        .store, .atomic_store, .memcpy, .memset, .memmove, .transfer => {
            var i: usize = 0;
            while (i < raw_text.len and (raw_text[i] == 32 or raw_text[i] == 9)) i += 1;
            const kw = identAt(raw_text, i) orelse return null;
            return identAt(raw_text, i + kw.len);
        },
        .move_, .release => {
            var i: usize = 0;
            while (i < raw_text.len and (raw_text[i] == 32 or raw_text[i] == 9)) i += 1;
            if (i >= raw_text.len or (raw_text[i] != 94 and raw_text[i] != 33)) return null;
            return identAt(raw_text, i + 1);
        },
        else => return assignedSubjectName(raw_text),
    }
}

fn assignedSubjectName(raw_text: []const u8) ?[]const u8 {
    var i: usize = 0;
    while (i < raw_text.len and (raw_text[i] == 32 or raw_text[i] == 9)) i += 1;
    const start = i;
    if (i >= raw_text.len) return null;
    const c0 = raw_text[i];
    if (!((c0 >= 65 and c0 <= 90) or (c0 >= 97 and c0 <= 122) or c0 == 95)) return null;
    i += 1;
    while (i < raw_text.len) {
        const c = raw_text[i];
        if (!((c >= 65 and c <= 90) or (c >= 97 and c <= 122) or (c >= 48 and c <= 57) or c == 95)) break;
        i += 1;
    }
    const name = raw_text[start..i];
    while (i < raw_text.len and (raw_text[i] == 32 or raw_text[i] == 9)) i += 1;
    if (i < raw_text.len and raw_text[i] == 58) {
        // Type-annotated left value: "name: ty = ...".
        i += 1;
        while (i < raw_text.len and raw_text[i] != 61) i += 1;
    }
    if (i >= raw_text.len or raw_text[i] != 61) return null;
    if (i + 1 < raw_text.len and raw_text[i + 1] == 61) return null;
    return name;
}

/// Alias write-through (contract-alias-20261217): a borrow binding
/// "y = &x" aliases x storage; a later write-through instruction
/// (store/atomic_store/memcpy/memset/memmove/transfer) naming the
/// alias, or a borrow chain of it (z = &y), mutates the aliased
/// subject and must invalidate its entry facts exactly like a direct
/// write. Read-only alias use, alias move/release consumption and
/// writes through an alias of another name do not invalidate. The
/// alias table is built in scan order over the whole instruction
/// stream (conservative across functions, registered); rebinding is
/// rejected at the body layer, the scan updates the entry anyway.
const AliasBind = struct { name: []const u8, target: []const u8 };

fn borrowAliasBind(instruction: inst.Instruction) ?AliasBind {
    if (instruction.kind != .borrow) return null;
    const raw_text = instruction.raw_text;
    var i: usize = 0;
    while (i < raw_text.len and (raw_text[i] == 32 or raw_text[i] == 9)) i += 1;
    const name = identAt(raw_text, i) orelse return null;
    i += name.len;
    while (i < raw_text.len and (raw_text[i] == 32 or raw_text[i] == 9)) i += 1;
    if (i >= raw_text.len or raw_text[i] != 61) return null;
    if (i + 1 < raw_text.len and raw_text[i + 1] == 61) return null;
    i += 1;
    while (i < raw_text.len and (raw_text[i] == 32 or raw_text[i] == 9)) i += 1;
    if (i >= raw_text.len or raw_text[i] != 38) return null;
    const target = identAt(raw_text, i + 1) orelse return null;
    return .{ .name = name, .target = target };
}

fn resolveAliasRoot(aliases: []const AliasBind, name: []const u8) []const u8 {
    var cur = name;
    var hops: usize = 0;
    while (hops <= aliases.len) : (hops += 1) {
        var next: ?[]const u8 = null;
        for (aliases) |bind| {
            if (std.mem.eql(u8, bind.name, cur)) next = bind.target;
        }
        const target = next orelse return cur;
        if (std.mem.eql(u8, target, cur)) return cur;
        cur = target;
    }
    return cur;
}

fn isWriteThroughKind(kind: inst.InstKind) bool {
    return switch (kind) {
        .store, .atomic_store, .memcpy, .memset, .memmove, .transfer => true,
        else => false,
    };
}

/// Call-argument write-through (contract-call-20261217): passing a
/// contract subject, or its borrow alias, as a call argument lets the
/// callee mutate through the parameter, so the caller entry fact must
/// invalidate exactly like a direct write. Argument forms that name a
/// register whose storage may be written through: borrow `&name`
/// (optional offset), move `^name`, and a bare `name` (pointer copy;
/// a scalar copy over-invalidates, registered conservative). Any
/// other argument segment is scanned for embedded `&name` borrows.
/// Constants and value expressions naming no borrow do not
/// invalidate; arguments naming another register keep the fact live.
const CallArgIter = struct {
    text: []const u8,
    pos: usize,
    end: usize,
    scan: ?usize = null,
    scan_end: usize = 0,

    fn init(raw_text: []const u8) ?CallArgIter {
        const open = std.mem.indexOfScalar(u8, raw_text, '(') orelse return null;
        const close = std.mem.lastIndexOfScalar(u8, raw_text, ')') orelse return null;
        if (close <= open) return null;
        return .{ .text = raw_text, .pos = open + 1, .end = close };
    }

    fn next(self: *CallArgIter) ?[]const u8 {
        if (self.scan) |start| {
            var i = start;
            while (i < self.scan_end) : (i += 1) {
                if (self.text[i] == 38) {
                    if (identAt(self.text, i + 1)) |name| {
                        self.scan = i + 1 + name.len;
                        return name;
                    }
                }
            }
            self.scan = null;
        }
        while (self.pos < self.end) {
            const seg_start = self.pos;
            var depth: usize = 0;
            var i = self.pos;
            while (i < self.end) : (i += 1) {
                const c = self.text[i];
                if (c == '(') depth += 1;
                if (c == ')' and depth > 0) depth -= 1;
                if (c == ',' and depth == 0) break;
            }
            self.pos = if (i < self.end) i + 1 else self.end;
            const seg = std.mem.trim(u8, self.text[seg_start..i], " \t\r");
            if (seg.len == 0) continue;
            if (seg[0] == 38 or seg[0] == 94) {
                if (identAt(seg, 1)) |name| return name;
                continue;
            }
            if (identAt(seg, 0)) |name| {
                if (name.len == seg.len) return name;
            }
            self.scan = seg_start;
            self.scan_end = i;
            return self.next();
        }
        return null;
    }
};

fn isSubjectName(options: VerifyOptions, name: []const u8) bool {
    for (options.contract_facts) |fact| {
        if (fact.lhs.var_name) |n| {
            if (std.mem.eql(u8, n, name)) return true;
        }
        if (fact.rhs.var_name) |n| {
            if (std.mem.eql(u8, n, name)) return true;
        }
    }
    return false;
}

/// Callee body re-verification (contract-reverify-20261217, muse
/// 58544): each summarized callee body in the stream is checked once
/// with its @requires as entry facts and its bound @ensures atoms as
/// discharge obligations, so a body violating its own @ensures traps
/// loudly instead of restoring a caller fact it broke (the callee
/// segment's trusted-summary residual). In body mode an ensures
/// subject is also a contract subject: a constant store/assignment
/// through it in a straight-line body re-establishes subject ==
/// const, a summarized nested call whose ensures mention it
/// re-establishes it, and any other mutation (non-constant write,
/// control-flow body, unre-establishing call) taints it for the rest
/// of the scan, so the obligation cannot discharge. Move/release
/// consumption of a parameter is not a value mutation in body mode
/// (the pointee value the ensures speaks about is unchanged); the
/// main scan keeps the assign-segment invalidation unchanged.
/// Ensures atoms naming an unbound variable are skipped here exactly
/// as at the call site (never issued there either). A summary with
/// no body in the stream traps E2103, never silently trusted.
/// Recursion consults the summary at the recursive call (induction
/// over the body being checked); each summary is re-verified once,
/// so there is no re-verification recursion.
const ContractMode = enum { main, body };

fn comparisonMentionsName(cmp: contract_facts.Comparison, name: []const u8) bool {
    if (cmp.lhs.var_name) |n| if (std.mem.eql(u8, n, name)) return true;
    if (cmp.rhs.var_name) |n| if (std.mem.eql(u8, n, name)) return true;
    return false;
}

fn isEnsuresSubject(options: VerifyOptions, name: []const u8) bool {
    for (options.contract_requires) |req| {
        if (comparisonMentionsName(req, name)) return true;
    }
    // User-written invariant subjects (contract-userinv-20261217)
    // get the same constant-write credit / taint treatment in body
    // mode, including on exit and zero-iteration paths whose
    // obligations stay the ensures alone.
    for (options.contract_invariant) |inv| {
        if (comparisonMentionsName(inv, name)) return true;
    }
    // Per-loop invariant subjects (contract-perloop-20261217) get
    // the same treatment.
    for (options.contract_loop_invariants) |loop_inv| {
        for (loop_inv.atoms) |inv| {
            if (comparisonMentionsName(inv, name)) return true;
        }
    }
    return false;
}

fn isContractSubject(options: VerifyOptions, name: []const u8, mode: ContractMode) bool {
    if (isSubjectName(options, name)) return true;
    return mode == .body and isEnsuresSubject(options, name);
}

fn isTainted(tainted: []const []const u8, name: []const u8) bool {
    for (tainted) |entry| {
        if (std.mem.eql(u8, entry, name)) return true;
    }
    return false;
}

fn taintSubject(
    allocator: std.mem.Allocator,
    tainted: *std.ArrayList([]const u8),
    name: []const u8,
) !void {
    if (!isTainted(tainted.items, name)) try tainted.append(allocator, name);
}

/// Clear a taint mark (contract-cfgbody-20261217): on one CFG path
/// a later re-establishing write decides the value, so the subject
/// is no longer tainted for the rest of that path.
fn untaintSubject(tainted: *std.ArrayList([]const u8), name: []const u8) void {
    var i: usize = 0;
    while (i < tainted.items.len) {
        if (std.mem.eql(u8, tainted.items[i], name)) {
            _ = tainted.swapRemove(i);
        } else {
            i += 1;
        }
    }
}

/// Local constant bound earlier in the same scan
/// (contract-constcredit-20261217): a plain assignment of a
/// resolvable constant records name == value until the name is
/// mutated or passed to a call, so a later assignment/store from
/// the name, arithmetic over it, and returning it establish the
/// same value. The table is per scan: a CFG path scan sees only
/// assignments on that path, and credit/ret issuance stays gated
/// on a straight-line (or single-path) scan, so a branch-arm
/// assignment in the linear fallback never credits.
const LocalConst = struct { name: []const u8, value: i128 };

fn lookupLocalConst(consts: []const LocalConst, name: []const u8) ?i128 {
    for (consts) |entry| {
        if (std.mem.eql(u8, entry.name, name)) return entry.value;
    }
    return null;
}

fn forgetLocalConst(consts: *std.ArrayList(LocalConst), name: []const u8) void {
    var i: usize = 0;
    while (i < consts.items.len) {
        if (std.mem.eql(u8, consts.items[i].name, name)) {
            _ = consts.swapRemove(i);
        } else {
            i += 1;
        }
    }
}

fn setLocalConst(
    allocator: std.mem.Allocator,
    consts: *std.ArrayList(LocalConst),
    name: []const u8,
    value: i128,
) !void {
    forgetLocalConst(consts, name);
    try consts.append(allocator, .{ .name = name, .value = value });
}

fn contractWidthBytes(width: contract_facts.Width) i128 {
    return switch (width) {
        .i32 => 4,
        .i64 => 8,
    };
}

/// Resolvable constant operand: an integer literal or a local name
/// currently bound to a constant in this scan. Anything else
/// (unknown name, expression, trailing junk) resolves to nothing.
fn parseConstOperand(text: []const u8, consts: []const LocalConst) ?i128 {
    const t = std.mem.trim(u8, text, " \t\r");
    if (t.len == 0) return null;
    if (std.fmt.parseInt(i128, t, 10)) |value| {
        return value;
    } else |_| {}
    const name = identAt(t, 0) orelse return null;
    if (name.len != t.len) return null;
    return lookupLocalConst(consts, name);
}

/// Resolvable constant expression: a constant operand, or
/// `add <const>, <const>` / `sub <const>, <const>` over resolvable
/// operands, wrapped to the contract width like the machine
/// arithmetic it models. Other operators and non-constant operands
/// establish nothing.
fn parseConstExpr(text: []const u8, consts: []const LocalConst, width: contract_facts.Width) ?i128 {
    const t = std.mem.trim(u8, text, " \t\r");
    const ops = [_]struct { []const u8, bool }{
        .{ "add", true },
        .{ "sub", false },
    };
    for (ops) |op| {
        if (!std.mem.startsWith(u8, t, op[0])) continue;
        if (t.len <= op[0].len or (t[op[0].len] != 32 and t[op[0].len] != 9)) continue;
        const rest = t[op[0].len..];
        const comma = std.mem.indexOfScalar(u8, rest, 44) orelse return null;
        const lhs = parseConstOperand(rest[0..comma], consts) orelse return null;
        const rhs = parseConstOperand(rest[comma + 1 ..], consts) orelse return null;
        return width.wrap(if (op[1]) lhs + rhs else lhs - rhs);
    }
    return parseConstOperand(t, consts);
}

/// Signed byte offset of a write-through destination
/// (`store name+8, ...` -> 8, `memset name, ...` -> 0), or null
/// when the destination form does not parse.
fn writeThroughOffset(raw_text: []const u8) ?i128 {
    var i: usize = 0;
    while (i < raw_text.len and (raw_text[i] == 32 or raw_text[i] == 9)) i += 1;
    const kw = identAt(raw_text, i) orelse return null;
    i += kw.len;
    const dest = identAt(raw_text, i) orelse return null;
    i = std.mem.indexOfPos(u8, raw_text, i, dest) orelse return null;
    i += dest.len;
    while (i < raw_text.len and (raw_text[i] == 32 or raw_text[i] == 9)) i += 1;
    if (i < raw_text.len and (raw_text[i] == 43 or raw_text[i] == 45)) {
        const sign: i128 = if (raw_text[i] == 45) -1 else 1;
        i += 1;
        const digits_start = i;
        while (i < raw_text.len and raw_text[i] >= 48 and raw_text[i] <= 57) i += 1;
        if (i == digits_start) return null;
        const magnitude = std.fmt.parseInt(i128, raw_text[digits_start..i], 10) catch return null;
        return sign * magnitude;
    }
    return 0;
}

/// Byte width of a store/atomic_store value from its explicit
/// as-type suffix, or null when the suffix is absent or the
/// type name has no known fixed width (contract-negoffset-
/// 20261217). The value itself need not be constant; only the
/// written interval is priced.
fn storeTypeWidth(raw_text: []const u8) ?i128 {
    const comma = std.mem.indexOfScalar(u8, raw_text, 44) orelse return null;
    var tokens = std.mem.tokenizeAny(u8, raw_text[comma + 1 ..], " \t\r");
    while (tokens.next()) |word| {
        if (!std.mem.eql(u8, word, "as")) continue;
        const type_word = tokens.next() orelse return null;
        const widths = [_]struct { []const u8, i128 }{
            .{ "i8", 1 },   .{ "u8", 1 },   .{ "bool", 1 },
            .{ "i16", 2 },  .{ "u16", 2 },  .{ "f16", 2 },
            .{ "i32", 4 },  .{ "u32", 4 },  .{ "f32", 4 },
            .{ "i64", 8 },  .{ "u64", 8 },  .{ "f64", 8 },
            .{ "usize", 8 }, .{ "isize", 8 }, .{ "ptr", 8 },
            .{ "i128", 16 }, .{ "u128", 16 },
        };
        for (widths) |entry| {
            if (std.mem.eql(u8, type_word, entry[0])) return entry[1];
        }
        return null;
    }
    return null;
}

/// A store/atomic_store at a positive offset at or past the
/// subject width writes bytes disjoint from the subject value at
/// offset +0, so it neither establishes nor destroys the subject:
/// no credit and no invalidation/taint. On the negative side
/// (contract-negoffset-20261217) disjointness is credited only
/// when the store width is provable from an explicit
/// as-type suffix and the whole written interval ends strictly before
/// offset +0; an edge-touching or overlapping interval, a
/// missing suffix and an unknown type keep the conservative
/// mutation treatment. The SA surface syntax has no
/// negative-offset address form today, so this prices the
/// verifier raw_text form only and adds no syntax.
fn disjointOffsetStore(instruction: inst.Instruction, width: contract_facts.Width) bool {
    if (instruction.kind != .store and instruction.kind != .atomic_store) return false;
    const offset = writeThroughOffset(instruction.raw_text) orelse return false;
    if (offset >= contractWidthBytes(width)) return true;
    if (offset >= 0) return false;
    const store_width = storeTypeWidth(instruction.raw_text) orelse return false;
    return offset + store_width < 0;
}

/// Store value operand with its optional suffixes: a resolvable
/// constant, optionally followed by `as <type>` and/or an atomic
/// ordering word. Any other trailing junk establishes nothing.
fn parseStoreValue(text: []const u8, consts: []const LocalConst) ?i128 {
    var tokens = std.mem.tokenizeAny(u8, text, " \t\r");
    const first = tokens.next() orelse return null;
    const value = parseConstOperand(first, consts) orelse return null;
    var tok = tokens.next();
    if (tok) |word| {
        if (std.mem.eql(u8, word, "as")) {
            const type_word = tokens.next() orelse return null;
            const type_name = identAt(type_word, 0) orelse return null;
            if (type_name.len != type_word.len) return null;
            tok = tokens.next();
        }
    }
    if (tok) |word| {
        const orderings = [_][]const u8{ "relaxed", "acquire", "release", "acq_rel", "seq_cst" };
        var known = false;
        for (orderings) |ordering| {
            if (std.mem.eql(u8, word, ordering)) known = true;
        }
        if (!known) return null;
        if (tokens.next() != null) return null;
    }
    return value;
}

/// Constant value a plain assignment establishes for its bound
/// name (`name = <const expr>`, type-annotated left value
/// included), or null for any other right-hand side.
fn assignedConstValue(instruction: inst.Instruction, consts: []const LocalConst, width: contract_facts.Width) ?i128 {
    if (assignedSubjectName(instruction.raw_text) == null) return null;
    const eq = std.mem.indexOfScalar(u8, instruction.raw_text, 61) orelse return null;
    return parseConstExpr(instruction.raw_text[eq + 1 ..], consts, width);
}

/// Proven pointee constant a memcpy/memmove copies to its
/// destination (contract-memcpy-20261217): `memcpy dst, src,
/// <len>` / `memmove dst, src, <len>` with destination and source
/// offsets absent or +0, a resolvable length covering the contract
/// width, and a source name whose pointee constant is proven in
/// this scan. A borrow-alias source reads the aliased slot, not
/// the proven pointee, so it establishes nothing; a scalar local
/// constant is not a pointee proof either. Any other form
/// (short/unknown length, non-zero offset, trailing junk)
/// establishes nothing.
fn memCopyValue(
    instruction: inst.Instruction,
    consts: []const LocalConst,
    pointees: []const LocalConst,
    aliases: []const AliasBind,
    width: contract_facts.Width,
) ?i128 {
    const raw_text = instruction.raw_text;
    const offset = writeThroughOffset(raw_text) orelse return null;
    if (offset != 0) return null;
    const comma = std.mem.indexOfScalar(u8, raw_text, 44) orelse return null;
    const rest = raw_text[comma + 1 ..];
    const comma2 = std.mem.indexOfScalar(u8, rest, 44) orelse return null;
    const src_text = std.mem.trim(u8, rest[0..comma2], " \t\r");
    const src = identAt(src_text, 0) orelse return null;
    const src_rest = std.mem.trim(u8, src_text[src.len..], " \t\r");
    if (src_rest.len != 0) {
        // Source offset form `src+0` only; any other offset reads
        // bytes the pointee proof does not cover.
        if (src_rest[0] != 43) return null;
        const digits = src_rest[1..];
        if (digits.len == 0) return null;
        for (digits) |c| {
            if (c < 48 or c > 57) return null;
        }
        const magnitude = std.fmt.parseInt(i128, digits, 10) catch return null;
        if (magnitude != 0) return null;
    }
    if (!std.mem.eql(u8, resolveAliasRoot(aliases, src), src)) return null;
    const len = parseConstOperand(rest[comma2 + 1 ..], consts) orelse return null;
    if (len < contractWidthBytes(width)) return null;
    return lookupLocalConst(pointees, src);
}

/// Constant value a write establishes for its mutated subject
/// (contract-constcredit-20261217 expansion, memcpy destination
/// contract-memcpy-20261217): `store name+0, <const>` /
/// `atomic_store name, <const>` (offset absent or +0 only, value
/// a resolvable constant with optional `as <type>` / ordering
/// suffix), `memset name, <byte>, <len>` with a resolvable byte
/// and len covering the contract width (establishes the byte,
/// truncated to its low 8 bits as in the llvm.memset intrinsic
/// the SA primitive lowers to, repeated across the width and
/// signed-wrapped; contract-memset-20261217; a short length or
/// an unknown byte establishes nothing), `memcpy`/`memmove`
/// from a source
/// whose pointee constant is proven in this scan (see
/// memCopyValue), or a plain assignment of a resolvable constant
/// expression. Anything else (non-constant value, overlapping
/// offset, unknown operand) establishes nothing.
fn constWriteValue(
    instruction: inst.Instruction,
    consts: []const LocalConst,
    pointees: []const LocalConst,
    aliases: []const AliasBind,
    width: contract_facts.Width,
) ?i128 {
    const raw_text = instruction.raw_text;
    switch (instruction.kind) {
        .store, .atomic_store => {
            const offset = writeThroughOffset(raw_text) orelse return null;
            if (offset != 0) return null;
            const comma = std.mem.indexOfScalar(u8, raw_text, 44) orelse return null;
            return parseStoreValue(raw_text[comma + 1 ..], consts);
        },
        .memset => {
            const offset = writeThroughOffset(raw_text) orelse return null;
            if (offset != 0) return null;
            const comma = std.mem.indexOfScalar(u8, raw_text, 44) orelse return null;
            const rest = raw_text[comma + 1 ..];
            const comma2 = std.mem.indexOfScalar(u8, rest, 44) orelse return null;
            const byte = parseConstOperand(rest[0..comma2], consts) orelse return null;
            const len = parseConstOperand(rest[comma2 + 1 ..], consts) orelse return null;
            if (len < contractWidthBytes(width)) return null;
            const repeated_byte = @mod(byte, 256);
            const repeated = switch (width) {
                .i32 => repeated_byte * 0x01010101,
                .i64 => repeated_byte * 0x0101010101010101,
            };
            return width.wrap(repeated);
        },
        .memcpy, .memmove => return memCopyValue(instruction, consts, pointees, aliases, width),
        else => return assignedConstValue(instruction, consts, width),
    }
}

/// Does subject == value falsify an ensures atom that is fully
/// evaluable from that equality alone? Such a write taints the
/// subject: a later good write in scan order may be another branch
/// arm, so it must not re-establish the obligation.
fn constFalsifiesAtoms(atoms: []const contract_facts.Comparison, name: []const u8, value: i128) bool {
    for (atoms) |req| {
        const lhs = termValueWith(req.lhs, name, value) orelse continue;
        const rhs = termValueWith(req.rhs, name, value) orelse continue;
        const holds = switch (req.op) {
            .lt => lhs < rhs,
            .le => lhs <= rhs,
            .gt => lhs > rhs,
            .ge => lhs >= rhs,
            .eq => lhs == rhs,
            .ne => lhs != rhs,
        };
        if (!holds) return true;
    }
    return false;
}

fn constFalsifiesEnsures(options: VerifyOptions, name: []const u8, value: i128) bool {
    // Invariant atoms falsified by a constant write taint exactly
    // like ensures atoms (contract-userinv-20261217); the caller
    // passes obligations that already include them on establish /
    // preserve segments, and this covers exit / acyclic segments.
    // Per-loop invariant atoms likewise (contract-perloop-20261217).
    if (constFalsifiesAtoms(options.contract_requires, name, value)) return true;
    if (constFalsifiesAtoms(options.contract_invariant, name, value)) return true;
    for (options.contract_loop_invariants) |loop_inv| {
        if (constFalsifiesAtoms(loop_inv.atoms, name, value)) return true;
    }
    return false;
}

fn termValueWith(term: contract_facts.Term, name: []const u8, value: i128) ?i128 {
    if (term.var_name) |n| {
        return if (std.mem.eql(u8, n, name)) value else null;
    }
    return term.const_value;
}

/// Callee summary (contract-callee-20261217, muse 58484): attribute
/// lines before a called function are that callee's summary instead
/// of the global merge (attribute lines before an uncalled function
/// keep the entry-contract global merge, contract-attr unchanged).
/// At a call site, substituted callee requires must discharge from
/// caller facts before the call (unproven traps E2100; a requires
/// atom naming an unbound variable traps E2103, never skipped),
/// subject arguments invalidate exactly as contract-call, then
/// substituted callee ensures are issued as fresh facts, so an
/// ensures re-establishing the caller predicate restores it. An
/// ensures atom that cannot substitute (unknown variable, or `ret`
/// without a result binding) is skipped, leaving the conservative
/// invalidation in place. The summary is re-verified against the
/// callee body (contract-reverify-20261217) before the main scan;
/// a callee without a summary, and call_indirect, keep the
/// unconditional invalidation. No attributes = zero change.
fn callTargetName(raw_text: []const u8) ?[]const u8 {
    const idx = std.mem.indexOf(u8, raw_text, "call") orelse return null;
    var i = idx + "call".len;
    if (i < raw_text.len and raw_text[i] != 32 and raw_text[i] != 9) return null;
    while (i < raw_text.len and (raw_text[i] == 32 or raw_text[i] == 9)) i += 1;
    if (i >= raw_text.len or raw_text[i] != 64) return null;
    return identAt(raw_text, i + 1);
}

fn findCalleeSummary(options: VerifyOptions, name: []const u8) ?ContractCalleeSummary {
    for (options.contract_callees) |summary| {
        if (std.mem.eql(u8, summary.name, name)) return summary;
    }
    return null;
}

/// Primary name an argument segment passes: borrow `&name`, move
/// `^name`, bare `name`, else the first embedded `&name`.
fn primaryArgName(seg: []const u8) ?[]const u8 {
    const t = std.mem.trim(u8, seg, " \t\r");
    if (t.len == 0) return null;
    if (t[0] == 38 or t[0] == 94) return identAt(t, 1);
    if (identAt(t, 0)) |name| {
        if (name.len == t.len) return name;
    }
    var i: usize = 0;
    while (i < t.len) : (i += 1) {
        if (t[i] == 38) {
            if (identAt(t, i + 1)) |name| return name;
        }
    }
    return null;
}

/// Positional argument segments of a call, top-level comma split.
const CallSegIter = struct {
    text: []const u8,
    pos: usize,
    end: usize,

    fn init(raw_text: []const u8) ?CallSegIter {
        const open = std.mem.indexOfScalar(u8, raw_text, '(') orelse return null;
        const close = std.mem.lastIndexOfScalar(u8, raw_text, ')') orelse return null;
        if (close <= open) return null;
        return .{ .text = raw_text, .pos = open + 1, .end = close };
    }

    fn next(self: *CallSegIter) ?[]const u8 {
        if (self.pos >= self.end) return null;
        const seg_start = self.pos;
        var depth: usize = 0;
        var i = self.pos;
        while (i < self.end) : (i += 1) {
            const c = self.text[i];
            if (c == '(') depth += 1;
            if (c == ')' and depth > 0) depth -= 1;
            if (c == ',' and depth == 0) break;
        }
        self.pos = if (i < self.end) i + 1 else self.end;
        return self.text[seg_start..i];
    }
};

/// Substitute a summary term: parameter names map to the positional
/// argument root name, `ret` maps to the result-binding name.
/// Null when the term names anything else (unbound).
fn substituteSummaryTerm(
    term: contract_facts.Term,
    summary: ContractCalleeSummary,
    arg_roots: []const ?[]const u8,
    result_name: ?[]const u8,
) ?contract_facts.Term {
    const name = term.var_name orelse return term;
    if (std.mem.eql(u8, name, "ret")) {
        const bound = result_name orelse return null;
        return .{ .var_name = bound };
    }
    for (summary.params, 0..) |param, i| {
        if (std.mem.eql(u8, param, name)) {
            if (i >= arg_roots.len) return null;
            const root = arg_roots[i] orelse return null;
            return .{ .var_name = root };
        }
    }
    return null;
}

fn substituteSummaryCmp(
    cmp: contract_facts.Comparison,
    summary: ContractCalleeSummary,
    arg_roots: []const ?[]const u8,
    result_name: ?[]const u8,
) ?contract_facts.Comparison {
    const lhs = substituteSummaryTerm(cmp.lhs, summary, arg_roots, result_name) orelse return null;
    const rhs = substituteSummaryTerm(cmp.rhs, summary, arg_roots, result_name) orelse return null;
    return .{ .lhs = lhs, .op = cmp.op, .rhs = rhs };
}

/// Function header `@name(p1: ty, p2) -> ty:` name and parameter
/// names (slices into raw_text). Null for non-header lines.
const FuncHeader = struct {
    name: []const u8,
    params: []const []const u8,
};

fn parseFuncHeader(
    allocator: std.mem.Allocator,
    raw_text: []const u8,
) !?FuncHeader {
    const t = std.mem.trim(u8, raw_text, " \t\r");
    if (t.len == 0 or t[0] != 64) return null;
    const name = identAt(t, 1) orelse return null;
    var i = 1 + name.len;
    while (i < t.len and (t[i] == 32 or t[i] == 9)) i += 1;
    if (i >= t.len or t[i] != '(') return null;
    const close = std.mem.indexOfScalarPos(u8, t, i, ')') orelse return null;
    var params: std.ArrayList([]const u8) = .empty;
    errdefer params.deinit(allocator);
    const inside = std.mem.trim(u8, t[i + 1 .. close], " \t\r");
    if (inside.len != 0) {
        var it = std.mem.splitScalar(u8, inside, ',');
        while (it.next()) |segment| {
            const param = identAt(segment, 0) orelse {
                params.deinit(allocator);
                return null;
            };
            try params.append(allocator, param);
        }
    }
    return .{ .name = name, .params = try params.toOwnedSlice(allocator) };
}

/// Contract registry check on the checker main path (muse 56348).
/// Returns a trap report when facts cannot be issued, are contradictory,
/// or a requires entry does not discharge; null when the contract holds
/// or no contract was supplied. Facts describe entry values: a body
/// assignment to a contract subject invalidates its facts (subject
/// generation bump, muse 57213) before requires discharge, so a stale
/// entry fact can never prove a post-body requires entry.
fn comparisonMentionsRet(cmp: contract_facts.Comparison) bool {
    if (cmp.lhs.var_name) |n| if (std.mem.eql(u8, n, "ret")) return true;
    if (cmp.rhs.var_name) |n| if (std.mem.eql(u8, n, "ret")) return true;
    return false;
}

/// Ret-to-return binding (contract-ret-20261217, CB135 1.1): the term a
/// return instruction returns, when it is a plain name (optional move
/// prefix ^) or an integer constant. Anything else (no operand, borrow,
/// expression, multiple values) is outside the binding subset and
/// returns null, which the caller rejects loudly as E2103.
fn returnOperandTerm(raw_text: []const u8) ?contract_facts.Term {
    var t = std.mem.trim(u8, raw_text, " \t\r");
    if (!std.mem.startsWith(u8, t, "return")) return null;
    t = t["return".len..];
    if (t.len != 0 and t[0] != 32 and t[0] != 9) return null;
    t = std.mem.trim(u8, t, " \t\r");
    if (t.len == 0) return null;
    if (t[0] == 94) t = std.mem.trim(u8, t[1..], " \t\r");
    if (t.len == 0) return null;
    const c0 = t[0];
    if ((c0 >= 'a' and c0 <= 'z') or (c0 >= 'A' and c0 <= 'Z') or c0 == '_') {
        for (t) |c| {
            if (!((c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_'))
                return null;
        }
        return .{ .var_name = t };
    }
    const value = std.fmt.parseInt(i128, t, 10) catch return null;
    return .{ .const_value = value };
}

/// When a requires entry mentions `ret` (an @ensures predicate over the
/// return value), discharge runs once per return point with the binding
/// fact ret == <returned term> issued after subject invalidation, so
/// ensures predicates judge the actual return value. No return point or
/// an unbindable return operand traps loudly OutsideSubset (E2103);
/// a violated ensures traps PostconditionUnproven (E2101) as before.
/// Without ret in requires the check is unchanged.
/// CFG-aware callee body check (contract-cfgbody-20261217, muse
/// 58584): in body mode, enumerate acyclic CFG paths from entry to
/// each return (or fallthrough off the end) and run the registry
/// scan per path, so a branchy or multi-return callee that
/// re-establishes its @ensures on every path discharges, while any
/// path that does not traps. Loop-invariant body check
/// (contract-loopinv-20261217, muse 58677): a body with exactly one
/// back edge is checked by induction with the ensures as the loop
/// invariant, the invariant point at the back-edge instruction.
/// Zero-iteration paths from entry to a return without crossing the
/// back edge discharge as acyclic paths; the establishment segment
/// from entry to the first reach of the back-edge instruction
/// discharges the ensures (ret atoms excluded, no return reached);
/// the preservation segment from the back-edge target back to the
/// back-edge instruction discharges the ensures with
/// requires+ensures as entry facts; exit paths from the loop head
/// to a return without crossing the back edge discharge with
/// requires+ensures as entry facts and ret bound at the return.
/// More than one back edge (nested loops), try/early_return/panic,
/// an unresolvable branch target, or more paths than the cap falls
/// back to the conservative linear scan (taint never clears,
/// no credit in a control-flow body): the fallback over-rejects
/// loudly, never silently accepts. Main mode is unchanged.
/// Nested-loop multi-back-edge invariant check
/// (contract-nestloop-20261217, muse 58742): up to four back edges
/// are checked by induction with the ensures as the invariant at
/// every back-edge instruction. The entry pass records an
/// establishment segment each time it reaches a back edge and
/// zero-iteration acyclic paths at returns; a head pass from each
/// distinct back-edge target records a preservation segment each
/// time it reaches a back edge and exit paths at returns, with
/// requires+ensures as entry facts. Crossing a back-edge
/// instruction continues only along its non-back-edge forward
/// target, so a recorded segment may traverse an inner loop's
/// back edge on its way to an outer one; every segment obligation
/// is the ensures itself, and the head passes cover re-entry
/// after any number of inner iterations. More than four back
/// edges keeps the conservative linear fallback.
/// Per-loop distinct invariants (contract-perloop-20261217, muse
/// 58825): @invariant(LABEL, P) before the callee binds P to the
/// loop headed LABEL, so nested loops carry different invariants
/// instead of one conjunction for every back edge. A segment
/// ending at a back edge owes the atoms bound to that back edge's
/// head(s); a segment starting at a head assumes the atoms bound
/// to that head. A label that is not a loop head in the callee
/// body traps E2103 at re-verification, never silently applied to
/// another loop. Plain @invariant(P) still applies at every back
/// edge, and the linear fallback owes every invariant atom.
/// Other-loop atoms (contract-otherloop-20261217, muse 58907):
/// when one head's interval [head, last back edge] strictly
/// contains another's, the enclosing head's atoms join the
/// enclosed head's segments both as entry facts (segments
/// starting at the enclosed head) and as obligations (segments
/// ending at a back edge to the enclosed head), so an exit proof
/// may use the enclosing invariant and an inner establishment may
/// use the outer hypothesis, while the enclosing invariant must
/// hold at enclosed head arrivals and be preserved across
/// enclosed iterations -- assumption paired with obligation,
/// never assumed without basis. Sibling loops (neither interval
/// contains the other) neither owe nor assume each other's atoms.
const max_cfg_paths: usize = 64;
const max_cfg_instructions: usize = 4096;
const max_back_edges: usize = 4;

const CfgPathKind = enum { acyclic, establish, preserve, exit };

const CfgPath = struct {
    indices: []usize,
    return_index: ?usize,
    kind: CfgPathKind,
    // Per-loop distinct invariants (contract-perloop-20261217):
    // head_label is the loop head a preservation/exit segment
    // starts at; back_labels are the loop heads the back-edge
    // instruction ending an establishment/preservation segment
    // jumps to (two when both branch targets are back edges).
    head_label: ?[]const u8 = null,
    back_labels: [2]?[]const u8 = .{ null, null },
};

fn labelNameOf(raw_text: []const u8) ?[]const u8 {
    const t = std.mem.trim(u8, raw_text, " \t\r");
    if (t.len < 2 or t[t.len - 1] != 58) return null;
    return identAt(t, 0);
}

fn branchTargets(raw_text: []const u8, out: *[2]?[]const u8) bool {
    const arrow = std.mem.indexOf(u8, raw_text, "->") orelse return false;
    var it = std.mem.splitScalar(u8, raw_text[arrow + 2 ..], 44);
    var n: usize = 0;
    while (it.next()) |part| {
        if (n >= 2) return false;
        const t = std.mem.trim(u8, part, " \t\r");
        const name = identAt(t, 0) orelse return false;
        if (name.len != t.len) return false;
        out[n] = name;
        n += 1;
    }
    return n == 2;
}

fn jumpTarget(raw_text: []const u8) ?[]const u8 {
    const t = std.mem.trim(u8, raw_text, " \t\r");
    const kw = identAt(t, 0) orelse return null;
    if (!std.mem.eql(u8, kw, "jmp")) return null;
    const rest = std.mem.trim(u8, t[kw.len..], " \t\r");
    const name = identAt(rest, 0) orelse return null;
    if (name.len != rest.len) return null;
    return name;
}

fn labelIndexOf(labels: []const ?[]const u8, name: []const u8) ?usize {
    for (labels, 0..) |label, i| {
        if (label) |n| if (std.mem.eql(u8, n, name)) return i;
    }
    return null;
}

const CfgWalkMode = enum { acyclic, entry, head };

const CfgWalk = struct {
    allocator: std.mem.Allocator,
    instructions: []const inst.Instruction,
    labels: []const ?[]const u8,
    visited: []bool,
    current: *std.ArrayList(usize),
    paths: *std.ArrayList(CfgPath),
    fallback: bool,
    mode: CfgWalkMode,
    // Back-edge instruction indices in the loop modes; the
    // invariant points. Empty in acyclic mode.
    back_edges: []const usize,
    // Loop head label of the current head pass (per-loop distinct
    // invariants); null in entry/acyclic modes.
    head_label: ?[]const u8 = null,

    fn isBackEdge(self: *CfgWalk, i: usize) bool {
        for (self.back_edges) |back| {
            if (back == i) return true;
        }
        return false;
    }

    fn labelIndex(self: *CfgWalk, name: []const u8) ?usize {
        return labelIndexOf(self.labels, name);
    }

    fn record(self: *CfgWalk, kind: CfgPathKind, return_index: ?usize, back_labels: [2]?[]const u8) std.mem.Allocator.Error!void {
        if (self.paths.items.len >= max_cfg_paths) {
            self.fallback = true;
            return;
        }
        try self.paths.append(self.allocator, .{
            .indices = try self.allocator.dupe(usize, self.current.items),
            .return_index = return_index,
            .kind = kind,
            .head_label = self.head_label,
            .back_labels = back_labels,
        });
    }

    // Loop head labels a back-edge instruction jumps to: branch or
    // jump targets at or before the instruction.
    fn backLabels(self: *CfgWalk, i: usize) [2]?[]const u8 {
        var out: [2]?[]const u8 = .{ null, null };
        const instruction = self.instructions[i];
        var names: [2]?[]const u8 = .{ null, null };
        var name_count: usize = 0;
        switch (instruction.kind) {
            .jmp => {
                if (jumpTarget(instruction.raw_text)) |name| {
                    names[0] = name;
                    name_count = 1;
                }
            },
            .br, .br_null => {
                if (branchTargets(instruction.raw_text, &names)) name_count = 2;
            },
            else => {},
        }
        var n: usize = 0;
        for (names[0..name_count]) |maybe_name| {
            if (self.labelIndex(maybe_name.?)) |target| {
                if (target <= i and n < out.len) {
                    out[n] = maybe_name;
                    n += 1;
                }
            }
        }
        return out;
    }

    // At a back-edge instruction: continue only along forward
    // targets (a jmp back edge has none; a branch back edge's other
    // target may itself be a back-edge target, in which case the
    // path ends here and the head passes cover re-entry).
    fn walkNonBackTargets(self: *CfgWalk, i: usize) std.mem.Allocator.Error!void {
        const instruction = self.instructions[i];
        switch (instruction.kind) {
            .jmp => {},
            .br, .br_null => {
                var targets: [2]?[]const u8 = .{ null, null };
                if (!branchTargets(instruction.raw_text, &targets)) {
                    self.fallback = true;
                    return;
                }
                for (targets) |maybe_name| {
                    const target = self.labelIndex(maybe_name.?) orelse {
                        self.fallback = true;
                        return;
                    };
                    if (target > i) try self.walk(target);
                    if (self.fallback) return;
                }
            },
            else => self.fallback = true,
        }
    }

    fn walk(self: *CfgWalk, i: usize) std.mem.Allocator.Error!void {
        if (self.fallback) return;
        if (i >= self.instructions.len) {
            // Fallthrough off the end: an exit path in head mode, an
            // acyclic path otherwise.
            switch (self.mode) {
                .acyclic, .entry => try self.record(.acyclic, null, .{ null, null }),
                .head => try self.record(.exit, null, .{ null, null }),
            }
            return;
        }
        if (self.visited[i]) {
            // A cycle the back-edge induction does not cover:
            // conservative linear fallback.
            self.fallback = true;
            return;
        }
        self.visited[i] = true;
        try self.current.append(self.allocator, i);
        defer {
            _ = self.current.pop();
            self.visited[i] = false;
        }
        if (self.isBackEdge(i)) {
            switch (self.mode) {
                .entry => try self.record(.establish, null, self.backLabels(i)),
                .head => try self.record(.preserve, null, self.backLabels(i)),
                .acyclic => unreachable,
            }
            if (!self.fallback) try self.walkNonBackTargets(i);
            return;
        }
        const instruction = self.instructions[i];
        switch (instruction.kind) {
            .return_ => switch (self.mode) {
                .acyclic, .entry => try self.record(.acyclic, i, .{ null, null }),
                .head => try self.record(.exit, i, .{ null, null }),
            },
            .try_, .early_return, .panic, .panic_msg => self.fallback = true,
            .jmp => {
                const name = jumpTarget(instruction.raw_text) orelse {
                    self.fallback = true;
                    return;
                };
                const target = self.labelIndex(name) orelse {
                    self.fallback = true;
                    return;
                };
                try self.walk(target);
            },
            .br, .br_null => {
                var targets: [2]?[]const u8 = .{ null, null };
                if (!branchTargets(instruction.raw_text, &targets)) {
                    self.fallback = true;
                    return;
                }
                for (targets) |maybe_name| {
                    const target = self.labelIndex(maybe_name.?) orelse {
                        self.fallback = true;
                        return;
                    };
                    try self.walk(target);
                    if (self.fallback) return;
                }
            },
            else => try self.walk(i + 1),
        }
    }
};

/// Enumerate CFG paths, or null when the body must use the
/// conservative linear fallback. Caller frees path indices.
fn enumerateCfgPaths(
    allocator: std.mem.Allocator,
    instructions: []const inst.Instruction,
) std.mem.Allocator.Error!?[]CfgPath {
    if (instructions.len == 0 or instructions.len > max_cfg_instructions) return null;
    const labels = try allocator.alloc(?[]const u8, instructions.len);
    defer allocator.free(labels);
    for (instructions, 0..) |instruction, i| {
        labels[i] = if (instruction.kind == .label) labelNameOf(instruction.raw_text) else null;
    }
    const visited = try allocator.alloc(bool, instructions.len);
    defer allocator.free(visited);
    @memset(visited, false);
    var current: std.ArrayList(usize) = .empty;
    defer current.deinit(allocator);
    var paths: std.ArrayList(CfgPath) = .empty;
    errdefer {
        for (paths.items) |path| allocator.free(path.indices);
        paths.deinit(allocator);
    }
    // Pre-scan back edges (branch/jump target at or before the
    // instruction). Unresolvable targets are not counted here; the
    // walk falls back if it reaches one. More than max_back_edges
    // back-edge instructions keeps the conservative linear
    // fallback. Heads are the distinct back-edge targets.
    var back_edges: [max_back_edges + 1]usize = undefined;
    var back_count: usize = 0;
    var heads: [2 * (max_back_edges + 1)]usize = undefined;
    var head_count: usize = 0;
    for (instructions, 0..) |instruction, i| {
        var names: [2]?[]const u8 = .{ null, null };
        var name_count: usize = 0;
        switch (instruction.kind) {
            .jmp => {
                if (jumpTarget(instruction.raw_text)) |name| {
                    names[0] = name;
                    name_count = 1;
                }
            },
            .br, .br_null => {
                if (branchTargets(instruction.raw_text, &names)) name_count = 2;
            },
            else => {},
        }
        var is_back = false;
        for (names[0..name_count]) |maybe_name| {
            if (labelIndexOf(labels, maybe_name.?)) |target| {
                if (target <= i) {
                    is_back = true;
                    var seen_head = false;
                    for (heads[0..head_count]) |head| {
                        if (head == target) seen_head = true;
                    }
                    if (!seen_head and head_count < heads.len) {
                        heads[head_count] = target;
                        head_count += 1;
                    }
                }
            }
        }
        if (is_back) {
            if (back_count < back_edges.len) back_edges[back_count] = i;
            back_count += 1;
        }
    }
    if (back_count > max_back_edges) return null;
    var ctx = CfgWalk{
        .allocator = allocator,
        .instructions = instructions,
        .labels = labels,
        .visited = visited,
        .current = &current,
        .paths = &paths,
        .fallback = false,
        .mode = .acyclic,
        .back_edges = &.{},
    };
    if (back_count == 0) {
        try ctx.walk(0);
    } else {
        // Induction passes: entry (zero-iteration + establishment),
        // then a head pass (preservation + exit) from each distinct
        // back-edge target.
        ctx.back_edges = back_edges[0..back_count];
        ctx.mode = .entry;
        try ctx.walk(0);
        for (heads[0..head_count]) |head| {
            if (ctx.fallback) break;
            @memset(visited, false);
            current.clearRetainingCapacity();
            ctx.mode = .head;
            ctx.head_label = labels[head];
            try ctx.walk(head);
        }
    }
    if (ctx.fallback or paths.items.len == 0) {
        for (paths.items) |path| allocator.free(path.indices);
        paths.deinit(allocator);
        return null;
    }
    return try paths.toOwnedSlice(allocator);
}

/// Append the per-loop invariant atoms bound to one loop head
/// label (contract-perloop-20261217); several lines for one label
/// merge as a conjunction.
fn appendLoopAtoms(
    allocator: std.mem.Allocator,
    list: *std.ArrayList(contract_facts.Comparison),
    options: VerifyOptions,
    label: []const u8,
) std.mem.Allocator.Error!void {
    for (options.contract_loop_invariants) |loop_inv| {
        if (std.mem.eql(u8, loop_inv.label, label)) {
            try list.appendSlice(allocator, loop_inv.atoms);
        }
    }
}

/// One loop head's interval in a body slice
/// (contract-otherloop-20261217): the head label instruction and
/// the last back-edge instruction targeting it.
const LoopHeadInterval = struct {
    label: []const u8,
    head_index: usize,
    last_back_index: usize,
};

/// Head intervals for every back-edge target in the body slice,
/// one per distinct head label (first label definition, the same
/// head definition enumerateCfgPaths uses). Caller frees.
fn loopHeadIntervals(
    allocator: std.mem.Allocator,
    instructions: []const inst.Instruction,
) std.mem.Allocator.Error![]LoopHeadInterval {
    const labels = try allocator.alloc(?[]const u8, instructions.len);
    defer allocator.free(labels);
    for (instructions, 0..) |instruction, i| {
        labels[i] = if (instruction.kind == .label) labelNameOf(instruction.raw_text) else null;
    }
    var intervals: std.ArrayList(LoopHeadInterval) = .empty;
    errdefer intervals.deinit(allocator);
    for (instructions, 0..) |instruction, i| {
        var names: [2]?[]const u8 = .{ null, null };
        var name_count: usize = 0;
        switch (instruction.kind) {
            .jmp => {
                if (jumpTarget(instruction.raw_text)) |name| {
                    names[0] = name;
                    name_count = 1;
                }
            },
            .br, .br_null => {
                if (branchTargets(instruction.raw_text, &names)) name_count = 2;
            },
            else => {},
        }
        for (names[0..name_count]) |maybe_name| {
            const name = maybe_name.?;
            const target = labelIndexOf(labels, name) orelse continue;
            if (target > i) continue;
            var seen = false;
            for (intervals.items) |*interval| {
                if (std.mem.eql(u8, interval.label, name)) {
                    if (i > interval.last_back_index) interval.last_back_index = i;
                    seen = true;
                }
            }
            if (!seen) try intervals.append(allocator, .{
                .label = name,
                .head_index = target,
                .last_back_index = i,
            });
        }
    }
    return intervals.toOwnedSlice(allocator);
}

/// Does the head interval of `outer_label` strictly contain the
/// head interval of `inner_label` (contract-otherloop-20261217)?
/// Overlapping but unnested intervals enclose neither way, so
/// sibling and irreducible shapes assume nothing across loops.
fn headEncloses(intervals: []const LoopHeadInterval, outer_label: []const u8, inner_label: []const u8) bool {
    var outer: ?LoopHeadInterval = null;
    var inner: ?LoopHeadInterval = null;
    for (intervals) |interval| {
        if (std.mem.eql(u8, interval.label, outer_label)) outer = interval;
        if (std.mem.eql(u8, interval.label, inner_label)) inner = interval;
    }
    const o = outer orelse return false;
    const n = inner orelse return false;
    return o.head_index < n.head_index and n.last_back_index < o.last_back_index;
}

/// Successors of one instruction in the body CFG
/// (contract-dominator-20261217): jump/branch targets, fallthrough
/// otherwise, none for return/try/early_return/panic. Null when a
/// jump or branch target does not resolve to a label in the slice:
/// an unknown edge could enter any loop head from outside, so no
/// dominator basis exists.
fn cfgSuccessors(
    instructions: []const inst.Instruction,
    labels: []const ?[]const u8,
    i: usize,
    out: *[2]usize,
) ?usize {
    const instruction = instructions[i];
    switch (instruction.kind) {
        .jmp => {
            const name = jumpTarget(instruction.raw_text) orelse return null;
            out[0] = labelIndexOf(labels, name) orelse return null;
            return 1;
        },
        .br, .br_null => {
            var names: [2]?[]const u8 = .{ null, null };
            if (!branchTargets(instruction.raw_text, &names)) return null;
            for (names, 0..) |maybe_name, j| {
                out[j] = labelIndexOf(labels, maybe_name.?) orelse return null;
            }
            return 2;
        },
        .return_, .try_, .early_return, .panic, .panic_msg => return 0,
        else => {
            if (i + 1 >= instructions.len) return 0;
            out[0] = i + 1;
            return 1;
        },
    }
}

/// Immediate dominators of the body CFG from the slice entry
/// (instruction 0), Cooper-Harvey-Kennedy iterative algorithm
/// (contract-dominator-20261217). idom[0] = 0; unreachable
/// instructions keep idom -1. Null when any jump/branch target is
/// unresolvable: dominance is then not established for any pair,
/// so no enclosing assumption or obligation is given. Caller
/// frees.
fn bodyDominators(
    allocator: std.mem.Allocator,
    instructions: []const inst.Instruction,
) std.mem.Allocator.Error!?[]i64 {
    const n = instructions.len;
    if (n == 0) return null;
    const labels = try allocator.alloc(?[]const u8, n);
    defer allocator.free(labels);
    for (instructions, 0..) |instruction, i| {
        labels[i] = if (instruction.kind == .label) labelNameOf(instruction.raw_text) else null;
    }
    var preds = try allocator.alloc(std.ArrayList(usize), n);
    for (preds) |*pred| pred.* = .empty;
    defer {
        for (preds) |*pred| pred.deinit(allocator);
        allocator.free(preds);
    }
    for (0..n) |i| {
        var succ: [2]usize = undefined;
        const count = cfgSuccessors(instructions, labels, i, &succ) orelse return null;
        for (succ[0..count]) |target| {
            try preds[target].append(allocator, i);
        }
    }
    // Iterative DFS postorder from the entry.
    const visited = try allocator.alloc(bool, n);
    defer allocator.free(visited);
    @memset(visited, false);
    const po_index = try allocator.alloc(i64, n);
    defer allocator.free(po_index);
    @memset(po_index, -1);
    var postorder: std.ArrayList(usize) = .empty;
    defer postorder.deinit(allocator);
    const Frame = struct { node: usize, succ: [2]usize, count: usize, next: usize };
    var stack: std.ArrayList(Frame) = .empty;
    defer stack.deinit(allocator);
    visited[0] = true;
    {
        var succ: [2]usize = undefined;
        const count = cfgSuccessors(instructions, labels, 0, &succ).?;
        try stack.append(allocator, .{ .node = 0, .succ = succ, .count = count, .next = 0 });
    }
    while (stack.items.len > 0) {
        const frame = &stack.items[stack.items.len - 1];
        if (frame.next < frame.count) {
            const target = frame.succ[frame.next];
            frame.next += 1;
            if (!visited[target]) {
                visited[target] = true;
                var succ: [2]usize = undefined;
                const count = cfgSuccessors(instructions, labels, target, &succ).?;
                try stack.append(allocator, .{ .node = target, .succ = succ, .count = count, .next = 0 });
            }
        } else {
            po_index[frame.node] = @intCast(postorder.items.len);
            try postorder.append(allocator, frame.node);
            _ = stack.pop();
        }
    }
    const idom = try allocator.alloc(i64, n);
    errdefer allocator.free(idom);
    @memset(idom, -1);
    idom[0] = 0;
    var changed = true;
    while (changed) {
        changed = false;
        // Reverse postorder, entry last in postorder.
        var rpo_i = postorder.items.len;
        while (rpo_i > 0) {
            rpo_i -= 1;
            const node = postorder.items[rpo_i];
            if (node == 0) continue;
            var new_idom: i64 = -1;
            for (preds[node].items) |pred| {
                if (idom[pred] == -1) continue;
                if (new_idom == -1) {
                    new_idom = @intCast(pred);
                } else {
                    new_idom = intersectDominators(@intCast(pred), new_idom, po_index, idom);
                }
            }
            if (new_idom != -1 and idom[node] != new_idom) {
                idom[node] = new_idom;
                changed = true;
            }
        }
    }
    return idom;
}

fn intersectDominators(a_in: i64, b_in: i64, po_index: []const i64, idom: []const i64) i64 {
    var a = a_in;
    var b = b_in;
    while (a != b) {
        while (po_index[@intCast(a)] < po_index[@intCast(b)]) a = idom[@intCast(a)];
        while (po_index[@intCast(b)] < po_index[@intCast(a)]) b = idom[@intCast(b)];
    }
    return a;
}

/// Does the outer head dominate the inner head in the body CFG
/// (contract-dominator-20261217)? An unreachable inner head has no
/// dominator basis and is dominated by nothing but itself.
fn dominatesHead(idom: []const i64, outer: usize, inner: usize) bool {
    if (outer == inner) return true;
    if (idom[inner] == -1) return false;
    var cur = inner;
    var steps: usize = 0;
    while (steps <= idom.len) : (steps += 1) {
        cur = @intCast(idom[cur]);
        if (cur == outer) return true;
        if (cur == 0) return outer == 0;
    }
    return false;
}

fn appendLoopAtomsOnce(
    allocator: std.mem.Allocator,
    list: *std.ArrayList(contract_facts.Comparison),
    options: VerifyOptions,
    label: []const u8,
    seen: *std.ArrayList([]const u8),
) std.mem.Allocator.Error!void {
    for (seen.items) |seen_label| {
        if (std.mem.eql(u8, seen_label, label)) return;
    }
    try seen.append(allocator, label);
    try appendLoopAtoms(allocator, list, options, label);
}

/// Append the per-loop invariant atoms bound to one loop head
/// label plus the atoms bound to every enclosing head
/// (contract-otherloop-20261217), each label once per segment
/// list. Enclosing determination (contract-dominator-20261217):
/// the enclosing head's interval strictly contains the enclosed
/// head's interval AND the enclosing head dominates the enclosed
/// head in the body CFG. Interval containment alone gave the
/// enclosing assumption to a loop entered by a jump from outside
/// its enclosing interval; without a dominator basis the atoms
/// are neither assumed nor owed.
fn appendLoopAtomsWithEnclosing(
    allocator: std.mem.Allocator,
    list: *std.ArrayList(contract_facts.Comparison),
    options: VerifyOptions,
    intervals: []const LoopHeadInterval,
    dominators: ?[]const i64,
    label: []const u8,
    seen: *std.ArrayList([]const u8),
) std.mem.Allocator.Error!void {
    try appendLoopAtomsOnce(allocator, list, options, label, seen);
    const idom = dominators orelse return;
    var inner_head: ?usize = null;
    for (intervals) |interval| {
        if (std.mem.eql(u8, interval.label, label)) inner_head = interval.head_index;
    }
    const inner = inner_head orelse return;
    for (intervals) |interval| {
        if (headEncloses(intervals, interval.label, label) and dominatesHead(idom, interval.head_index, inner)) {
            try appendLoopAtomsOnce(allocator, list, options, interval.label, seen);
        }
    }
}

fn checkContract(
    allocator: std.mem.Allocator,
    options: VerifyOptions,
    instructions: []const inst.Instruction,
    raw_text: []const u8,
    mode: ContractMode,
) std.mem.Allocator.Error!?trap.TrapReport {
    if (options.contract_facts.len == 0 and options.contract_requires.len == 0 and options.contract_callees.len == 0 and options.contract_invariant.len == 0 and options.contract_loop_invariants.len == 0) return null;
    if (mode == .main and (options.contract_invariant.len != 0 or options.contract_loop_invariants.len != 0)) {
        // A user-written invariant is an internal induction
        // proposition checked against the callee body, never an
        // entry assumption (contract-userinv-20261217).
        return contractTrap(error.OutsideSubset, raw_text, "contract @invariant outside callee body re-verification");
    }
    if (mode == .main and options.contract_callees.len != 0) {
        if (try reverifyCalleeSummaries(allocator, options, instructions)) |report| {
            return report;
        }
    }
    var has_ret_req = false;
    for (options.contract_requires) |req| {
        if (comparisonMentionsRet(req)) has_ret_req = true;
    }
    if (mode == .body) {
        if (try enumerateCfgPaths(allocator, instructions)) |paths| {
            defer {
                for (paths) |path| allocator.free(path.indices);
                allocator.free(paths);
            }
            // Loop-invariant segments (contract-loopinv-20261217):
            // establishment/preservation obligations exclude ret
            // atoms (no return is reached), and preservation/exit
            // scans take requires+ensures as entry facts (the
            // invariant hypothesis at the back-edge instruction).
            var ensures_no_ret: std.ArrayList(contract_facts.Comparison) = .empty;
            defer ensures_no_ret.deinit(allocator);
            for (options.contract_requires) |req| {
                if (!comparisonMentionsRet(req)) try ensures_no_ret.append(allocator, req);
            }
            // User-written invariant atoms join the ensures as the
            // induction invariant (contract-userinv-20261217):
            // establishment/preservation obligations include them,
            // head/exit entry facts assume them, exit and
            // zero-iteration obligations stay the ensures alone.
            // Per-loop distinct invariants
            // (contract-perloop-20261217): a segment ending at a
            // back edge owes the atoms bound to that back edge's
            // head(s) on top of the ensures and any plain
            // @invariant; a segment starting at a head assumes the
            // atoms bound to that head. Other-loop atoms
            // (contract-otherloop-20261217): atoms bound to a head
            // whose interval strictly contains the segment head's
            // interval join both sides -- assumed on segments
            // starting at the enclosed head, owed on segments
            // ending at a back edge to the enclosed head -- so an
            // exit proof may use the enclosing invariant while the
            // enclosing invariant must hold at enclosed head
            // arrivals and be preserved across enclosed
            // iterations. Sibling loops' atoms are neither owed
            // nor assumed (conservative: no assumption without a
            // covering establishment/preservation segment).
            // Enclosing determination also requires the enclosing
            // head to dominate the enclosed head in the body CFG
            // (contract-dominator-20261217): a loop entered by a
            // jump from outside its enclosing interval neither
            // assumes nor owes the enclosing atoms.
            const head_intervals = try loopHeadIntervals(allocator, instructions);
            defer allocator.free(head_intervals);
            // Dominator determination for enclosing heads
            // (contract-dominator-20261217): computed only when
            // per-loop invariants exist; null (unresolvable jump
            // target) gives no enclosing pair.
            const dominators: ?[]i64 = if (options.contract_loop_invariants.len != 0)
                try bodyDominators(allocator, instructions)
            else
                null;
            defer if (dominators) |d| allocator.free(d);
            var saw_return = false;
            for (paths) |path| {
                var invariant_obligations: std.ArrayList(contract_facts.Comparison) = .empty;
                defer invariant_obligations.deinit(allocator);
                try invariant_obligations.appendSlice(allocator, ensures_no_ret.items);
                try invariant_obligations.appendSlice(allocator, options.contract_invariant);
                var owed_labels: std.ArrayList([]const u8) = .empty;
                defer owed_labels.deinit(allocator);
                for (path.back_labels) |maybe_label| {
                    if (maybe_label) |label| try appendLoopAtomsWithEnclosing(allocator, &invariant_obligations, options, head_intervals, dominators, label, &owed_labels);
                }
                var invariant_facts: std.ArrayList(contract_facts.Comparison) = .empty;
                defer invariant_facts.deinit(allocator);
                try invariant_facts.appendSlice(allocator, options.contract_facts);
                try invariant_facts.appendSlice(allocator, ensures_no_ret.items);
                try invariant_facts.appendSlice(allocator, options.contract_invariant);
                var assumed_labels: std.ArrayList([]const u8) = .empty;
                defer assumed_labels.deinit(allocator);
                if (path.head_label) |label| try appendLoopAtomsWithEnclosing(allocator, &invariant_facts, options, head_intervals, dominators, label, &assumed_labels);
                var path_options = options;
                switch (path.kind) {
                    .acyclic => {},
                    .establish => path_options.contract_requires = invariant_obligations.items,
                    .preserve => {
                        path_options.contract_facts = invariant_facts.items;
                        path_options.contract_requires = invariant_obligations.items;
                    },
                    .exit => path_options.contract_facts = invariant_facts.items,
                }
                var bind_ret: ?contract_facts.Term = null;
                if (path.return_index) |ri| {
                    saw_return = true;
                    if (has_ret_req) {
                        bind_ret = returnOperandTerm(instructions[ri].raw_text) orelse {
                            return contractTrap(error.OutsideSubset, instructions[ri].raw_text, "contract ensures over ret has unbindable return operand");
                        };
                    }
                } else if (has_ret_req and (path.kind == .acyclic or path.kind == .exit)) {
                    return contractTrap(error.OutsideSubset, raw_text, "contract ensures over ret but a path has no return point");
                }
                const path_instructions = try allocator.alloc(inst.Instruction, path.indices.len);
                defer allocator.free(path_instructions);
                for (path.indices, 0..) |idx, j| path_instructions[j] = instructions[idx];
                if (try checkContractOnce(allocator, path_options, path_instructions, raw_text, bind_ret, mode, true)) |report| {
                    return report;
                }
            }
            if (has_ret_req and !saw_return) {
                return contractTrap(error.OutsideSubset, raw_text, "contract ensures over ret but no return point");
            }
            return null;
        }
    }
    // Linear fallback (over back-edge/path caps, try/early_return/
    // panic, unresolvable target): invariant atoms join the
    // obligations so the conservative scan over-rejects an honest
    // user-invariant loop exactly like an ensures-invariant one,
    // never silently accepts (contract-userinv-20261217).
    var fallback_requires: std.ArrayList(contract_facts.Comparison) = .empty;
    defer fallback_requires.deinit(allocator);
    var scan_options = options;
    if (mode == .body and (options.contract_invariant.len != 0 or options.contract_loop_invariants.len != 0)) {
        try fallback_requires.appendSlice(allocator, options.contract_requires);
        try fallback_requires.appendSlice(allocator, options.contract_invariant);
        for (options.contract_loop_invariants) |loop_inv| {
            try fallback_requires.appendSlice(allocator, loop_inv.atoms);
        }
        scan_options.contract_requires = fallback_requires.items;
    }
    if (!has_ret_req) return checkContractOnce(allocator, scan_options, instructions, raw_text, null, mode, false);
    var saw_return = false;
    for (instructions) |instruction| {
        if (instruction.kind != .return_) continue;
        saw_return = true;
        const term = returnOperandTerm(instruction.raw_text) orelse {
            return contractTrap(error.OutsideSubset, instruction.raw_text, "contract ensures over ret has unbindable return operand");
        };
        if (try checkContractOnce(allocator, scan_options, instructions, raw_text, term, mode, false)) |report| {
            return report;
        }
    }
    if (!saw_return) {
        return contractTrap(error.OutsideSubset, raw_text, "contract ensures over ret but no return point");
    }
    return null;
}

fn summaryTermBound(term: contract_facts.Term, summary: ContractCalleeSummary) bool {
    const name = term.var_name orelse return true;
    if (std.mem.eql(u8, name, "ret")) return true;
    for (summary.params) |param| {
        if (std.mem.eql(u8, param, name)) return true;
    }
    return false;
}

/// One invariant atom's bound-name check (contract-userinv-20261217,
/// reused for per-loop atoms in contract-perloop-20261217): ret
/// traps E2100, a name bound to no parameter and no body
/// assignment/mutation traps E2103.
fn invariantBoundTrap(
    summary: ContractCalleeSummary,
    body: []const inst.Instruction,
    inv: contract_facts.Comparison,
) ?trap.TrapReport {
    for ([_]contract_facts.Term{ inv.lhs, inv.rhs }) |term| {
        const name = term.var_name orelse continue;
        if (std.mem.eql(u8, name, "ret")) {
            return contractTrap(error.PreconditionUnproven, summary.name, "contract @invariant mentions ret");
        }
        var bound = false;
        for (summary.params) |param| {
            if (std.mem.eql(u8, param, name)) bound = true;
        }
        if (!bound) {
            for (body) |instruction| {
                if (assignedSubjectName(instruction.raw_text)) |assigned| {
                    if (std.mem.eql(u8, assigned, name)) bound = true;
                }
                if (mutatedSubjectName(instruction)) |mutated| {
                    if (std.mem.eql(u8, mutated, name)) bound = true;
                }
            }
        }
        if (!bound) {
            return contractTrap(error.OutsideSubset, summary.name, "contract @invariant mentions unbound name");
        }
    }
    return null;
}

/// Is `label` a loop head in this body slice: some branch/jump at
/// or after the label instruction targets it (a back edge), the
/// same head definition enumerateCfgPaths uses
/// (contract-perloop-20261217).
fn isLoopHeadLabel(body: []const inst.Instruction, label: []const u8) bool {
    var label_index: ?usize = null;
    for (body, 0..) |instruction, i| {
        if (instruction.kind != .label) continue;
        if (labelNameOf(instruction.raw_text)) |name| {
            if (std.mem.eql(u8, name, label)) {
                label_index = i;
                break;
            }
        }
    }
    const head = label_index orelse return false;
    for (body, 0..) |instruction, i| {
        if (i < head) continue;
        var names: [2]?[]const u8 = .{ null, null };
        var name_count: usize = 0;
        switch (instruction.kind) {
            .jmp => {
                if (jumpTarget(instruction.raw_text)) |name| {
                    names[0] = name;
                    name_count = 1;
                }
            },
            .br, .br_null => {
                if (branchTargets(instruction.raw_text, &names)) name_count = 2;
            },
            else => {},
        }
        for (names[0..name_count]) |maybe_name| {
            if (std.mem.eql(u8, maybe_name.?, label)) return true;
        }
    }
    return false;
}

/// Re-verify every callee summary against its body in the stream
/// (contract-reverify-20261217): @requires become entry facts, bound
/// @ensures atoms become discharge obligations, nested summarized
/// calls consult their summaries (already re-verified here, once
/// each; a recursive call consults its own summary as induction).
/// A summary whose function has no body in the stream traps E2103
/// instead of being silently trusted.
fn reverifyCalleeSummaries(
    allocator: std.mem.Allocator,
    options: VerifyOptions,
    instructions: []const inst.Instruction,
) std.mem.Allocator.Error!?trap.TrapReport {
    for (options.contract_callees) |summary| {
        var start: ?usize = null;
        var end: usize = instructions.len;
        for (instructions, 0..) |instruction, i| {
            if (instruction.kind != .func_decl) continue;
            if (start != null) {
                end = i;
                break;
            }
            if (try parseFuncHeader(allocator, instruction.raw_text)) |header| {
                defer allocator.free(header.params);
                if (std.mem.eql(u8, header.name, summary.name)) start = i;
            }
        }
        const body_start = start orelse {
            return contractTrap(error.OutsideSubset, summary.name, "contract callee summary has no body in stream to re-verify");
        };
        var bound_ensures: std.ArrayList(contract_facts.Comparison) = .empty;
        defer bound_ensures.deinit(allocator);
        for (summary.ensures) |ens| {
            if (summaryTermBound(ens.lhs, summary) and summaryTermBound(ens.rhs, summary)) {
                try bound_ensures.append(allocator, ens);
            }
        }
        // User-written invariant atoms (contract-userinv-20261217)
        // must name a parameter or a name the body assigns/mutates:
        // an unbound invariant name traps E2103 loudly instead of
        // being skipped like an unbound ensures atom, and ret
        // inside @invariant traps E2100 as in @requires (the
        // attribute parser already rejects it; this covers
        // programmatic summaries). Per-loop invariant atoms
        // (contract-perloop-20261217) get the same checks, and
        // their label must name a loop head in this body: an
        // unknown label or a label no back edge targets traps
        // E2103, never silently applied to another loop.
        for (summary.invariant) |inv| {
            if (invariantBoundTrap(summary, instructions[body_start..end], inv)) |report| return report;
        }
        for (summary.loop_invariants) |loop_inv| {
            if (!isLoopHeadLabel(instructions[body_start..end], loop_inv.label)) {
                return contractTrap(error.OutsideSubset, summary.name, "contract @invariant loop label is not a loop head in callee body");
            }
            for (loop_inv.atoms) |inv| {
                if (invariantBoundTrap(summary, instructions[body_start..end], inv)) |report| return report;
            }
        }
        var body_options = options;
        body_options.contract_facts = summary.requires;
        body_options.contract_requires = bound_ensures.items;
        body_options.contract_callees = options.contract_callees;
        body_options.contract_invariant = summary.invariant;
        body_options.contract_loop_invariants = summary.loop_invariants;
        if (try checkContract(allocator, body_options, instructions[body_start..end], instructions[body_start].raw_text, .body)) |report| {
            return report;
        }
    }
    return null;
}

fn checkContractOnce(
    allocator: std.mem.Allocator,
    options: VerifyOptions,
    instructions: []const inst.Instruction,
    raw_text: []const u8,
    bind_ret: ?contract_facts.Term,
    mode: ContractMode,
    path_scan: bool,
) std.mem.Allocator.Error!?trap.TrapReport {
    var registry = contract_facts.Registry.init(allocator, options.contract_width);
    defer registry.deinit();
    const stamp = contract_facts.checkerStamp();
    for (options.contract_facts) |fact| {
        _ = registry.issue(stamp, fact, "contract") catch |err| {
            return contractTrap(err, raw_text, "contract fact rejected at issuance");
        };
    }
    if (registry.isContradictory()) {
        return contractTrap(error.PreconditionUnproven, raw_text, "contract facts are contradictory");
    }
    var aliases: std.ArrayList(AliasBind) = .empty;
    defer aliases.deinit(allocator);
    // Body re-verification state: ensures subjects tainted by a
    // mutation that does not re-establish them, and whether the body
    // is straight-line (no branch/jump/early-return/try, at most one
    // return) so a re-establishing write is on every path the linear
    // scan cannot distinguish. Unused in main mode.
    var tainted: std.ArrayList([]const u8) = .empty;
    defer tainted.deinit(allocator);
    // Local constants bound in this scan (contract-constcredit-
    // 20261217), forgotten on mutation or call-argument use.
    var local_consts: std.ArrayList(LocalConst) = .empty;
    defer local_consts.deinit(allocator);
    // Pointee constants proven in this scan (contract-memcpy-
    // 20261217): a direct write-through establishment at offset +0
    // records the destination name's pointee value until the name
    // is mutated, rebound, consumed or handed to a call, so a
    // later memcpy/memmove from that name establishes the same
    // value. Per scan like local_consts; credit issuance stays
    // gated on a straight-line (or single-path) scan.
    var pointee_consts: std.ArrayList(LocalConst) = .empty;
    defer pointee_consts.deinit(allocator);
    // A single CFG path is a straight-line sequence by construction
    // (contract-cfgbody-20261217); only the linear fallback needs
    // the control-flow detection below. Main mode needs it too for
    // ret-via-local-constant issuance.
    var straight_line = true;
    var return_count: usize = 0;
    if (!path_scan) {
        for (instructions) |instruction| {
            switch (instruction.kind) {
                .br, .br_null, .jmp, .early_return, .try_ => straight_line = false,
                .return_ => return_count += 1,
                else => {},
            }
        }
        if (return_count > 1) straight_line = false;
    }
    for (instructions) |instruction| {
        const mutated = mutatedSubjectName(instruction);
        if (mutated) |raw_name| {
            const name = if (isWriteThroughKind(instruction.kind))
                resolveAliasRoot(aliases.items, raw_name)
            else
                raw_name;
            // A disjoint offset store touches neither the
            // subject value nor the destination binding
            // (contract-constcredit-20261217).
            const disjoint = disjointOffsetStore(instruction, options.contract_width);
            if (!disjoint) {
                forgetLocalConst(&local_consts, raw_name);
                forgetLocalConst(&local_consts, name);
            }
            // Pointee-constant bookkeeping (contract-memcpy-
            // 20261217): the establishment value is read from the
            // tables before the destination's own pointee entry is
            // forgotten, so a self memcpy keeps its proven value;
            // local-constant operands keep their post-forget
            // semantics. A direct write (raw name is its own alias
            // root) records the pointee value; a write through a
            // borrow alias sets the aliased slot, not the pointee,
            // so it only forgets. Any other mutation, rebinding
            // or consumption forgets the entry.
            const write_through = isWriteThroughKind(instruction.kind) and instruction.kind != .transfer;
            const establish: ?i128 = if (!disjoint and write_through)
                constWriteValue(instruction, local_consts.items, pointee_consts.items, aliases.items, options.contract_width)
            else
                null;
            if (!disjoint) {
                forgetLocalConst(&pointee_consts, raw_name);
                forgetLocalConst(&pointee_consts, name);
                if (establish) |value| {
                    if (std.mem.eql(u8, raw_name, name)) {
                        try setLocalConst(allocator, &pointee_consts, name, value);
                    }
                }
            }
            const consumption = instruction.kind == .move_ or instruction.kind == .release;
            if (!disjoint and !(mode == .body and consumption) and isContractSubject(options, name, mode)) {
                registry.invalidateSubject(stamp, name, instruction.raw_text) catch |err| {
                    return contractTrap(err, raw_text, "contract subject invalidation failed");
                };
                if (mode == .body and !std.mem.eql(u8, name, "ret") and isEnsuresSubject(options, name)) {
                    const credit: ?i128 = if (straight_line and (path_scan or !isTainted(tainted.items, name)))
                        if (write_through)
                            establish
                        else
                            constWriteValue(instruction, local_consts.items, pointee_consts.items, aliases.items, options.contract_width)
                    else
                        null;
                    if (credit) |value| {
                        _ = registry.issue(stamp, .{ .lhs = .{ .var_name = name }, .op = .eq, .rhs = .{ .const_value = value } }, "contract-reverify") catch |err| {
                            return contractTrap(err, instruction.raw_text, "contract callee body constant write rejected at issuance");
                        };
                        if (constFalsifiesEnsures(options, name, value)) {
                            try taintSubject(allocator, &tainted, name);
                        } else if (path_scan) {
                            untaintSubject(&tainted, name);
                        }
                    } else {
                        try taintSubject(allocator, &tainted, name);
                    }
                }
            }
        }
        if (instruction.kind == .call or instruction.kind == .call_indirect) {
            const summary: ?ContractCalleeSummary = if (instruction.kind == .call)
                if (callTargetName(instruction.raw_text)) |target|
                    findCalleeSummary(options, target)
                else
                    null
            else
                null;
            var arg_roots: std.ArrayList(?[]const u8) = .empty;
            defer arg_roots.deinit(allocator);
            if (summary != null) {
                if (CallSegIter.init(instruction.raw_text)) |seg0| {
                    var segs = seg0;
                    while (segs.next()) |seg| {
                        const root: ?[]const u8 = if (primaryArgName(seg)) |arg_name|
                            resolveAliasRoot(aliases.items, arg_name)
                        else
                            null;
                        try arg_roots.append(allocator, root);
                    }
                }
            }
            if (summary) |sum| {
                const result_name = assignedSubjectName(instruction.raw_text);
                for (sum.requires) |req| {
                    const substituted = substituteSummaryCmp(req, sum, arg_roots.items, result_name) orelse {
                        return contractTrap(error.OutsideSubset, instruction.raw_text, "contract callee requires mentions unbound name");
                    };
                    registry.require(substituted) catch |err| {
                        const mapped = if (err == error.PostconditionUnproven)
                            error.PreconditionUnproven
                        else
                            err;
                        return contractTrap(mapped, instruction.raw_text, "contract callee requires not discharged");
                    };
                }
            }
            if (CallArgIter.init(instruction.raw_text)) |iter0| {
                var iter = iter0;
                while (iter.next()) |arg_name| {
                    const name = resolveAliasRoot(aliases.items, arg_name);
                    // A name handed to a call is no longer a proven
                    // local constant (contract-constcredit-20261217)
                    // nor a proven pointee constant (contract-
                    // memcpy-20261217): the callee may write
                    // through it.
                    forgetLocalConst(&local_consts, arg_name);
                    forgetLocalConst(&local_consts, name);
                    forgetLocalConst(&pointee_consts, arg_name);
                    forgetLocalConst(&pointee_consts, name);
                    if (isContractSubject(options, name, mode)) {
                        registry.invalidateSubject(stamp, name, instruction.raw_text) catch |err| {
                            return contractTrap(err, raw_text, "contract subject invalidation failed");
                        };
                        if (mode == .body and !std.mem.eql(u8, name, "ret") and isEnsuresSubject(options, name)) {
                            // A summarized nested call whose ensures
                            // mention the subject re-establishes it in
                            // a straight-line body; anything else
                            // taints it (contract-reverify).
                            var reestablishes = false;
                            if (straight_line and (path_scan or !isTainted(tainted.items, name))) {
                                if (summary) |sum| {
                                    const result_name = assignedSubjectName(instruction.raw_text);
                                    for (sum.ensures) |ens| {
                                        if (substituteSummaryCmp(ens, sum, arg_roots.items, result_name)) |substituted| {
                                            if (comparisonMentionsName(substituted, name)) reestablishes = true;
                                        }
                                    }
                                }
                            }
                            if (!reestablishes) {
                                try taintSubject(allocator, &tainted, name);
                            } else if (path_scan) {
                                untaintSubject(&tainted, name);
                            }
                        }
                    }
                }
            }
            if (summary) |sum| {
                const result_name = assignedSubjectName(instruction.raw_text);
                for (sum.ensures) |ens| {
                    const substituted = substituteSummaryCmp(ens, sum, arg_roots.items, result_name) orelse continue;
                    if (mode == .body and !path_scan) {
                        // No ensures credit in a control-flow body,
                        // and none for a tainted subject: the linear
                        // scan cannot tell which arm re-established
                        // it (contract-reverify). A CFG path scan
                        // knows the arm, so it issues (cfgbody).
                        if (!straight_line) continue;
                        var mentions_tainted = false;
                        if (substituted.lhs.var_name) |n| if (isTainted(tainted.items, n)) {
                            mentions_tainted = true;
                        };
                        if (substituted.rhs.var_name) |n| if (isTainted(tainted.items, n)) {
                            mentions_tainted = true;
                        };
                        if (mentions_tainted) continue;
                    }
                    _ = registry.issue(stamp, substituted, "contract-callee") catch |err| {
                        return contractTrap(err, instruction.raw_text, "contract callee ensures rejected at issuance");
                    };
                }
                if (registry.isContradictory()) {
                    return contractTrap(error.PreconditionUnproven, instruction.raw_text, "contract callee ensures contradict contract facts");
                }
            }
        }
        if (borrowAliasBind(instruction)) |bind| {
            var replaced = false;
            for (aliases.items) |*entry| {
                if (std.mem.eql(u8, entry.name, bind.name)) {
                    entry.target = bind.target;
                    replaced = true;
                }
            }
            if (!replaced) try aliases.append(allocator, bind);
        }
        // Record a plain constant assignment as a local constant for
        // later writes and the return binding in this scan
        // (contract-constcredit-20261217). Recorded after mutation
        // handling, so a self-referential right-hand side never
        // resolves through the name being bound.
        if (assignedSubjectName(instruction.raw_text)) |assigned| {
            if (assignedConstValue(instruction, local_consts.items, options.contract_width)) |value| {
                try setLocalConst(allocator, &local_consts, assigned, value);
            }
        }
    }
    if (bind_ret) |term| {
        // Ret via a local constant (contract-constcredit-20261217):
        // returning a name bound to a proven constant in a
        // straight-line (or single-path) scan issues name == const
        // alongside the ret binding, so ensures over ret discharge
        // against the actual value. A control-flow linear scan
        // issues nothing: the assignment may be on another arm.
        if (straight_line) {
            if (term.var_name) |returned| {
                if (lookupLocalConst(local_consts.items, returned)) |value| {
                    _ = registry.issue(stamp, .{ .lhs = .{ .var_name = returned }, .op = .eq, .rhs = .{ .const_value = value } }, "contract-constcredit") catch |err| {
                        return contractTrap(err, raw_text, "contract ret local constant rejected at issuance");
                    };
                }
            }
        }
        _ = registry.issue(stamp, .{ .lhs = .{ .var_name = "ret" }, .op = .eq, .rhs = term }, "contract-ret") catch |err| {
            return contractTrap(err, raw_text, "contract ret binding rejected at issuance");
        };
        if (registry.isContradictory()) {
            return contractTrap(error.PreconditionUnproven, raw_text, "contract ret binding contradicts contract facts");
        }
    }
    for (options.contract_requires) |req| {
        registry.require(req) catch |err| {
            return contractTrap(err, raw_text, "contract requires not discharged");
        };
    }
    return null;
}

fn contractTrap(err: contract_facts.Error, raw_text: []const u8, message: []const u8) trap.TrapReport {
    var report = trapReportFromText(.contract_unproven, 1, 1, raw_text, message, "provisional PSA-E21xx; see contract_facts.zig");
    report.trap_code = switch (err) {
        error.PostconditionUnproven => 2101,
        error.PreconditionUnproven => 2100,
        error.WidthMismatch => 2102,
        error.FactInvalidated => 2108,
        error.ConstantBound => 2111,
        error.OutsideSubset => 2103,
        else => 2101,
    };
    return report;
}

/// Contract attribute surface (contract-attr-20261217, CB135 1.1):
/// source lines `@requires(P)` / `@ensures(Q)` before a function are
/// parsed into the existing registry/checker: requires atoms become
/// entry facts, ensures atoms become discharge obligations, merged
/// with any programmatic VerifyOptions contract entries. P/Q are
/// conjunctions (`&&`) of atomic difference comparisons over subject
/// names / integer constants (strict subset unchanged). Disjunction,
/// single `&`/`|`, `ne`, malformed atoms and trailing junk trap
/// loudly as OutsideSubset (E2103), never silently ignored; `ret`
/// inside @requires is PreconditionUnproven (E2100, CB135 SB-04).
/// Attribute lines are removed from the instruction stream before
/// body verification. No attributes = zero behavior change.
const AttrParse = struct {
    kind: enum { requires, ensures, invariant },
    comparisons: []contract_facts.Comparison,
    // Per-loop distinct invariant binding (contract-perloop-20261217):
    // @invariant(LABEL, P) binds P to the loop headed LABEL; null
    // for plain @invariant(P) and the other attribute kinds.
    loop_label: ?[]const u8 = null,
};

fn isAttrLine(raw_text: []const u8) bool {
    const t = std.mem.trim(u8, raw_text, " \t\r");
    return std.mem.startsWith(u8, t, "@requires") or std.mem.startsWith(u8, t, "@ensures") or std.mem.startsWith(u8, t, "@invariant");
}

fn parseAttrTerm(text: []const u8) contract_facts.Error!contract_facts.Term {
    const t = std.mem.trim(u8, text, " \t");
    if (t.len == 0) return error.OutsideSubset;
    const c0 = t[0];
    if ((c0 >= 'a' and c0 <= 'z') or (c0 >= 'A' and c0 <= 'Z') or c0 == '_') {
        for (t) |c| {
            if (!((c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_'))
                return error.OutsideSubset;
        }
        return .{ .var_name = t };
    }
    const value = std.fmt.parseInt(i128, t, 10) catch return error.OutsideSubset;
    return .{ .const_value = value };
}

fn parseAttrAtom(
    allocator: std.mem.Allocator,
    list: *std.ArrayList(contract_facts.Comparison),
    text: []const u8,
    is_ensures: bool,
) !void {
    const ops = [_]struct { []const u8, contract_facts.Op }{
        .{ "<=", .le }, .{ ">=", .ge }, .{ "==", .eq },
        .{ "!=", .ne }, .{ "<", .lt },  .{ ">", .gt },
    };
    for (ops) |entry| {
        if (std.mem.indexOf(u8, text, entry[0])) |idx| {
            const lhs = try parseAttrTerm(text[0..idx]);
            const rhs = try parseAttrTerm(text[idx + entry[0].len ..]);
            if (!is_ensures) {
                if (lhs.var_name) |n| if (std.mem.eql(u8, n, "ret")) return error.PreconditionUnproven;
                if (rhs.var_name) |n| if (std.mem.eql(u8, n, "ret")) return error.PreconditionUnproven;
            }
            try list.append(allocator, .{ .lhs = lhs, .op = entry[1], .rhs = rhs });
            return;
        }
    }
    return error.OutsideSubset;
}

fn parseAttrLine(
    allocator: std.mem.Allocator,
    raw_text: []const u8,
) !AttrParse {
    const t = std.mem.trim(u8, raw_text, " \t\r");
    const is_ensures = std.mem.startsWith(u8, t, "@ensures");
    const is_invariant = std.mem.startsWith(u8, t, "@invariant");
    const prefix: []const u8 = if (is_ensures) "@ensures" else if (is_invariant) "@invariant" else "@requires";
    var rest = std.mem.trim(u8, t[prefix.len..], " \t");
    if (rest.len < 2 or rest[0] != '(' or rest[rest.len - 1] != ')')
        return error.OutsideSubset;
    rest = rest[1 .. rest.len - 1];
    // Per-loop binding form @invariant(LABEL, P)
    // (contract-perloop-20261217): comparisons never contain a
    // comma, so an identifier followed by a comma inside the
    // parentheses is unambiguously the loop head label. The form
    // is registered for muse ruling alongside the approved
    // @invariant spelling.
    var loop_label: ?[]const u8 = null;
    if (is_invariant) {
        if (identAt(rest, 0)) |ident| {
            const after = std.mem.trim(u8, rest[std.mem.indexOf(u8, rest, ident).? + ident.len ..], " \t");
            if (after.len != 0 and after[0] == ',') {
                loop_label = ident;
                rest = after[1..];
            }
        }
    }
    if (std.mem.indexOf(u8, rest, "||") != null) return error.OutsideSubset;
    var list: std.ArrayList(contract_facts.Comparison) = .empty;
    errdefer list.deinit(allocator);
    var it = std.mem.splitSequence(u8, rest, "&&");
    while (it.next()) |atom| {
        if (std.mem.indexOfAny(u8, atom, "&|") != null) return error.OutsideSubset;
        try parseAttrAtom(allocator, &list, atom, is_ensures);
    }
    if (list.items.len == 0) return error.OutsideSubset;
    return .{ .kind = if (is_ensures) .ensures else if (is_invariant) .invariant else .requires, .comparisons = try list.toOwnedSlice(allocator), .loop_label = loop_label };
}

pub fn verifyWithOptions(
    allocator: std.mem.Allocator,
    instructions: []const inst.Instruction,
    const_decls: []const const_decl.ConstDecl,
    options: VerifyOptions,
) !VerifyResult {
    // Contract attribute surface: extract @requires/@ensures lines,
    // merge into contract options, verify the filtered stream.
    {
        var has_attr = false;
        for (instructions) |instruction| {
            if (isAttrLine(instruction.raw_text)) has_attr = true;
        }
        if (has_attr) {
            var facts: std.ArrayList(contract_facts.Comparison) = .empty;
            defer facts.deinit(allocator);
            var reqs: std.ArrayList(contract_facts.Comparison) = .empty;
            defer reqs.deinit(allocator);
            var filtered: std.ArrayList(inst.Instruction) = .empty;
            defer filtered.deinit(allocator);
            try facts.appendSlice(allocator, options.contract_facts);
            try reqs.appendSlice(allocator, options.contract_requires);
            // Callee summaries (contract-callee-20261217): attribute
            // lines pending before a function header bind to that
            // function when it is called somewhere in the stream;
            // otherwise they keep the entry-contract global merge.
            var called: std.ArrayList([]const u8) = .empty;
            defer called.deinit(allocator);
            for (instructions) |instruction| {
                if (instruction.kind != .call) continue;
                if (callTargetName(instruction.raw_text)) |target| {
                    var seen = false;
                    for (called.items) |name| {
                        if (std.mem.eql(u8, name, target)) seen = true;
                    }
                    if (!seen) try called.append(allocator, target);
                }
            }
            var summaries: std.ArrayList(ContractCalleeSummary) = .empty;
            defer {
                for (summaries.items) |summary| {
                    allocator.free(summary.params);
                    allocator.free(summary.requires);
                    allocator.free(summary.ensures);
                    allocator.free(summary.invariant);
                    for (summary.loop_invariants) |loop_inv| allocator.free(loop_inv.atoms);
                    allocator.free(summary.loop_invariants);
                }
                summaries.deinit(allocator);
            }
            var pending_requires: std.ArrayList(contract_facts.Comparison) = .empty;
            defer pending_requires.deinit(allocator);
            var pending_ensures: std.ArrayList(contract_facts.Comparison) = .empty;
            defer pending_ensures.deinit(allocator);
            var pending_invariant: std.ArrayList(contract_facts.Comparison) = .empty;
            defer pending_invariant.deinit(allocator);
            var pending_loop_invariants: std.ArrayList(ContractLoopInvariant) = .empty;
            defer {
                for (pending_loop_invariants.items) |loop_inv| allocator.free(loop_inv.atoms);
                pending_loop_invariants.deinit(allocator);
            }
            for (instructions) |instruction| {
                if (isAttrLine(instruction.raw_text)) {
                    const parsed = parseAttrLine(allocator, instruction.raw_text) catch |err| {
                        return .{ .trap = contractTrap(err, instruction.raw_text, "contract attribute rejected") };
                    };
                    defer allocator.free(parsed.comparisons);
                    switch (parsed.kind) {
                        .ensures => try pending_ensures.appendSlice(allocator, parsed.comparisons),
                        .requires => try pending_requires.appendSlice(allocator, parsed.comparisons),
                        .invariant => if (parsed.loop_label) |label| {
                            try pending_loop_invariants.append(allocator, .{
                                .label = label,
                                .atoms = try allocator.dupe(contract_facts.Comparison, parsed.comparisons),
                            });
                        } else try pending_invariant.appendSlice(allocator, parsed.comparisons),
                    }
                    continue;
                }
                if (pending_requires.items.len != 0 or pending_ensures.items.len != 0 or pending_invariant.items.len != 0 or pending_loop_invariants.items.len != 0) {
                    var bound = false;
                    if (instruction.kind == .func_decl) {
                        if (try parseFuncHeader(allocator, instruction.raw_text)) |header| {
                            var is_called = false;
                            for (called.items) |name| {
                                if (std.mem.eql(u8, name, header.name)) is_called = true;
                            }
                            if (is_called) {
                                try summaries.append(allocator, .{
                                    .name = header.name,
                                    .params = header.params,
                                    .requires = try pending_requires.toOwnedSlice(allocator),
                                    .ensures = try pending_ensures.toOwnedSlice(allocator),
                                    .invariant = try pending_invariant.toOwnedSlice(allocator),
                                    .loop_invariants = try pending_loop_invariants.toOwnedSlice(allocator),
                                });
                                bound = true;
                            } else {
                                allocator.free(header.params);
                            }
                        }
                    }
                    if (!bound) {
                        // @invariant before a function that is never
                        // called traps E2103 loudly: the surface is
                        // callee body re-verification only, never an
                        // entry assumption merged into main facts
                        // (contract-userinv-20261217).
                        if (pending_invariant.items.len != 0 or pending_loop_invariants.items.len != 0) {
                            return .{ .trap = contractTrap(error.OutsideSubset, instruction.raw_text, "contract @invariant before uncalled function") };
                        }
                        try facts.appendSlice(allocator, pending_requires.items);
                        try reqs.appendSlice(allocator, pending_ensures.items);
                        pending_requires.clearRetainingCapacity();
                        pending_ensures.clearRetainingCapacity();
                    }
                }
                try filtered.append(allocator, instruction);
            }
            if (pending_invariant.items.len != 0 or pending_loop_invariants.items.len != 0) {
                return .{ .trap = contractTrap(error.OutsideSubset, "@invariant", "contract @invariant with no following function") };
            }
            try facts.appendSlice(allocator, pending_requires.items);
            try reqs.appendSlice(allocator, pending_ensures.items);
            var callees: std.ArrayList(ContractCalleeSummary) = .empty;
            defer callees.deinit(allocator);
            try callees.appendSlice(allocator, options.contract_callees);
            try callees.appendSlice(allocator, summaries.items);
            var merged = options;
            merged.contract_facts = facts.items;
            merged.contract_requires = reqs.items;
            merged.contract_callees = callees.items;
            return verifyWithOptions(allocator, filtered.items, const_decls, merged);
        }
    }
    if (options.stage_reporter) |reporter| reporter.report("start", 0, instructions.len);

    if (instructions.len == 0) {
        if (try checkContract(allocator, options, &.{}, "", .main)) |report| {
            return .{ .trap = report };
        }
        const symbols = symbol.SymbolTable.init(allocator);
        if (options.stage_reporter) |reporter| reporter.report("empty", 0, 0);
        return .{ .ok = .{
            .annotated = &.{},
            .function_sigs = &.{},
            .symbols = symbols,
            .const_decls = const_decls,
            .gas = .{
                .max_alloc_bytes = 0,
                .max_instruction_steps = .{ .bounded = 0 },
                .call_depth = 0,
                .has_unbounded_loop = false,
            },
        } };
    }

    const classified_lines = try classifyInstructions(allocator, instructions, options.predecoded_symbol_names);
    defer allocator.free(classified_lines);
    if (options.stage_reporter) |reporter| reporter.report("after_classify", classified_lines.len, instructions.len);

    const has_predecoded_metadata = options.predecoded_symbol_names.len != 0 or options.predecoded_function_sigs.len != 0;
    var metadata = (if (has_predecoded_metadata)
        collectPredecodedMetadata(allocator, options.predecoded_symbol_names, options.predecoded_function_sigs, const_decls)
    else
        collectMetadata(allocator, instructions, classified_lines, const_decls)) catch |err| {
        return .{ .trap = trapReportFromText(
            metadataTrapKind(err),
            1,
            1,
            instructions[0].raw_text,
            metadataTrapMessage(err),
            metadataTrapHint(err),
        ) };
    };
    defer freeSigs(allocator, &metadata.sigs);
    defer metadata.sig_index_by_name.deinit();
    defer freeConstVtables(allocator, &metadata.const_vtables);
    defer freeFunctionStarts(&metadata.function_starts);
    var symbols_moved = false;
    defer if (!symbols_moved) metadata.symbols.deinit();
    defer metadata.const_ids.deinit();
    if (options.stage_reporter) |reporter| reporter.report("after_metadata", metadata.sigs.items.len, instructions.len);

    if (try checkGpuSubset(allocator, instructions, &metadata)) |report| {
        return .{ .trap = report };
    }

    const chunks = try buildVerifyChunks(allocator, instructions);
    defer allocator.free(chunks);
    if (options.stage_reporter) |reporter| reporter.report("after_chunks", chunks.len, instructions.len);
    const worker_count = chooseVerifyWorkerCount(options.jobs, chunks.len, instructions.len);

    const body_result = if (worker_count > 1 and chunks.len > 0) blk: {
        const parallel = try verifyParallel(allocator, instructions, classified_lines, const_decls, &metadata, options.package_grants, options.sax_context, chunks, options.jobs, options.check_exit_leaks, options.stage_reporter, options.default_immutable);
        break :blk parallel;
    } else blk: {
        const serial = try verifyBody(allocator, instructions, classified_lines, const_decls, &metadata, 0, options.check_exit_leaks, options.package_grants, options.sax_context, options.default_immutable);
        if (options.stage_reporter) |reporter| reporter.report("after_body", instructions.len, instructions.len);
        break :blk serial;
    };

    switch (body_result) {
        .trap => |report| return .{ .trap = report },
        .ok => |body| {
            if (try checkContract(allocator, options, instructions, instructions[0].raw_text, .main)) |report| {
                freeAnnotatedSlice(allocator, body.annotated);
                return .{ .trap = report };
            }
            const owned_body = body;
            var finalized = false;
            defer if (!finalized) freeAnnotatedSlice(allocator, owned_body.annotated);
            const sigs_slice = try metadata.sigs.toOwnedSlice();
            errdefer {
                for (sigs_slice) |*item| item.deinit(allocator);
                allocator.free(sigs_slice);
            }

            symbols_moved = true;
            finalized = true;
            if (options.stage_reporter) |reporter| reporter.report("after_finalize", owned_body.annotated.len, instructions.len);
            return .{ .ok = .{
                .annotated = owned_body.annotated,
                .function_sigs = sigs_slice,
                .symbols = metadata.symbols,
                .const_decls = const_decls,
                .gas = body.gas,
            } };
        },
    }
}

pub fn verify(
    allocator: std.mem.Allocator,
    instructions: []const inst.Instruction,
    const_decls: []const const_decl.ConstDecl,
) !VerifyResult {
    return verifyWithOptions(allocator, instructions, const_decls, .{});
}
