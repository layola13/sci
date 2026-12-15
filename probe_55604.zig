// muse 55604 probe: Windows bound-object acquisition.
// Windows runtime cannot execute on this Linux host, so the probe
// exercises the decision logic that is platform-independent:
//   * the lexical fs gate (sa_policy.fsListAllowsFor with Windows
//     semantics) on reparse-escape request shapes -- it allows
//     them, which is the surface this segment closes, and
//   * the final-path component predicate in
//     src/runtime/windows_bound.zig that the Windows acquisition
//     layer applies to GetFinalPathNameByHandleW results, fed
//     with the final paths those requests would resolve to.
// Fail-before (checkpoint form): the desired bound verdicts were
// evaluated against the lexical gate alone and 9/18 failed.
// Pass-after form: same verdicts against the bound predicate.
const std = @import("std");
const sa_policy = @import("src/runtime/sa_policy.zig");
const bound = @import("src/runtime/windows_bound.zig");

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
    // The lexical gate alone allows every escape shape below;
    // that is the demonstrated pre-fix surface, not a pass.
    expect("lexical allows dir link shape", lexical("C:\\data", "C:\\data\\link\\secret.txt"), true);
    expect("lexical allows leaf link shape", lexical("C:\\data", "C:\\data\\leaf.pem"), true);
    expect("lexical allows unc link shape", lexical("\\\\srv\\share\\data", "\\\\srv\\share\\data\\link\\secret.txt"), true);
    expect("lexical denies sibling", lexical("C:\\data", "C:\\data2\\file.txt"), false);
    expect("lexical denies dotdot escape", lexical("C:\\data", "C:\\data\\..\\secret.txt"), false);

    // Bound verdicts on final paths (grant final vs target final
    // after reparse resolution).
    const grant = "\\\\?\\C:\\data";
    expect("grant file", bound.finalWithinGrant(grant, "\\\\?\\C:\\data\\file.txt"), true);
    expect("grant sub file", bound.finalWithinGrant(grant, "C:\\data\\sub\\file.txt"), true);
    expect("grant exact", bound.finalWithinGrant(grant, "C:\\data"), true);
    expect("grant exact trailing sep", bound.finalWithinGrant(grant, "C:\\data\\"), true);
    expect("dir link escape", bound.finalWithinGrant(grant, "C:\\outside\\secret.txt"), false);
    expect("leaf link escape", bound.finalWithinGrant(grant, "C:\\outside\\cert.pem"), false);
    expect("case-fold inside", bound.finalWithinGrant(grant, "c:\\DATA\\File.TXT"), true);
    expect("sibling prefix", bound.finalWithinGrant(grant, "C:\\data2\\file.txt"), false);
    expect("outside", bound.finalWithinGrant(grant, "C:\\secret.txt"), false);
    expect("other drive", bound.finalWithinGrant(grant, "D:\\data\\file.txt"), false);
    expect("root grant", bound.finalWithinGrant("C:\\", "C:\\any\\file.txt"), true);
    expect("root grant other drive", bound.finalWithinGrant("C:\\", "D:\\file.txt"), false);
    expect("unc inside", bound.finalWithinGrant("\\\\?\\UNC\\srv\\share\\data", "\\\\srv\\share\\data\\file.txt"), true);
    expect("unc escape", bound.finalWithinGrant("\\\\srv\\share\\data", "\\\\srv\\share\\outside\\secret.txt"), false);
    expect("unc other share", bound.finalWithinGrant("\\\\srv\\share\\data", "\\\\srv\\other\\data\\file.txt"), false);
    expect("unc vs drive", bound.finalWithinGrant("\\\\srv\\share\\data", "C:\\data\\file.txt"), false);
    expect("device namespace denied", bound.finalWithinGrant(grant, "\\\\.\\C:\\data\\file.txt"), false);
    expect("relative target denied", bound.finalWithinGrant(grant, "data\\file.txt"), false);
    expect("drive-relative denied", bound.finalWithinGrant(grant, "C:data\\file.txt"), false);
    expect("dotdot in final denied", bound.finalWithinGrant(grant, "C:\\data\\..\\secret.txt"), false);
    expect("ads denied", bound.finalWithinGrant(grant, "C:\\data\\file.txt:hidden"), false);
    expect("trailing dot denied", bound.finalWithinGrant(grant, "C:\\data.\\file.txt"), false);
    expect("forward slashes", bound.finalWithinGrant("C:/data", "C:/data/file.txt"), true);

    // Exact-file grant equality (verifyFinal uses finalEquals
    // for non-directory grants).
    expect("exact file equal", bound.finalEquals("C:\\data\\file.txt", "c:\\DATA\\FILE.txt"), true);
    expect("exact file child denied", bound.finalEquals("C:\\data\\file.txt", "C:\\data\\file.txt\\child"), false);
    expect("exact file sibling denied", bound.finalEquals("C:\\data\\file.txt", "C:\\data\\other.txt"), false);

    // Bound runs in allow-list/deny/ask, never allow/audit.
    expect("bound mode allow", bound.needsBound(.allow), false);
    expect("bound mode audit", bound.needsBound(.audit), false);
    expect("bound mode allow_list", bound.needsBound(.allow_list), true);
    expect("bound mode deny", bound.needsBound(.deny), true);
    expect("bound mode ask", bound.needsBound(.ask), true);

    // Parent extraction for leaf operations.
    expect("parent bare", std.mem.eql(u8, bound.parentPath("file.txt"), ""), true);
    expect("parent nested", std.mem.eql(u8, bound.parentPath("C:\\data\\sub\\file.txt"), "C:\\data\\sub"), true);
    expect("parent drive root child", std.mem.eql(u8, bound.parentPath("C:\\file.txt"), "C:\\"), true);
    expect("parent drive root", std.mem.eql(u8, bound.parentPath("C:\\"), "C:\\"), true);
    expect("parent unc", std.mem.eql(u8, bound.parentPath("\\\\srv\\share\\data\\file.txt"), "\\\\srv\\share\\data"), true);
    expect("parent trailing sep", std.mem.eql(u8, bound.parentPath("C:\\data\\sub\\"), "C:\\data"), true);
    expect("parent relative", std.mem.eql(u8, bound.parentPath("data\\file.txt"), "data"), true);

    std.debug.print("probe_55604: {d}/{d} fails={d}\n", .{ total - fails, total, fails });
    if (fails != 0) std.process.exit(1);
    std.debug.print("PROBE PASS {d}/{d}\n", .{ total, total });
}
