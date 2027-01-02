//! Shows the lines of a diff: in one column or side by side, with line numbers,
//! changed words and folded unchanged lines.
//!
//! ```zig
//! // Print the change of a mutant.
//! try stdx.Io.Terminal.DiffView.writeTexts(gpa, terminal, original, mutant, .{ .title = "src/a.zig" });
//!
//! // Or keep a view that scrolls.
//! var view: stdx.Io.Terminal.DiffView = .{};
//! if (view.handle(event)) continue;
//! view.draw(area, lines, .{ .layout = .auto });
//! ```

const std = @import("std");
const Allocator = std.mem.Allocator;
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const Canvas = @import("../canvas.zig").Canvas;
const Region = @import("../../screen/Region.zig");
const scrollbar = @import("../controls/scrollbar.zig");
const glyph_module = @import("../../screen/glyph.zig");
const safe = @import("safe.zig");
const highlight = @import("highlight.zig");
const code_line = @import("code_line.zig");
const diff = @import("diff.zig");
const Scroller = @import("Scroller.zig");

const Style = terminal_module.Style;
const Error = terminal_module.StyleError;
const Line = diff.Line;

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context const original: []const u8 = "";
// docs:context const mutant: []const u8 = "";
// docs:context const lines: []const stdx.Io.Terminal.diff.Line = &.{};
// docs:context var view: stdx.Io.Terminal.DiffView = undefined;
// docs:context const path: []const u8 = "src/a.zig";

/// The type of this file.
const DiffView = @This();

/// The position of the view.
scroller: Scroller = .{},
/// Folds the long runs of unchanged lines. The `f` key changes it.
is_folded: bool = true,
/// The changed block that `n` and `p` moved to, from 0.
change: usize = 0,
/// `true` until the next `draw` moves to `change`.
is_jumping: bool = false,
/// Where the last `draw` wrote the lines, in cells of the screen. With one side it
/// leaves out the line numbers. Give it to `Selection.allow`.
text_place: ?Region.Rect = null,

/// The smallest width where `.auto` shows two sides.
const auto_split_width = 120;
/// The smallest width that can show two sides.
const split_width_min = 24;
/// The width of two sides on a terminal, without `Options.width`.
const split_width = 100;

/// Where the old and the new lines go.
///
/// ```zig
/// const options: stdx.Io.Terminal.DiffView.Options = .{ .layout = .split };
/// ```
pub const Layout = enum {
    /// One column, with removed lines above added lines.
    unified,
    /// The old text at the left, and the new text at the right.
    split,
    /// `split` from 120 cells, and `unified` below.
    auto,
};

/// When `write` puts a line of `^` below a changed line.
///
/// ```zig
/// const options: stdx.Io.Terminal.DiffView.Options = .{ .carets = .always };
/// ```
pub const Carets = enum {
    /// Only on a terminal with no colour, where marked words do not show.
    auto,
    /// Each time.
    always,
    /// Not at all.
    never,
};

/// The colours of a diff.
///
/// ```zig
/// // Backgrounds, so that syntax colours show on changed lines.
/// const options: stdx.Io.Terminal.DiffView.Options = .{ .theme = .tinted, .language = .zig };
/// ```
pub const Theme = struct {
    /// A removed line. Syntax colours show on its background.
    removed: Style = .{ .background = .{ .rgb = .{ .r = 72, .g = 24, .b = 34 } } },
    /// An added line.
    added: Style = .{ .background = .{ .rgb = .{ .r = 22, .g = 60, .b = 38 } } },
    /// The words of a removed line that changed. The underline shows with no colour.
    removed_mark: Style = .{ .background = .{ .rgb = .{ .r = 150, .g = 44, .b = 60 } }, .bold = true, .underline = true },
    /// The words of an added line that changed.
    added_mark: Style = .{ .background = .{ .rgb = .{ .r = 36, .g = 128, .b = 70 } }, .bold = true, .underline = true },
    /// The count of removed lines in the title.
    removed_count: Style = .{ .foreground = .{ .basic = .red }, .bold = true },
    /// The count of added lines in the title.
    added_count: Style = .{ .foreground = .{ .basic = .green }, .bold = true },
    /// The line numbers and the lines between parts.
    number: Style = .{ .dim = true },
    /// The header of a hunk.
    header: Style = .{ .foreground = .{ .basic = .cyan }, .bold = true },
    /// The row that stands for folded lines.
    fold: Style = .{ .dim = true, .italic = true },
    /// The title.
    title: Style = .{ .bold = true },

    /// The default, with coloured backgrounds.
    pub const tinted: Theme = .{};

    /// Colours of the text only, with no background.
    pub const plain: Theme = .{
        .removed = .{ .foreground = .{ .basic = .red } },
        .added = .{ .foreground = .{ .basic = .green } },
        .removed_mark = .{ .foreground = .{ .basic = .black }, .background = .{ .basic = .red }, .bold = true, .underline = true },
        .added_mark = .{ .foreground = .{ .basic = .black }, .background = .{ .basic = .green }, .bold = true, .underline = true },
    };
};

