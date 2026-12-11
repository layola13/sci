// Pass this file as root and src/emit_x86/indexed_word_loads.zig as the named
// Zig module "pilot". It emits fixture assembly to the test log only.
const std = @import("std");
const pilot = @import("pilot");
const part = ":\n    pushq %rbp\n    movq %rsp, %rbp\n    subq $32, %rsp\n    movq %rdx, -8(%rbp)\n    movq %rsi, -16(%rbp)\n" ++
    "    movq -8(%rbp), %rax\n    shlq $3, %rax\n    movq %rax, %r11\n    movq -16(%rbp), %rax\n" ++
    "    movq %r11, %rcx\n    addq %rcx, %rax\n    movq %rax, %r11\n    movq (%r11), %rax\n";
const observe = "    pushfq\n    popq %r10\n    movq %rcx, 0(%rdi)\n    movq %r11, 8(%rdi)\n    movq %r10, 16(%rdi)\n    movq %rax, 24(%rdi)\n    leave\n    ret\n";
const killed = "    movq %rax, %r11\n    movq %rdx, %rcx\n    cmpq $0, %rax\n";
test "emit two independently checked normal array fixtures as actual assembly" {
    const a = std.testing.allocator;
    for ([_][]const u8{ "live", "dead" }) |mode| {
        const tail = if (std.mem.eql(u8, mode, "live")) observe else killed ++ observe;
        const offname = try std.mem.concat(a, u8, &.{ "off_", mode });
        defer a.free(offname);
        const onname = try std.mem.concat(a, u8, &.{ "on_", mode });
        defer a.free(onname);
        const old = try std.mem.concat(a, u8, &.{ offname, part, tail });
        defer a.free(old);
        const input = try std.mem.concat(a, u8, &.{ onname, part, tail });
        defer a.free(input);
        var out: std.Io.Writer.Allocating = .init(a);
        defer out.deinit();
        try pilot.emit(a, &out.writer, input);
        try std.testing.expect(!std.mem.eql(u8, input, out.written()));
        try std.testing.expect((std.mem.indexOf(u8, out.written(), "(%rax,%rcx,8)") != null) == std.mem.eql(u8, mode, "dead"));
        std.debug.print("\nBEGIN_OWNED_ASM\n.text\n.globl {s}\n{s}.globl {s}\n{s}END_OWNED_ASM\n", .{ offname, old, onname, out.written() });
    }
}
