//! A tree of jobs with their progress, which any thread can change. The program
//! draws it into a region, or into the screen of an `InlineView`.
//!
//! ```zig
//! var nodes: [64]stdx.Io.Terminal.Progress.Node = undefined;
//! var progress: stdx.Io.Terminal.Progress = .{ .nodes = &nodes };
//! const build = progress.add("build", .{ .total = 2 });
//! const compile = build.add("compile", .{ .total = 120, .unit = "files" });
//! // In any thread:
//! compile.advance(1);
//! // In the thread that draws:
//! _ = progress.draw(area, tick, .{});
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Region = @import("../../screen/Region.zig");
const progress_bar = @import("../charts/progress.zig");
const Spinner = @import("spinner.zig").Spinner;
const safe = @import("../text/safe.zig");
const copy = @import("store.zig").copy;

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var tick: u64 = 0;
// docs:context var screen: stdx.Io.Terminal.Screen = undefined;
// docs:context var width: u16 = 80;
// docs:context var build: stdx.Io.Terminal.Progress.Task = undefined;
// docs:context var bytes_read: u64 = 0;
// docs:context var files: []const []const u8 = &.{};

/// The type of this file.
const Progress = @This();

/// The most jobs that a tree shows.
pub const nodes_max = 256;
/// The most bytes of a name.
pub const name_len_max = 48;
/// The most bytes of a unit.
pub const unit_len_max = 12;
/// The most levels of jobs below each other.
const depth_max = 8;
/// The most cells of a bar.
const bar_max = 24;

/// Holds the jobs. The number of items is the most jobs, up to `nodes_max`.
nodes: []Node,
/// The number of jobs that `add` started.
reserved: std.atomic.Value(u32) = .init(0),

/// What a job does now.
///
/// ```zig
/// task.setState(.waiting);
/// ```
pub const State = enum(u8) {
    /// It did not start.
    waiting,
    /// It works now.
    running,
    /// It ended well.
    done,
    /// It ended with an error.
    failed,
};

/// One job. The tree fills it.
///
/// ```zig
/// var nodes: [32]stdx.Io.Terminal.Progress.Node = undefined;
/// ```
pub const Node = struct {
    /// `true` when the other fields are ready to read.
    is_ready: std.atomic.Value(bool),
    /// The units that are done.
    done: std.atomic.Value(u64),
    /// All units, or 0 when nobody knows.
    total: std.atomic.Value(u64),
    /// What it does now.
    state: std.atomic.Value(State),
    /// The index of the job above it, or `nodes_max` for a job at the top.
    parent: u32,
    /// The bytes of the name.
    name: [name_len_max]u8,
    /// The number of bytes of the name.
    name_len: u16,
    /// The bytes of the unit.
    unit: [unit_len_max]u8,
    /// The number of bytes of the unit.
    unit_len: u16,
};

/// The parts of a job that you do not always give.
///
/// ```zig
/// const task = progress.add("download", .{ .total = 4096, .unit = "KiB", .state = .waiting });
/// ```
pub const AddOptions = struct {
    /// All units, or 0 when you do not know.
    total: u64 = 0,
    /// The name of a unit, or `""`.
    unit: []const u8 = "",
    /// What it does at the start.
    state: State = .running,
};