/// How a diff looks.
///
/// ```zig
/// const options: stdx.Io.Terminal.DiffView.Options = .{ .context = 2, .language = .zig };
/// ```
pub const Options = struct {
    /// One column or two.
    layout: Layout = .unified,
    /// The unchanged lines to keep at each side of a change. The others fold.
    /// `null` shows all lines.
    context: ?u16 = 3,
    /// Shows the numbers of the lines.
    line_numbers: bool = true,
    /// The language for syntax colours.
    language: highlight.Language = .plain,
    /// The colours of the diff.
    theme: Theme = .{},
    /// The syntax colours.
    syntax: highlight.Theme = .{},
    /// Marks the changed words inside changed lines.
    mark_words: bool = true,
    /// A line of `^` below the changed words, in `write` only.
    carets: Carets = .auto,
    /// A line above the diff, with the counts of changed lines. `""` shows none.
    title: []const u8 = "",
    /// Shows ASCII only.
    is_ascii: bool = false,
    /// The cells between two tab stops.
    tab_width: u8 = 4,
    /// The most cells of a line on a terminal. `null` cuts no line in one column,
    /// and gives two sides 100 cells. A region uses its own width.
    width: ?u16 = null,
};

/// One row of the view.
const Row = union(enum) {
    /// The index of a `.header` line.
    header: usize,
    /// The number of folded lines.
    fold: usize,
    /// A line in one column.
    unified: struct {
        /// The line.
        index: usize,
        /// The line that it changed to or from, or `null`.
        partner: ?usize,
    },
    /// A row of two sides.
    split: struct {
        /// The old line, or `null` for an empty side.
        left: ?usize,
        /// The new line, or `null` for an empty side.
        right: ?usize,
    },
};

/// A run of changed lines: removed lines, and then added lines.
const Block = struct {
    /// The first line.
    start: usize = 0,
    /// The number of removed lines.
    removed: usize = 0,
    /// The number of added lines.
    added: usize = 0,

    /// Gives the line after the block.
    fn end(
        /// The block.
        block: Block,
    ) usize {
        return block.start + block.removed + block.added;
    }

    /// Finds the block that starts at `start`.
    fn at(
        /// The lines of the diff.
        lines: []const Line,
        /// A changed line.
        start: usize,
    ) Block {
        var index = start;
        while (index < lines.len and lines[index].kind == .removed) index += 1;
        const removed = index - start;
        while (index < lines.len and lines[index].kind == .added) index += 1;

        return .{ .start = start, .removed = removed, .added = index - start - removed };
    }
};

