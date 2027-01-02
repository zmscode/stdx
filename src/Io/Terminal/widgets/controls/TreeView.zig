//! A tree that the user opens and closes. The program owns the nodes, as one flat
//! slice with a depth for each, and one `bool` for each node. The view does not
//! allocate.
//!
//! ```zig
//! const nodes = [_]stdx.Io.Terminal.TreeView.Node{
//!     .{ .name = "src", .depth = 0 },
//!     .{ .name = "main.zig", .depth = 1, .detail = "2 kB" },
//! };
//! var expanded: [nodes.len]bool = @splat(true);
//! var tree: stdx.Io.Terminal.TreeView = .{ .expanded = &expanded };
//! // For each event:
//! switch (tree.handle(event, &nodes)) {
//!     .accepted => |index| try open(nodes[index].name),
//!     .ignored, .used, .toggled => {},
//! }
//! // In each frame:
//! tree.draw(area, &nodes, .{});
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Region = @import("../../screen/Region.zig");
const control = @import("control.zig");
const safe = @import("../text/safe.zig");
const tree_module = @import("../layout/tree.zig");
const scrollbar_module = @import("scrollbar.zig");
const ListState = @import("ListState.zig");

const Style = terminal_module.Style;
const Guides = tree_module.Tree.Guides;

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context const nodes = [_]stdx.Io.Terminal.TreeView.Node{.{ .name = "src", .depth = 0 }};
// docs:context var tree: stdx.Io.Terminal.TreeView = undefined;
// docs:context var open: *const fn ([]const u8) anyerror!void = undefined;
// docs:context var load: *const fn (stdx.Io.Terminal.TreeView.Node) anyerror!void = undefined;

/// The type of this file.
const TreeView = @This();

/// `true` for each open node. It has one element for each node, and the program
/// owns it. A node past its end is closed.
expanded: []bool,
/// The index of the selected node. When its parent is closed, the selection
/// shows on the parent.
selected: usize = 0,
/// The view, over the nodes that show.
list: ListState = .{},
/// Where the last `draw` wrote the rows, in cells of the screen.
place: ?Region.Rect = null,
/// The cells before the guides in the last `draw`.
indent: u16 = 2,

/// One node. The children of a node are the nodes after it with a larger depth.
///
/// ```zig
/// const node: stdx.Io.Terminal.TreeView.Node = .{ .name = "src", .depth = 0, .mark = "M " };
/// ```
pub const Node = struct {
    /// The text of the node.
    name: []const u8,
    /// 0 for a root, and one more for each level below it.
    depth: u16,
    /// Shows at the right of the row, such as a size.
    detail: []const u8 = "",
    /// Shows before the name, such as a state of version control.
    mark: []const u8 = "",
    /// `true` for a node that can open with no children yet. Add them after
    /// `.toggled`.
    is_branch: bool = false,
    /// How the name looks when the node is not selected.
    style: Style = .{},
    /// How the mark looks.
    mark_style: Style = .{ .foreground = .{ .basic = .yellow } },
};

/// What an event did to the tree.
///
/// ```zig
/// if (tree.handle(event, &nodes) == .toggled) try load(nodes[tree.selected]);
/// ```
pub const Result = union(enum) {
    /// The event is not for the tree.
    ignored,
    /// The tree took the event.
    used,
    /// The node with this index opened or closed.
    toggled: usize,
    /// Enter on the node with this index.
    accepted: usize,
};

/// The characters of the tree. Each set shows with no colour.
///
/// ```zig
/// tree.draw(area, &nodes, .{ .marks = .ascii, .guides = .ascii });
/// ```
pub const Marks = struct {
    /// Before the name of an open node.
    open: []const u8 = "▼ ",
    /// Before the name of a closed node.
    closed: []const u8 = "▶ ",
    /// Before the name of a node with no children.
    leaf: []const u8 = "  ",
    /// Before the selected row.
    cursor: []const u8 = "› ",

    /// Thin arrows.
    pub const chevron: Marks = .{ .open = "⌄ ", .closed = "› " };
    /// Boxes with a minus and a plus sign.
    pub const boxed: Marks = .{ .open = "⊟ ", .closed = "⊞ " };
    /// ASCII only.
    pub const ascii: Marks = .{ .open = "- ", .closed = "+ ", .cursor = "> " };
};