/// A handle of one job. Copy it to the thread that does the job. Each method is
/// safe from any thread, and does nothing for a job that had no room.
///
/// ```zig
/// const task = progress.add("test", .{ .total = 40 });
/// defer task.setState(.done);
/// task.advance(1);
/// ```
pub const Task = struct {
    /// The tree of the job.
    progress: *Progress,
    /// The index of the job, or `nodes_max` for no job.
    index: u32,

    /// Adds a job below this one. It is at the top of the tree when this job had
    /// no room.
    ///
    /// ```zig
    /// const link = build.add("link", .{});
    /// ```
    ///
    /// Returns the handle of the new job.
    pub fn add(
        /// The job above.
        task: Task,
        /// The name, which is cut after `name_len_max` bytes.
        name: []const u8,
        /// The total, the unit and the state.
        options: AddOptions,
    ) Task {
        return task.progress.insert(task.index, name, options);
    }

    /// Adds to the units that are done.
    ///
    /// ```zig
    /// task.advance(1);
    /// ```
    pub fn advance(
        /// The job.
        task: Task,
        /// The number of units.
        count: u64,
    ) void {
        const node = task.get() orelse return;
        _ = node.done.fetchAdd(count, .monotonic);
    }

    /// Sets the units that are done.
    ///
    /// ```zig
    /// task.set(bytes_read);
    /// ```
    pub fn set(
        /// The job.
        task: Task,
        /// The number of units.
        done: u64,
    ) void {
        const node = task.get() orelse return;
        node.done.store(done, .monotonic);
    }

    /// Sets all units, such as after a scan counted them.
    ///
    /// ```zig
    /// task.setTotal(files.len);
    /// ```
    pub fn setTotal(
        /// The job.
        task: Task,
        /// The number of units, or 0 when nobody knows.
        total: u64,
    ) void {
        const node = task.get() orelse return;
        node.total.store(total, .monotonic);
    }

    /// Sets what the job does now.
    ///
    /// ```zig
    /// task.setState(.failed);
    /// ```
    pub fn setState(
        /// The job.
        task: Task,
        /// The new state.
        state: State,
    ) void {
        const node = task.get() orelse return;
        node.state.store(state, .release);
    }

    /// Gives the job, or `null` for no job.
    fn get(
        /// The handle.
        task: Task,
    ) ?*Node {
        if (task.index >= task.progress.capacity()) return null;

        return &task.progress.nodes[task.index];
    }
};

/// How `draw` looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.Progress.DrawOptions = .{ .hide_done_children = true, .ascii = true };
/// ```
pub const DrawOptions = struct {
    /// Does not show the jobs below a job that is done.
    hide_done_children: bool = false,
    /// Uses ASCII characters only.
    ascii: bool = false,
    /// How a name looks.
    name_style: Style = .{},
    /// How the lines of the tree and the counts look.
    muted_style: Style = .{ .dim = true },
    /// The mark and bar of a job that runs.
    running_style: Style = .{ .foreground = .{ .basic = .cyan } },
    /// The mark and bar of a job that is done.
    done_style: Style = .{ .foreground = .{ .basic = .green } },
    /// The mark and bar of a job that failed.
    failed_style: Style = .{ .foreground = .{ .basic = .red }, .bold = true },
};

/// One row: a job and its place in the tree.
const Row = struct {
    /// The index of the job.
    index: u32,
    /// The number of jobs above it.
    depth: u8,
    /// Bit `n` is set when the job at depth `n` of its path is the last one of its
    /// group.
    lasts: u8,
};

/// The rows of one `draw`.
const Rows = struct {
    /// The rows, in the order of the screen.
    items: [nodes_max]Row = undefined,
    /// The number of rows.
    len: usize = 0,
};

/// Adds a job at the top of the tree. It is safe from any thread. A job with no
/// room does not show.
///
/// ```zig
/// const build = progress.add("build", .{ .total = 3 });
/// ```
///
/// Returns the handle of the job.
pub fn add(
    /// The tree.
    progress: *Progress,
    /// The name, which is cut after `name_len_max` bytes.
    name: []const u8,
    /// The total, the unit and the state.
    options: AddOptions,
) Task {
    return progress.insert(nodes_max, name, options);
}

/// Removes all jobs. No other thread can use the tree or a handle at this time.
///
/// ```zig
/// progress.reset();
/// ```
pub fn reset(
    /// The tree.
    progress: *Progress,
) void {
    progress.reserved.store(0, .release);
}

/// Gives the number of rows that `draw` needs, for the size of an `InlineView`.
///
/// ```zig
/// try screen.resize(gpa, .{ .rows = @intCast(progress.rowCount(.{})), .columns = width });
/// ```
///
/// Returns the number.
pub fn rowCount(
    /// The tree.
    progress: *const Progress,
    /// Tells which jobs show.
    options: DrawOptions,
) usize {
    var rows: Rows = .{};
    progress.collect(&rows, .{ .index = nodes_max, .depth = 0, .lasts = 0 }, options);

    return rows.len;
}