/// Gives the rows of a diff, one at a time.
const Rows = struct {
    /// The lines of the diff.
    lines: []const Line,
    /// The lines to keep at each side of a change, or `null`.
    context: ?u16,
    /// `true` for two sides.
    is_split: bool,
    /// The next line.
    at: usize = 0,
    /// The block of changed lines that `at` is in.
    block: Block = .{},
    /// The rows of `block` that are given, for two sides.
    taken: usize = 0,
    /// The first line to fold.
    fold_start: usize = 0,
    /// The line after the last one to fold.
    fold_end: usize = 0,
    /// `true` when the last row started a block of changed lines.
    is_change: bool = false,

    /// Gives the next row, or `null` after the last one.
    fn next(
        /// The rows.
        rows: *Rows,
    ) ?Row {
        rows.is_change = false;
        if (rows.at >= rows.lines.len) return null;
        switch (rows.lines[rows.at].kind) {
            .header => {
                rows.at += 1;

                return .{ .header = rows.at - 1 };
            },
            .same => return rows.same(),
            .removed, .added => return rows.changed(),
        }
    }

    /// Gives the row of an unchanged line, or of a fold.
    fn same(
        /// The rows.
        rows: *Rows,
    ) Row {
        const index = rows.at;
        if (index == 0 or rows.lines[index - 1].kind != .same) rows.planFold();
        if (index == rows.fold_start and rows.fold_end > index) {
            rows.at = rows.fold_end;

            return .{ .fold = rows.fold_end - index };
        }
        rows.at += 1;
        if (!rows.is_split) return .{ .unified = .{ .index = index, .partner = null } };

        return .{ .split = .{ .left = index, .right = index } };
    }

    /// Finds the part to fold of the unchanged run that starts at `at`.
    fn planFold(
        /// The rows.
        rows: *Rows,
    ) void {
        rows.fold_start = 0;
        rows.fold_end = 0;
        const context = rows.context orelse return;
        var end = rows.at;
        while (end < rows.lines.len and rows.lines[end].kind == .same) end += 1;
        const head: usize = if (rows.at > 0 and rows.lines[rows.at - 1].kind != .header) context else 0;
        const tail: usize = if (end < rows.lines.len and rows.lines[end].kind != .header) context else 0;
        // A fold of one line saves nothing.
        if (end - rows.at <= head + tail + 1) return;
        rows.fold_start = rows.at + head;
        rows.fold_end = end - tail;
    }

    /// Gives the row of a changed line.
    fn changed(
        /// The rows.
        rows: *Rows,
    ) Row {
        if (rows.at >= rows.block.end() or rows.at < rows.block.start) {
            rows.block = .at(rows.lines, rows.at);
            rows.taken = 0;
            rows.is_change = true;
        }
        const block = rows.block;
        if (!rows.is_split) {
            const offset = rows.at - block.start;
            const is_removed = offset < block.removed;
            const pair = if (is_removed) offset else offset - block.removed;
            const has_pair = pair < if (is_removed) block.added else block.removed;
            const other = block.start + pair + if (is_removed) block.removed else 0;
            rows.at += 1;

            return .{ .unified = .{ .index = rows.at - 1, .partner = if (has_pair) other else null } };
        }
        const pair = rows.taken;
        rows.taken += 1;
        rows.at = if (rows.taken >= @max(block.removed, block.added)) block.end() else block.start + 1;

        return .{ .split = .{
            .left = if (pair < block.removed) block.start + pair else null,
            .right = if (pair < block.added) block.start + block.removed + pair else null,
        } };
    }
};

/// What all rows of one draw need.
const Frame = struct {
    /// The lines of the diff.
    lines: []const Line,
    /// How it looks.
    options: Options,
    /// The cells of a row.
    width: usize,
    /// `true` for two sides.
    is_split: bool,
    /// The digits of the largest line number.
    digits: usize,
    /// The cells out of sight at the left.
    skip: usize = 0,
    /// `true` to write the lines of `^`.
    has_carets: bool = false,

    /// Makes the frame for a width.
    fn of(
        /// The lines of the diff.
        lines: []const Line,
        /// How it looks.
        options: Options,
        /// The cells of the space, or `null` for no limit.
        room: ?u16,
    ) Frame {
        const wants_split = switch (options.layout) {
            .unified => false,
            .split => true,
            .auto => (room orelse split_width) >= auto_split_width,
        };
        const is_split = wants_split and (room orelse split_width) >= split_width_min;
        var largest: u32 = 0;
        for (lines) |line| largest = @max(largest, @max(line.old, line.new));
        var digits: usize = 1;
        while (largest >= 10) : (largest /= 10) digits += 1;
        const width: usize = room orelse if (is_split) split_width else std.math.maxInt(u16);

        return .{ .lines = lines, .options = options, .width = width, .is_split = is_split, .digits = digits };
    }

    /// Gives the rows.
    fn rows(
        /// The frame.
        frame: Frame,
        /// `false` shows all lines.
        is_folded: bool,
    ) Rows {
        return .{ .lines = frame.lines, .context = if (is_folded) frame.options.context else null, .is_split = frame.is_split };
    }

    /// Gives the cells before the text of a line: numbers and the sign.
    fn gutter(
        /// The frame.
        frame: Frame,
    ) usize {
        const numbers: usize = if (!frame.options.line_numbers) 0 else if (frame.is_split) frame.digits + 1 else 2 * frame.digits + 4;

        return numbers + 2;
    }

    /// Gives the cells of one side of two.
    fn side(
        /// The frame.
        frame: Frame,
    ) usize {
        return (frame.width -| 3) / 2;
    }

    /// Gives the cells for the text of a line.
    fn body(
        /// The frame.
        frame: Frame,
    ) usize {
        return (if (frame.is_split) frame.side() else frame.width) -| frame.gutter();
    }
};

