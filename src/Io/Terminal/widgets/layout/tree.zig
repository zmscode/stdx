//! The guides of a tree: the lines before each name that show the nesting.

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

// docs:context const draw = stdx.Io.Terminal.draw;
// docs:context var tree: draw.Tree = undefined;
// docs:context var node: struct { depth: u16, is_last: bool } = undefined;

/// The guides of a tree, one node at a time. Walk your own data in the order that
/// it shows, and write each name after its guide. It keeps only which levels
/// continue, so it needs no memory.
///
/// ```zig
/// var tree: draw.Tree = .{};
/// try tree.guide(terminal, 0, true);
/// try terminal.writer.writeAll("batch\n");
/// try tree.guide(terminal, 1, true);
/// try terminal.writer.writeAll("sort\n"); // └─ sort
/// ```
pub const Tree = struct {
    /// The characters.
    guides: Guides = .light,
    /// How the guides look.
    style: Style = .{},
    /// One bit for each level that has a node to come.
    open: u64 = 0,

    /// The deepest level with guides of its own. A deeper node shows `…`.
    pub const depth_max = 64;

    /// The characters of the guides. Each one takes three cells.
    ///
    /// ```zig
    /// var tree: draw.Tree = .{ .guides = .ascii };
    /// ```
    pub const Guides = struct {
        /// Before a node with nodes after it.
        branch: []const u8,
        /// Before the last node of a level.
        last: []const u8,
        /// Below a level that continues.
        vertical: []const u8,
        /// Below a level that ended.
        blank: []const u8 = "   ",
        /// After the deepest level, for a deeper node.
        more: []const u8 = "…",

        /// Thin lines: `├─ └─ │`.
        pub const light: Guides = .{ .branch = "├─ ", .last = "└─ ", .vertical = "│  " };

        /// Thin lines with a round end.
        pub const rounded: Guides = .{ .branch = "├─ ", .last = "╰─ ", .vertical = "│  " };

        /// ASCII only.
        pub const ascii: Guides = .{ .branch = "|- ", .last = "`- ", .vertical = "|  ", .more = ".." };
    };

    /// Writes the guide of the next node. A node of depth 0 has none.
    ///
    /// ```zig
    /// try tree.guide(terminal, node.depth, node.is_last);
    /// ```
    ///
    /// Errors: those of `writeStyled`.
    pub fn guide(
        /// The tree.
        tree: *Tree,
        /// A `std.Io.Terminal`, or a `Region` of one line.
        target: anytype,
        /// 0 for a root, and one more for each level below it.
        depth: usize,
        /// `true` when no node of this level follows under the same parent.
        is_last: bool,
    ) Error!void {
        if (depth == 0) {
            tree.open = 0;
            return;
        }
        var canvas: Canvas = .of(target);
        for (1..@min(depth, depth_max)) |level| {
            const continues = tree.open & @as(u64, 1) << @intCast(level) != 0;
            try canvas.text(if (continues) tree.guides.vertical else tree.guides.blank, tree.style);
        }
        try canvas.text(if (is_last) tree.guides.last else tree.guides.branch, tree.style);
        if (depth >= depth_max) {
            try canvas.text(tree.guides.more, tree.style);
            return;
        }
        const bit = @as(u64, 1) << @intCast(depth);
        tree.open = if (is_last) tree.open & ~bit else tree.open | bit;
    }
};