/// Writes one row for each job: its mark, its name, its bar and its count. When
/// the rows do not fit, the last row gives the number of the others.
///
/// ```zig
/// _ = progress.draw(area, tick, .{});
/// ```
///
/// Returns the number of rows that it wrote.
pub fn draw(
    /// The tree.
    progress: *const Progress,
    /// Where it goes.
    area: Region,
    /// A count that grows, for the spinners.
    tick: u64,
    /// How it looks.
    options: DrawOptions,
) u16 {
    var rows: Rows = .{};
    progress.collect(&rows, .{ .index = nodes_max, .depth = 0, .lasts = 0 }, options);
    var names: usize = 0;
    for (rows.items[0..rows.len]) |row| {
        const node = &progress.nodes[row.index];
        names = @max(names, safe.safeWidth(node.name[0..node.name_len]) + @as(usize, row.depth) * 3 + 2);
    }
    // The names take at most half of a narrow area.
    const name_width: u16 = @intCast(@min(names, area.columns / 2 + area.columns % 2));
    const is_cut = rows.len > area.rows;
    const count: u16 = @intCast(if (is_cut) area.rows -| 1 else rows.len);
    for (rows.items[0..count], 0..) |row, at| {
        const line = area.row(@intCast(at));
        // A region has no errors.
        writeRow(line, &progress.nodes[row.index], row, name_width, tick, options) catch unreachable;
    }
    if (!is_cut or area.rows == 0) return count;
    var buffer: [32]u8 = undefined;
    // A number of a `usize` fits.
    const label = std.fmt.bufPrint(&buffer, "+{d} more", .{rows.len - count}) catch unreachable;
    area.row(count).print(label, options.muted_style);

    return count + 1;
}

/// Gives the number of jobs that have a slot.
fn capacity(
    /// The tree.
    progress: *const Progress,
) u32 {
    return @intCast(@min(progress.nodes.len, nodes_max));
}

/// Takes a slot, fills it and then shows it to the reader.
fn insert(
    /// The tree.
    progress: *Progress,
    /// The index of the job above, or `nodes_max`.
    parent: u32,
    /// The name.
    name: []const u8,
    /// The rest of the job.
    options: AddOptions,
) Task {
    var index = progress.reserved.load(.monotonic);
    // Each failed turn means that another thread took a slot, so it ends.
    while (index < progress.capacity()) {
        index = progress.reserved.cmpxchgWeak(index, index + 1, .acquire, .monotonic) orelse break;
    }
    if (index >= progress.capacity()) return .{ .progress = progress, .index = nodes_max };
    const node = &progress.nodes[index];
    node.is_ready.store(false, .monotonic);
    node.done.store(0, .monotonic);
    node.total.store(options.total, .monotonic);
    node.state.store(options.state, .monotonic);
    node.parent = parent;
    node.name_len = copy(&node.name, name);
    node.unit_len = copy(&node.unit, options.unit);
    node.is_ready.store(true, .release);

    return .{ .progress = progress, .index = index };
}

/// Adds the rows of the jobs below one job, each with the jobs below it.
fn collect(
    /// The tree.
    progress: *const Progress,
    /// Gets the rows.
    rows: *Rows,
    /// The job above, whose `depth` is the depth of its children.
    above: Row,
    /// Tells which jobs show.
    options: DrawOptions,
) void {
    const count = @min(progress.reserved.load(.acquire), progress.capacity());
    var next = progress.childAfter(above.index, 0, count);
    while (next) |index| {
        next = progress.childAfter(above.index, index + 1, count);
        if (rows.len == nodes_max) return;
        const last: u8 = @intFromBool(next == null);
        const lasts = above.lasts | (last << @intCast(above.depth));
        rows.items[rows.len] = .{ .index = index, .depth = above.depth, .lasts = lasts };
        rows.len += 1;
        const is_done = progress.nodes[index].state.load(.acquire) == .done;
        if (above.depth + 1 == depth_max or (is_done and options.hide_done_children)) continue;
        progress.collect(rows, .{ .index = index, .depth = above.depth + 1, .lasts = lasts }, options);
    }
}

/// Gives the first ready job below `parent` from `start`, or `null`.
fn childAfter(
    /// The tree.
    progress: *const Progress,
    /// The index of the job above, or `nodes_max`.
    parent: u32,
    /// The first index to look at.
    start: u32,
    /// The number of slots in use.
    count: u32,
) ?u32 {
    for (@min(start, count)..count) |index| {
        const node = &progress.nodes[index];
        if (node.is_ready.load(.acquire) and node.parent == parent) return @intCast(index);
    }

    return null;
}