/// How `draw` looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.TreeView.Options = .{ .guides = .rounded };
/// ```
pub const Options = struct {
    /// The lines that show the nesting.
    guides: Guides = .light,
    /// The marks.
    marks: Marks = .{},
    /// How the guides look.
    guide_style: Style = .{ .dim = true },
    /// How the selected row looks.
    selected_style: Style = .{ .bold = true, .foreground = .{ .basic = .black }, .background = .{ .basic = .cyan } },
    /// How the mark of a node that can open looks.
    marker_style: Style = .{ .foreground = .{ .basic = .cyan } },
    /// How a detail looks.
    detail_style: Style = .{ .dim = true },
    /// The bar at the right when the rows do not fit, or `null` for none.
    scrollbar: ?scrollbar_module.ScrollbarOptions = .{},
};

/// The nodes that show, one at a time.
const Visible = struct {
    /// The nodes.
    nodes: []const Node,
    /// The open nodes.
    expanded: []const bool,
    /// The next node to look at.
    index: usize = 0,
    /// The depth of the closed node above, or `null`.
    closed_depth: ?u16 = null,

    /// Gives the index of the next node that shows.
    fn next(
        /// The walk.
        visible: *Visible,
    ) ?usize {
        while (visible.index < visible.nodes.len) {
            const index = visible.index;
            visible.index += 1;
            const depth = visible.nodes[index].depth;
            if (visible.closed_depth) |closed| {
                if (depth > closed) continue;
            }
            const is_open = index < visible.expanded.len and visible.expanded[index];
            visible.closed_depth = if (is_open) null else depth;

            return index;
        }

        return null;
    }
};

/// The place of the selection among the nodes that show.
const Where = struct {
    /// The row, from the first node.
    row: usize = 0,
    /// The index of the node at that row.
    node: usize = 0,
    /// The number of nodes that show.
    count: usize = 0,
};

/// Finds the row of the selection: its node, or its closed parent.
fn find(
    /// The tree.
    tree: *const TreeView,
    /// The nodes.
    nodes: []const Node,
) Where {
    var found: Where = .{};
    var visible: Visible = .{ .nodes = nodes, .expanded = tree.expanded };
    for (0..nodes.len) |_| {
        const index = visible.next() orelse break;
        if (index <= tree.selected) {
            found.row = found.count;
            found.node = index;
        }
        found.count += 1;
    }

    return found;
}

/// Gives the node at a row of all nodes that show.
fn nodeAt(
    /// The tree.
    tree: *const TreeView,
    /// The nodes.
    nodes: []const Node,
    /// The row, from the first node.
    row: usize,
) ?usize {
    var visible: Visible = .{ .nodes = nodes, .expanded = tree.expanded };
    for (0..row) |_| _ = visible.next() orelse return null;

    return visible.next();
}

/// Tells if a node can open.
fn isBranch(
    /// The nodes.
    nodes: []const Node,
    /// The node.
    index: usize,
) bool {
    if (nodes[index].is_branch) return true;

    return index + 1 < nodes.len and nodes[index + 1].depth > nodes[index].depth;
}

/// Gives one bit for each level up to that of a node: set when a later node of
/// that level follows under the same parent.
fn continuations(
    /// The nodes.
    nodes: []const Node,
    /// The node.
    index: usize,
) u64 {
    var open: u64 = 0;
    var lowest: usize = @as(usize, nodes[index].depth) + 1;
    for (nodes[index + 1 ..]) |node| {
        if (node.depth >= lowest) continue;
        // A level counts once: later nodes of it are past a smaller level.
        lowest = node.depth;
        if (node.depth < tree_module.Tree.depth_max) open |= @as(u64, 1) << @intCast(node.depth);
        if (node.depth == 0) break;
    }

    return open;
}