/// Writes the whole diff, and a new line after each row.
///
/// ```zig
/// try stdx.Io.Terminal.DiffView.write(terminal, lines, .{ .title = "src/a.zig" });
/// ```
///
/// Errors: those of `writeStyled`. A region has none.
pub fn write(
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// The lines from `diff.compute` or `diff.parseUnified`.
    lines: []const Line,
    /// How it looks.
    options: Options,
) Error!void {
    var canvas: Canvas = .of(target);
    const is_region = @TypeOf(target) == Region;
    var frame: Frame = .of(lines, options, if (is_region) target.columns else options.width);
    frame.has_carets = switch (options.carets) {
        .auto => !is_region and canvas == .terminal and canvas.terminal.mode == .no_color,
        .always => true,
        .never => false,
    };
    try writeTitle(&canvas, frame);
    var rows = frame.rows(true);
    // Each row takes at least one line of the diff.
    for (0..lines.len) |_| {
        const row = rows.next() orelse return;
        try writeRow(&canvas, frame, row);
        try canvas.newline();
        if (frame.has_carets) try writeCarets(&canvas, frame, row);
    }
}

/// Compares two texts and writes the diff.
///
/// ```zig
/// try stdx.Io.Terminal.DiffView.writeTexts(gpa, terminal, "a < b", "a <= b", .{});
/// ```
///
/// Errors: those of `diff.compute` and `writeStyled`.
pub fn writeTexts(
    /// Owns the temporary memory.
    gpa: Allocator,
    /// A `std.Io.Terminal` or a `Region`.
    target: anytype,
    /// The text before the change.
    old: []const u8,
    /// The text after the change.
    new: []const u8,
    /// How it looks.
    options: Options,
) (diff.DiffError || Error)!void {
    const lines = try diff.compute(gpa, old, new);
    defer gpa.free(lines);
    try write(target, lines, options);
}

/// Writes the title and the counts, and then a new line.
///
/// Errors: those of `writeStyled`.
fn writeTitle(
    /// Gets the line.
    canvas: *Canvas,
    /// The frame.
    frame: Frame,
) Error!void {
    const options = frame.options;
    if (options.title.len == 0) return;
    const stats = diff.countChanges(frame.lines);
    const used = try safe.writeCut(canvas, options.title, frame.width, options.theme.title, .{});
    var buffer: [48]u8 = undefined;
    // Two numbers of a `usize` fit.
    const added = std.fmt.bufPrint(&buffer, "  +{d}", .{stats.added}) catch unreachable;
    const left = frame.width -| used;
    const after = try safe.writeCut(canvas, added, left, options.theme.added_count, .{});
    const removed = std.fmt.bufPrint(&buffer, " -{d}", .{stats.removed}) catch unreachable;
    _ = try safe.writeCut(canvas, removed, left - after, options.theme.removed_count, .{});
    try canvas.newline();
}