/// Writes the row of one job.
///
/// Errors: those of `writeStyled`.
fn writeRow(
    /// One row.
    line: Region,
    /// The job.
    node: *const Node,
    /// Its place in the tree.
    row: Row,
    /// The cells for the guides, the mark and the name.
    name_width: u16,
    /// A count for the spinner.
    tick: u64,
    /// How it looks.
    options: DrawOptions,
) Error!void {
    var canvas: Canvas = .of(line);
    try writeGuides(&canvas, row, options);
    const state = node.state.load(.acquire);
    const spinner: Spinner = if (options.ascii) .ascii else .dots;
    const mark: []const u8, const style: Style = switch (state) {
        .waiting => .{ if (options.ascii) "." else "◌", options.muted_style },
        .running => .{ spinner.frame(@truncate(tick)), options.running_style },
        .done => .{ if (options.ascii) "+" else "✓", options.done_style },
        .failed => .{ if (options.ascii) "x" else "✗", options.failed_style },
    };
    try canvas.text(mark, style);
    try canvas.text(" ", .{});
    const cut: safe.TruncateOptions = .{ .mark = if (options.ascii) ".." else "…" };
    const room = name_width -| canvas.region.cursor.column;
    _ = try safe.writeCut(&canvas, node.name[0..node.name_len], room, options.name_style, cut);
    canvas.region.cursor.column = name_width +| 1;
    try writeAmount(&canvas, node, style, options);
}

/// Writes the lines of the tree before a job.
///
/// Errors: those of `writeStyled`.
fn writeGuides(
    /// Gets the lines.
    canvas: *Canvas,
    /// The place of the job.
    row: Row,
    /// How it looks.
    options: DrawOptions,
) Error!void {
    if (row.depth == 0) return;
    for (1..row.depth) |depth| {
        const is_last = row.lasts & (@as(u8, 1) << @intCast(depth)) != 0;
        const through: []const u8 = if (options.ascii) "|  " else "│  ";
        try canvas.text(if (is_last) "   " else through, options.muted_style);
    }
    const is_last = row.lasts & (@as(u8, 1) << @intCast(row.depth)) != 0;
    const branch: []const u8 = if (options.ascii) "|- " else "├─ ";
    const corner: []const u8 = if (options.ascii) "`- " else "└─ ";
    try canvas.text(if (is_last) corner else branch, options.muted_style);
}

/// Writes the bar of a job with a total, and then its count.
///
/// Errors: those of `writeStyled`.
fn writeAmount(
    /// Gets the bar, at its cursor.
    canvas: *Canvas,
    /// The job.
    node: *const Node,
    /// The style of its state.
    style: Style,
    /// How it looks.
    options: DrawOptions,
) Error!void {
    const done = node.done.load(.monotonic);
    const total = node.total.load(.monotonic);
    if (done == 0 and total == 0) return;
    const unit = node.unit[0..node.unit_len];
    const space: []const u8 = if (unit.len > 0) " " else "";
    var buffer: [64]u8 = undefined;
    // Two numbers of a `u64` and a unit fit.
    const amount = (if (total == 0)
        std.fmt.bufPrint(&buffer, "{d}{s}{s}", .{ done, space, unit })
    else
        std.fmt.bufPrint(&buffer, "{d}/{d}{s}{s}", .{ done, total, space, unit })) catch unreachable;
    const columns = canvas.region.region.columns;
    const left = columns -| canvas.region.cursor.column;
    // The bar goes away first in a narrow space.
    const bar: u16 = @intCast(@min(bar_max, left -| (safe.safeWidth(amount) + 1)));
    if (total > 0 and bar >= 4) {
        const fraction = @as(f64, @floatFromInt(done)) / @as(f64, @floatFromInt(total));
        const at = canvas.region.cursor;
        const target = canvas.region.region.sub(at, .{ .rows = 1, .columns = bar });
        try progress_bar.writeProgressBar(target, fraction, .{
            .fill = if (options.ascii) .ascii else .line,
            .style = style,
            .empty_style = options.muted_style,
        });
        canvas.region.cursor.column += bar + 1;
    }
    _ = try safe.writeCut(canvas, amount, columns -| canvas.region.cursor.column, options.muted_style, .{ .mark = "" });
}