/// Opens or closes each node.
///
/// ```zig
/// tree.setAll(false);
/// ```
pub fn setAll(
    /// The tree.
    tree: *TreeView,
    /// `true` to open.
    is_open: bool,
) void {
    @memset(tree.expanded, is_open);
}

/// Writes the rows that fit, and moves the view to the selection.
///
/// ```zig
/// tree.draw(area, &nodes, .{});
/// ```
pub fn draw(
    /// The tree. It keeps the place of the rows for the mouse.
    tree: *TreeView,
    /// Where it goes.
    area: Region,
    /// The nodes.
    nodes: []const Node,
    /// How it looks.
    options: Options,
) void {
    const found = tree.find(nodes);
    tree.list.select(found.row, found.count);
    const range = tree.list.view(found.count, area.rows);
    const needs_bar = options.scrollbar != null and found.count > area.rows and area.columns > 1;
    const rows = area.sub(.{}, .{ .rows = area.rows, .columns = area.columns - @intFromBool(needs_bar) });
    tree.place = rows.rect();
    tree.indent = @intCast(@min(safe.safeWidth(options.marks.cursor), 16));

    var visible: Visible = .{ .nodes = nodes, .expanded = tree.expanded };
    for (0..range.start) |_| _ = visible.next();
    for (range.start..range.end, 0..) |row, at| {
        const index = visible.next() orelse break;
        tree.drawRow(rows.row(@intCast(at)), nodes, index, row == found.row, options);
    }
    if (!needs_bar) return;
    const bar = area.sub(.{ .column = area.columns - 1 }, .{ .rows = area.rows, .columns = 1 });
    scrollbar_module.writeScrollbar(bar, .{
        .offset = range.start,
        .page = area.rows,
        .total = found.count,
    }, options.scrollbar.?);
}

/// Writes one node.
fn drawRow(
    /// The tree.
    tree: *const TreeView,
    /// The row.
    line: Region,
    /// The nodes.
    nodes: []const Node,
    /// Which node.
    index: usize,
    /// `true` for the selected one.
    is_selected: bool,
    /// How it looks.
    options: Options,
) void {
    const node = nodes[index];
    const lit = options.selected_style;
    if (is_selected) {
        line.fill(" ", lit);
        _ = control.put(line, 0, options.marks.cursor, lit);
    }
    var guide: tree_module.Tree = .{
        .guides = options.guides,
        .style = if (is_selected) lit else options.guide_style,
    };
    const open = continuations(nodes, index);
    guide.open = open;
    const level: u6 = @intCast(@min(node.depth, tree_module.Tree.depth_max - 1));
    const is_last = open & @as(u64, 1) << level == 0;
    const after = line.sub(.{ .column = tree.indent }, .{ .rows = 1, .columns = line.columns });
    // A region has no errors.
    guide.guide(after, node.depth, is_last) catch unreachable;

    var column: u16 = tree.indent +| guideWidth(options.guides, node.depth);
    const marks = options.marks;
    const is_open = index < tree.expanded.len and tree.expanded[index];
    const marker = if (!isBranch(nodes, index)) marks.leaf else if (is_open) marks.open else marks.closed;
    column = control.put(line, column, marker, if (is_selected) lit else options.marker_style);
    column = control.put(line, column, node.mark, if (is_selected) lit else node.mark_style);
    column = control.put(line, column, node.name, if (is_selected) lit else node.style);

    const width = safe.safeWidth(node.detail);
    // The detail needs two cells between it and the name.
    if (width == 0 or @as(usize, column) + 2 + width + 1 > line.columns) return;
    const at: u16 = @intCast(line.columns - width - 1);
    _ = control.put(line, at, node.detail, if (is_selected) lit else options.detail_style);
}

/// Gives the cells of the guide of a depth.
fn guideWidth(
    /// The characters.
    guides: Guides,
    /// The depth.
    depth: u16,
) u16 {
    if (depth == 0) return 0;
    const levels: usize = @min(depth, tree_module.Tree.depth_max);
    const more: usize = if (depth >= tree_module.Tree.depth_max) safe.safeWidth(guides.more) else 0;

    return @intCast(levels * 3 + more);
}

