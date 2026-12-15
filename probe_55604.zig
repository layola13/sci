// muse 55604 probe: Windows bound-object acquisition.
// Windows runtime cannot execute on this Linux host, so the probe
// exercises the decision logic that is platform-independent:
//   * the current lexical fs gate (sa_policy.fsListAllowsFor with
//     Windows semantics) on reparse-escape request shapes, and
//   * (post-fix) the final-path component predicate in
//     src/runtime/windows_bound.zig that the Windows acquisition
//     layer applies to GetFinalPathNameByHandleW results.
// Fail-before form: desired bound verdicts are evaluated against
// the current lexical gate only; grant-internal link shapes are
// allowed by it, so those cases FAIL, demonstrating the escape
// surface this segment closes. The mode table likewise evaluates
// "a bound check runs" against the current tree (never).
const std = @import("std");
const sa_policy = @import("src/runtime/sa_policy.zig");

var fails: usize = 0;
var total: usize = 0;

fn expect(label: []const u8, got: bool, want: bool) void {
    total += 1;
    if (got != want) {
        fails += 1;
        std.debug.print("FAIL {s} got={} want={}\n", .{ label, got, want });
    } else {
        std.debug.print("ok   {s} ={}\n", .{ label, got });
    }
}

fn lexical(grant: []const u8, path: []const u8) bool {
    return sa_policy.fsListAllowsFor(&.{grant}, path, true);
}

pub fn main() void {
    // Desired bound verdicts, evaluated pre-fix against the lexical
    // gate (the only check Windows entries run today).
    expect("grant file", lexical("C:\\data", "C:\\data\\file.txt"), true);
    expect("grant sub file", lexical("C:\\data", "C:\\data\\sub\\file.txt"), true);
    expect("grant exact", lexical("C:\\data", "C:\\data"), true);
    expect("dir link escape", lexical("C:\\data", "C:\\data\\link\\secret.txt"), false);
    expect("leaf link escape", lexical("C:\\data", "C:\\data\\leaf.pem"), false);
    expect("case-fold link escape", lexical("C:\\data", "c:\\DATA\\LINK\\secret.txt"), false);
    expect("unc link escape", lexical("\\\\srv\\share\\data", "\\\\srv\\share\\data\\link\\secret.txt"), false);
    expect("relative grant link escape", lexical("data", "data\\link\\secret.txt"), false);
    expect("sibling prefix", lexical("C:\\data", "C:\\data2\\file.txt"), false);
    expect("outside", lexical("C:\\data", "C:\\secret.txt"), false);
    expect("dotdot escape", lexical("C:\\data", "C:\\data\\..\\secret.txt"), false);
    expect("exact file grant", lexical("C:\\data\\file.txt", "C:\\data\\file.txt"), true);
    expect("exact file grant child", lexical("C:\\data\\file.txt", "C:\\data\\file.txt\\child"), false);

    // A bound check must run in allow-list/deny/ask and must not
    // run in allow/audit. Pre-fix no bound check exists on Windows.
    const modes = [_]sa_policy.Mode{ .allow, .audit, .allow_list, .deny, .ask };
    const wants = [_]bool{ false, false, true, true, true };
    for (modes, wants) |mode, want| {
        var buf: [64]u8 = undefined;
        const label = std.fmt.bufPrint(&buf, "bound runs mode={s}", .{@tagName(mode)}) catch "mode";
        expect(label, false, want);
    }

    std.debug.print("probe_55604: {d}/{d} fails={d}\n", .{ total - fails, total, fails });
    if (fails != 0) std.process.exit(1);
    std.debug.print("PROBE PASS {d}/{d}\n", .{ total, total });
}
