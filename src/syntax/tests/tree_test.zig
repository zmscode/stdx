//! Tests of `stdx.syntax.Tree`.

const std = @import("std");
const testing = std.testing;
const syntax = @import("../syntax.zig");

const Kind = enum { list, item };
const Tree = syntax.Tree(Kind);

/// Builds the tree of a text such as `[a[b]c]`.
fn build(gpa: std.mem.Allocator, tree: *Tree) Tree.Error!void {
    for (tree.text, 0..) |byte, at| {
        const start: u32 = @intCast(at);
        switch (byte) {
            '[' => _ = try tree.open(gpa, .list, start),
            ']' => tree.close(start + 1),
            else => _ = try tree.add(gpa, .item, start, 1),
        }
    }
}

/// Writes a node and its children back as text.
fn render(tree: *const Tree, index: Tree.Index, out: *std.Io.Writer) !void {
    if (tree.get(index).kind == .item) return out.writeAll(tree.slice(index));
    try out.writeByte('[');
    var children = tree.children(index);
    while (children.next()) |child| {
        try testing.expectEqual(index, tree.get(child).parent);
        try render(tree, child, out);
    }
    try out.writeByte(']');
}

test "Tree keeps nodes in the order of the text" {
    var tree: Tree = .init("[a[bc]d[]]");
    defer tree.deinit(testing.allocator);
    try build(testing.allocator, &tree);

    try testing.expectEqual(null, tree.parent);
    try testing.expectEqual(7, tree.nodes.len);
    try testing.expectEqualSlices(u32, &.{ 0, 1, 2, 3, 4, 6, 7 }, tree.nodes.items(.start));
    try testing.expectEqualStrings("[bc]", tree.slice(@fromBackingInt(2)));
    try testing.expectEqual(Tree.Index.root, tree.get(.root).parent);

    var buffer: [16]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    try render(&tree, .root, &out);
    try testing.expectEqualStrings(tree.text, out.buffered());
}

test "Tree refuses more nodes than its limit" {
    var tree: Tree = .init("[abc]");
    defer tree.deinit(testing.allocator);
    tree.nodes_max = 3;

    try testing.expectError(error.TooManyNodes, build(testing.allocator, &tree));
}

test "Tree frees its memory after each failed allocation" {
    const Run = struct {
        fn run(gpa: std.mem.Allocator) !void {
            var tree: Tree = .init("[" ++ @as([64]u8, @splat('a')) ++ "]");
            defer tree.deinit(gpa);
            try build(gpa, &tree);
        }
    };
    try testing.checkAllAllocationFailures(testing.allocator, Run.run, .{});
}