/// Moves with the keys of a list. Right opens a node, and then goes to its first
/// child. Left closes a node, and then goes to its parent. Space opens and closes,
/// and Enter accepts. A click selects, and a click on the mark opens and closes.
/// The wheel moves the selection.
///
/// ```zig
/// const result = tree.handle(event, &nodes);
/// ```
///
/// Returns what the event did.
pub fn handle(
    /// The tree.
    tree: *TreeView,
    /// The event.
    event: input_parser.Event,
    /// The nodes.
    nodes: []const Node,
) Result {
    if (nodes.len == 0) return .ignored;
    switch (event) {
        .key => |key| return tree.handleKey(key, nodes),
        .mouse => |mouse| return tree.handleMouse(mouse, nodes),
        .resize, .focus, .colour_scheme, .text, .unknown, .wake => return .ignored,
    }
}

/// Does the part of `handle` for a key. Returns what the key did.
fn handleKey(
    /// The tree.
    tree: *TreeView,
    /// The key.
    key: input_parser.Key,
    /// The nodes, not empty.
    nodes: []const Node,
) Result {
    if (!control.isPlain(key)) return .ignored;
    const found = tree.find(nodes);
    tree.list.select(found.row, found.count);
    if (tree.list.handle(key, found.count)) {
        tree.selected = tree.nodeAt(nodes, tree.list.selected) orelse found.node;

        return .used;
    }
    const index = found.node;
    tree.selected = index;
    if (key.is(.enter)) return .{ .accepted = index };
    const is_open = index < tree.expanded.len and tree.expanded[index];
    if (key.is(.char(' '))) return tree.setOpen(nodes, index, !is_open);
    if (key.is(.right)) {
        if (!is_open) return tree.setOpen(nodes, index, true);
        if (index + 1 < nodes.len and nodes[index + 1].depth > nodes[index].depth) tree.selected = index + 1;

        return .used;
    }
    if (!key.is(.left)) return .ignored;
    if (is_open and isBranch(nodes, index)) return tree.setOpen(nodes, index, false);
    var parent = index;
    while (parent > 0) {
        parent -= 1;
        if (nodes[parent].depth >= nodes[index].depth) continue;
        tree.selected = parent;
        break;
    }

    return .used;
}

/// Opens or closes a node that can. Returns `.toggled` when it did.
fn setOpen(
    /// The tree.
    tree: *TreeView,
    /// The nodes.
    nodes: []const Node,
    /// The node.
    index: usize,
    /// `true` to open.
    is_open: bool,
) Result {
    if (index >= tree.expanded.len or !isBranch(nodes, index)) return .used;
    tree.expanded[index] = is_open;

    return .{ .toggled = index };
}

/// Does the part of `handle` for the mouse. Returns what the event did.
fn handleMouse(
    /// The tree.
    tree: *TreeView,
    /// The event.
    mouse: input_parser.Mouse,
    /// The nodes, not empty.
    nodes: []const Node,
) Result {
    const rect = tree.place orelse return .ignored;
    if (!control.contains(rect, mouse)) return .ignored;
    const found = tree.find(nodes);
    switch (mouse.action) {
        .scroll_up, .scroll_down => {
            const row = if (mouse.action == .scroll_up) found.row -| 1 else @min(found.row + 1, found.count - 1);
            tree.selected = tree.nodeAt(nodes, row) orelse found.node;

            return .used;
        },
        .release, .drag, .move => return .ignored,
        .press => {},
    }
    if (mouse.button != .left) return .ignored;
    const row = tree.list.offset + @as(usize, @intCast(mouse.position.row - rect.origin.y));
    const index = tree.nodeAt(nodes, row) orelse return .used;
    tree.selected = index;
    const column = @as(usize, @intCast(mouse.position.column - rect.origin.x));
    // The guides of the last draw were three cells for each level.
    const marker = @as(usize, tree.indent) + @as(usize, @min(nodes[index].depth, tree_module.Tree.depth_max)) * 3;
    if (column < marker or column >= marker + 2) return .used;
    const is_open = index < tree.expanded.len and tree.expanded[index];

    return tree.setOpen(nodes, index, !is_open);
}