/// Writes one row, with no new line.
///
/// Errors: those of `writeStyled`.
fn writeRow(
    /// Gets the row.
    canvas: *Canvas,
    /// The frame.
    frame: Frame,
    /// The row.
    row: Row,
) Error!void {
    const theme = frame.options.theme;
    switch (row) {
        .header => |index| {
            _ = try safe.writeCut(canvas, frame.lines[index].text, frame.width, theme.header, .{});
        },
        .fold => |count| {
            var buffer: [64]u8 = undefined;
            const mark: []const u8 = if (frame.options.is_ascii) "..." else "⋯";
            const noun: []const u8 = if (count == 1) "line" else "lines";
            // A `usize` and the words fit.
            const text = std.fmt.bufPrint(&buffer, "{s} {d} unchanged {s}", .{ mark, count, noun }) catch unreachable;
            const indent = @min(frame.gutter() - 2, frame.width);
            try canvas.repeat(" ", indent, .{});
            _ = try safe.writeCut(canvas, text, frame.width - indent, theme.fold, .{});
        },
        .unified => |line| try writeSide(canvas, frame, line.index, line.partner, .both),
        .split => |pair| {
            try writeSide(canvas, frame, pair.left, pair.right, .old);
            try canvas.text(if (frame.options.is_ascii) " | " else " │ ", theme.number);
            try writeSide(canvas, frame, pair.right, pair.left, .new);
        },
    }
}

/// Which numbers a side shows.
const Side = enum { old, new, both };

/// Writes the numbers of a line, right aligned, and the separator.
///
/// Errors: those of `writeStyled`.
fn writeNumbers(
    /// Gets the numbers.
    canvas: *Canvas,
    /// The frame.
    frame: Frame,
    /// The line.
    line: Line,
    /// Which numbers.
    side: Side,
) Error!void {
    if (!frame.options.line_numbers) return;
    var style = frame.options.theme.number;
    style.background = switch (line.kind) {
        .removed => frame.options.theme.removed.background,
        .added => frame.options.theme.added.background,
        .same, .header => .default,
    };
    const numbers: []const u32 = switch (side) {
        .old => &.{line.old},
        .new => &.{line.new},
        .both => &.{ line.old, line.new },
    };
    for (numbers, 0..) |number, index| {
        if (index > 0) try canvas.text(" ", style);
        var buffer: [16]u8 = undefined;
        // A `u32` fits. The number 0 is a line that is not there.
        const digits = std.fmt.bufPrint(&buffer, "{d}", .{number}) catch unreachable;
        const shown = if (number == 0) "" else digits;
        try canvas.repeat(" ", frame.digits - shown.len, style);
        try canvas.text(shown, style);
    }
    if (side != .both) return canvas.text(" ", .{});
    try canvas.text(if (frame.options.is_ascii) " | " else " │ ", style);
}

/// Writes a line, or empty cells for a side with no line.
///
/// Errors: those of `writeStyled`.
fn writeSide(
    /// Gets the line.
    canvas: *Canvas,
    /// The frame.
    frame: Frame,
    /// The line, or `null`.
    index: ?usize,
    /// The line that it changed to or from, or `null`.
    partner: ?usize,
    /// Which side.
    side: Side,
) Error!void {
    const at = index orelse {
        try canvas.repeat(" ", frame.side(), .{});
        return;
    };
    const line = frame.lines[at];
    const options = frame.options;
    const style: Style = switch (line.kind) {
        .removed => options.theme.removed,
        .added => options.theme.added,
        .same, .header => .{},
    };
    // A short side has no room for the numbers.
    if (frame.side() < frame.gutter() and frame.is_split) return canvas.repeat(" ", frame.side(), .{});
    try writeNumbers(canvas, frame, line, side);
    const sign: []const u8 = switch (line.kind) {
        .removed => "- ",
        .added => "+ ",
        .same, .header => "  ",
    };
    try canvas.text(sign, style);
    var changes: diff.Changes = .{};
    const marks = marksOf(frame, at, partner, &changes);
    const has_syntax = line.kind == .same or style.background != .default;
    var tokens: [highlight.line_tokens_max]highlight.Token = undefined;
    const found = if (has_syntax) highlight.line(&tokens, line.text, options.language) else &.{};
    const pads = frame.is_split and side == .old;
    _ = try code_line.writeCodeLine(canvas, line.text, .{
        .width = frame.body(),
        .style = style,
        .tokens = found,
        .theme = options.syntax,
        .marks = marks,
        .mark_style = if (line.kind == .removed) options.theme.removed_mark else options.theme.added_mark,
        .tab_width = options.tab_width,
        .skip = frame.skip,
        .cut_mark = if (options.is_ascii) ">" else "…",
        .is_padded = pads or (style.background != .default and frame.width < std.math.maxInt(u16)),
    });
}

