//! The labels of a graph: their size, and how they go into cells.

const std = @import("std");
const graph_module = @import("graph.zig");
const safe = @import("../text/safe.zig");

/// The size of a label.
///
/// ```zig
/// // A label of two lines.
/// const size: Size = sizeOf("parse\n12 ms");
/// ```
pub const Size = struct {
    /// The cells of the longest line.
    width: u16,
    /// The number of lines, at least 1.
    lines: u16,
};

/// Gives the size of a label as it shows, within the limits of the graph.
///
/// ```zig
/// // The box of a node needs 5 cells and 2 lines inside its outline.
/// const size = sizeOf("parse\n12 ms");
/// ```
pub fn sizeOf(
    /// Any bytes. A new line starts a new line.
    label: []const u8,
) Size {
    var lines = std.mem.splitScalar(u8, label, '\n');
    var size: Size = .{ .width = 0, .lines = 0 };
    while (size.lines < graph_module.label_lines_max) {
        const line = lines.next() orelse break;
        var buffer: [safe.line_len_max]u8 = undefined;
        const short = safe.truncate(&buffer, line, graph_module.label_width_max, .{});
        size.width = @max(size.width, @as(u16, @intCast(safe.safeWidth(short))));
        size.lines += 1;
    }

    return size;
}