/// Finds the changed words of a line against its partner.
fn marksOf(
    /// The frame.
    frame: Frame,
    /// The line.
    index: usize,
    /// The line that it changed to or from, or `null`.
    partner: ?usize,
    /// Holds the result.
    changes: *diff.Changes,
) []const code_line.Range {
    const other = partner orelse return &.{};
    const line = frame.lines[index];
    if (!frame.options.mark_words or line.kind == .same) return &.{};
    const is_removed = line.kind == .removed;
    const text = frame.lines[other].text;
    changes.* = diff.changedWords(if (is_removed) line.text else text, if (is_removed) text else line.text);

    return if (is_removed) changes.old() else changes.new();
}

/// Writes `^` below each marked cell, up to the last one. Returns the cells that
/// it used.
///
/// Errors: those of `writeStyled`.
fn writeUnder(
    /// Gets the line.
    canvas: *Canvas,
    /// The frame.
    frame: Frame,
    /// The text of the line above.
    text: []const u8,
    /// Its marked parts.
    marks: []const code_line.Range,
    /// The style.
    style: Style,
) Error!usize {
    if (marks.len == 0) return 0;
    var index: usize = 0;
    var column: usize = 0;
    var used: usize = 0;
    var blank: usize = 0;
    var mark: usize = 0;
    const end = frame.skip + frame.body() -| 1;
    while (index < text.len and column < end and mark < marks.len) {
        const glyph = glyph_module.next(text[index..]);
        const is_tab = text[index] == '\t';
        const tab: usize = if (frame.options.tab_width == 0) 1 else frame.options.tab_width - column % frame.options.tab_width;
        const cells: usize = if (is_tab) tab else glyph.width;
        const is_marked = index >= marks[mark].start;
        index += glyph.len;
        if (index >= marks[mark].end) mark += 1;
        const shown = cells -| (frame.skip -| column);
        column += cells;
        if (!is_marked) {
            blank += shown;
            continue;
        }
        try canvas.repeat(" ", blank, .{});
        try canvas.repeat("^", shown, style);
        used += blank + shown;
        blank = 0;
    }

    return used;
}

/// Writes the line of `^` below a row, when the row has marked words.
///
/// Errors: those of `writeStyled`.
fn writeCarets(
    /// Gets the line.
    canvas: *Canvas,
    /// The frame.
    frame: Frame,
    /// The row above.
    row: Row,
) Error!void {
    const indexes: [2]?usize, const partners: [2]?usize = switch (row) {
        .unified => |line| .{ .{ line.index, null }, .{ line.partner, null } },
        .split => |pair| .{ .{ pair.left, pair.right }, .{ pair.right, pair.left } },
        .header, .fold => return,
    };
    var changes: [2]diff.Changes = @splat(.{});
    var marks: [2][]const code_line.Range = @splat(&.{});
    for (indexes, partners, 0..) |index, partner, side| {
        const at = index orelse continue;
        marks[side] = marksOf(frame, at, partner, &changes[side]);
    }
    if (marks[0].len == 0 and marks[1].len == 0) return;
    var pending: usize = 0;
    for (indexes, marks, 0..) |index, ranges, side| {
        if (ranges.len > 0) {
            const line = frame.lines[index.?];
            const style = if (line.kind == .removed) frame.options.theme.removed else frame.options.theme.added;
            try canvas.repeat(" ", pending + frame.gutter(), .{});
            pending = 0;
            const used = try writeUnder(canvas, frame, line.text, ranges, style);
            pending = frame.body() - @min(used, frame.body()) + 3;
        } else if (side == 0) pending = frame.side() + 3;
    }
    try canvas.newline();
}

/// What a walk over all rows finds.
const Measure = struct {
    /// The number of rows.
    total: usize = 0,
    /// The first row of the change that the view looks for.
    change_row: usize = 0,
    /// The number of changed blocks.
    changes: usize = 0,
};

/// Counts the rows and the changed blocks.
fn measure(
    /// The frame.
    frame: Frame,
    /// `true` to fold.
    is_folded: bool,
    /// The changed block to find.
    change: usize,
) Measure {
    var result: Measure = .{};
    var rows = frame.rows(is_folded);
    for (0..frame.lines.len) |_| {
        _ = rows.next() orelse break;
        if (rows.is_change) {
            if (result.changes <= change) result.change_row = result.total;
            result.changes += 1;
        }
        result.total += 1;
    }

    return result;
}

/// Writes the rows in view, with a scrollbar when there are more rows. The view
/// does not keep `lines`. It writes no lines of `^`.
///
/// ```zig
/// view.draw(area, lines, .{ .title = path, .language = .zig, .theme = .tinted });
/// ```
pub fn draw(
    /// The view.
    view: *DiffView,
    /// Where to write.
    area: Region,
    /// The lines of the diff.
    lines: []const Line,
    /// How it looks.
    options: Options,
) void {
    const top: u16 = @intFromBool(options.title.len > 0 and area.rows > 0);
    const body = area.sub(.{ .row = top }, .{ .rows = area.rows - top, .columns = area.columns });
    var frame: Frame = .of(lines, options, area.columns);
    var found = measure(frame, view.is_folded, view.change);
    const has_bar = found.total > body.rows and area.columns > 1;
    if (has_bar) {
        frame = .of(lines, options, area.columns - 1);
        found = measure(frame, view.is_folded, view.change);
    }
    view.scroller.fit(area.rect(), found.total, body.rows);
    var longest: usize = 0;
    for (lines) |line| longest = @max(longest, code_line.lineWidth(line.text, options.tab_width));
    view.scroller.column_max = longest -| frame.body();
    view.scroller.column = @min(view.scroller.column, view.scroller.column_max);
    view.change = @min(view.change, found.changes -| 1);
    if (view.is_jumping) {
        view.is_jumping = false;
        view.scroller.offset = @min(found.change_row -| body.rows / 3, found.total -| body.rows);
    }
    frame.skip = view.scroller.column;
    var title: Canvas = .of(area);
    // A region has no errors.
    writeTitle(&title, frame) catch unreachable;
    const left: u16 = if (frame.is_split) 0 else @intCast(@min(frame.gutter(), body.columns));
    const columns = body.columns - left - @intFromBool(has_bar and body.columns > left);
    view.text_place = body.sub(.{ .column = left }, .{ .rows = body.rows, .columns = columns }).rect();
    view.drawRows(body, frame);
    if (!has_bar) return;
    const bar = body.sub(.{ .column = area.columns - 1 }, .{ .rows = body.rows, .columns = 1 });
    scrollbar.writeScrollbar(bar, view.scroller.scroll(), .{ .track_style = options.theme.number });
}

/// Writes the rows from the offset of the view.
fn drawRows(
    /// The view, after the sizes are set.
    view: *const DiffView,
    /// The region of the rows.
    body: Region,
    /// The frame.
    frame: Frame,
) void {
    var rows = frame.rows(view.is_folded);
    var index: usize = 0;
    while (index -| view.scroller.offset < body.rows) : (index += 1) {
        const row = rows.next() orelse return;
        if (index < view.scroller.offset) continue;
        var canvas: Canvas = .of(body.row(@intCast(index - view.scroller.offset)));
        // A region has no errors.
        writeRow(&canvas, frame, row) catch unreachable;
    }
}

/// Moves to the next or the previous change with `n` and `p`, and folds or
/// unfolds with `f`. Other keys and the wheel scroll: see `Scroller.handle`.
///
/// ```zig
/// if (view.handle(event)) continue;
/// ```
///
/// Returns `true` when it used the event.
pub fn handle(
    /// The view.
    view: *DiffView,
    /// The event.
    event: input_parser.Event,
) bool {
    const key = switch (event) {
        .key => |key| key,
        .mouse, .resize, .focus, .colour_scheme, .text, .unknown, .wake => return view.scroller.handle(event),
    };
    if (std.meta.eql(key, .char('f'))) {
        view.is_folded = !view.is_folded;
    } else if (std.meta.eql(key, .char('n'))) {
        view.change +|= 1;
    } else {
        if (!std.meta.eql(key, .char('p'))) return view.scroller.handle(event);
        view.change -|= 1;
    }
    view.is_jumping = true;

    return true;
}
