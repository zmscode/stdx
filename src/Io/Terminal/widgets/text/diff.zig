//! The difference between two texts, line by line. It uses the method of Myers
//! with a limit. `DiffView` shows the result.
//!
//! ```zig
//! const lines = try stdx.Io.Terminal.diff.compute(gpa, old, new);
//! defer gpa.free(lines);
//! ```

const std = @import("std");
const Allocator = std.mem.Allocator;
// docs:context const old: []const u8 = "";
// docs:context const new: []const u8 = "";
// docs:context var added: usize = 0;
// docs:context const patch: []const u8 = "";
// docs:context const lines: []const stdx.Io.Terminal.diff.Line = &.{};

/// The marked bytes of a line: see `code_line.Range`.
pub const Range = @import("code_line.zig").Range;

/// The most lines of one side.
pub const lines_max = 100_000;

/// The largest number of changed lines that the search finds. Above it, all of
/// the old lines show as removed, and all of the new lines as added.
pub const edits_max = 2000;

/// The most words of one line that `changedWords` compares.
pub const words_max = 96;

/// What a line of a diff is.
///
/// ```zig
/// const kind: stdx.Io.Terminal.diff.Kind = .added;
/// ```
pub const Kind = enum {
    /// A line of both texts.
    same,
    /// A line of the old text only.
    removed,
    /// A line of the new text only.
    added,
    /// A line of a unified diff that names a file or a hunk.
    header,
};

/// One line of a diff.
///
/// ```zig
/// if (line.kind == .added) added += 1;
/// ```
pub const Line = struct {
    /// What it is.
    kind: Kind,
    /// Its number in the old text, from 1. 0 for a line that is not there.
    old: u32 = 0,
    /// Its number in the new text, from 1. 0 for a line that is not there.
    new: u32 = 0,
    /// The line with no line end. It is a part of a text of the caller.
    text: []const u8,
};

/// The errors of `compute` and `parseUnified`.
pub const DiffError = Allocator.Error || error{
    /// A text has more than `lines_max` lines.
    TooLarge,
};

/// Splits a text into lines. A new line at the end starts no line. A carriage
/// return before a new line goes away.
fn split(
    /// Owns the result.
    gpa: Allocator,
    /// The text.
    text: []const u8,
) DiffError![][]const u8 {
    var count = std.mem.countScalar(u8, text, '\n');
    if (text.len > 0 and text[text.len - 1] != '\n') count += 1;
    if (count > lines_max) return error.TooLarge;
    const lines = try gpa.alloc([]const u8, count);
    var parts = std.mem.splitScalar(u8, text, '\n');
    for (lines) |*line| line.* = std.mem.trimEnd(u8, parts.next() orelse "", "\r");

    return lines;
}

/// The state of one search: the two sides and the result.
const Search = struct {
    /// The old lines between the equal start and end.
    old: []const []const u8,
    /// The new lines between the equal start and end.
    new: []const []const u8,
    /// Gets the lines of the diff.
    out: *std.ArrayList(Line),
    /// The number of lines before `old` and `new`.
    base: u32,

    /// Tells if the old line `x` is the new line `y`.
    fn isSame(
        /// The search.
        search: Search,
        /// An index of `old`.
        x: usize,
        /// An index of `new`.
        y: usize,
    ) bool {
        return std.mem.eql(u8, search.old[x], search.new[y]);
    }

    /// Adds one line. The list has room for it.
    fn add(
        /// The search.
        search: Search,
        /// What it is.
        kind: Kind,
        /// The index of the old line.
        x: usize,
        /// The index of the new line.
        y: usize,
    ) void {
        search.out.appendAssumeCapacity(.{
            .kind = kind,
            .old = if (kind == .added) 0 else search.base + @as(u32, @intCast(x)) + 1,
            .new = if (kind == .removed) 0 else search.base + @as(u32, @intCast(y)) + 1,
            .text = if (kind == .added) search.new[y] else search.old[x],
        });
    }
};

/// Gives `true` when the path of diagonal `k` comes from the diagonal above it.
fn isDown(
    /// The furthest `x` of each diagonal. Index `centre` is diagonal 0.
    reach: []const u32,
    /// The index of diagonal 0.
    centre: usize,
    /// The diagonal.
    k: isize,
    /// The number of edits.
    edits: isize,
) bool {
    if (k == -edits) return true;
    if (k == edits) return false;
    const at: usize = @intCast(@as(isize, @intCast(centre)) + k);

    return reach[at - 1] < reach[at + 1];
}

/// Finds the least number of edits, and keeps the reach of each step in `trace`.
/// The reach of step `d` starts at `d * d` and has `2 * d + 1` items. Returns
/// `null` above `edits_max`.
fn forward(
    /// Owns `trace`.
    gpa: Allocator,
    /// The two sides.
    search: Search,
    /// Gets the reach of each step.
    trace: *std.ArrayList(u32),
) Allocator.Error!?usize {
    // The type is explicit: `@min` would give a type too small for the sizes below.
    const limit: usize = @min(search.old.len + search.new.len, edits_max);
    const reach = try gpa.alloc(u32, 2 * limit + 3);
    defer gpa.free(reach);
    @memset(reach, 0);
    const centre = limit + 1;
    for (0..limit + 1) |step| {
        const edits: isize = @intCast(step);
        var k = -edits;
        var is_done = false;
        while (k <= edits) : (k += 2) {
            const at: usize = @intCast(@as(isize, @intCast(centre)) + k);
            var x: usize = if (isDown(reach, centre, k, edits)) reach[at + 1] else reach[at - 1] + 1;
            var y: usize = @intCast(@as(isize, @intCast(x)) - k);
            while (x < search.old.len and y < search.new.len and search.isSame(x, y)) : (y += 1) x += 1;
            reach[at] = @intCast(x);
            is_done = is_done or (x >= search.old.len and y >= search.new.len);
        }
        try trace.appendSlice(gpa, reach[centre - step .. centre + step + 1]);
        if (is_done) return step;
    }

    return null;
}

/// Walks back through `trace` and adds the lines, from the last to the first.
fn backward(
    /// The two sides.
    search: Search,
    /// The reach of each step.
    trace: []const u32,
    /// The number of edits.
    edits: usize,
) void {
    var x = search.old.len;
    var y = search.new.len;
    var step = edits;
    while (step > 0) : (step -= 1) {
        const before = step - 1;
        const reach = trace[before * before ..][0 .. 2 * before + 1];
        const k = @as(isize, @intCast(x)) - @as(isize, @intCast(y));
        const down = isDown(reach, before, k, @intCast(step));
        const previous: isize = if (down) k + 1 else k - 1;
        const px: usize = reach[@intCast(@as(isize, @intCast(before)) + previous)];
        const py: usize = @intCast(@as(isize, @intCast(px)) - previous);
        const start = if (down) px else px + 1;
        while (x > start) {
            x -= 1;
            y -= 1;
            search.add(.same, x, y);
        }
        search.add(if (down) .added else .removed, if (down) 0 else px, if (down) py else 0);
        x = px;
        y = py;
    }
    while (x > 0 and y > 0) {
        x -= 1;
        y -= 1;
        search.add(.same, x, y);
    }
}

/// Puts the removed lines of each changed block before the added lines.
fn order(
    /// Owns the temporary memory.
    gpa: Allocator,
    /// The lines of the diff.
    lines: []Line,
) Allocator.Error!void {
    const copy = try gpa.dupe(Line, lines);
    defer gpa.free(copy);
    var start: usize = 0;
    while (start < copy.len) {
        var end = start;
        while (end < copy.len and copy[end].kind != .same) end += 1;
        var at = start;
        for ([_]Kind{ .removed, .added }) |kind| {
            for (copy[start..end]) |line| {
                if (line.kind != kind) continue;
                lines[at] = line;
                at += 1;
            }
        }
        start = end + 1;
    }
}

/// Finds the difference between two texts.
///
/// ```zig
/// const lines = try stdx.Io.Terminal.diff.compute(gpa, "a < b\n", "a <= b\n");
/// defer gpa.free(lines); // One removed line and one added line.
/// ```
///
/// Returns each line of both texts, in order. The caller frees the slice. The
/// lines are parts of `old` and `new`, so keep both texts as long as the slice.
///
/// Errors:
/// - `error.OutOfMemory`: the allocator had no memory.
/// - `error.TooLarge`: a text has more than `lines_max` lines.
pub fn compute(
    /// Owns the result and the temporary memory.
    gpa: Allocator,
    /// The text before the change.
    old: []const u8,
    /// The text after the change.
    new: []const u8,
) DiffError![]Line {
    const before = try split(gpa, old);
    defer gpa.free(before);
    const after = try split(gpa, new);
    defer gpa.free(after);
    var head: usize = 0;
    while (head < before.len and head < after.len and std.mem.eql(u8, before[head], after[head])) head += 1;
    var tail: usize = 0;
    const room = @min(before.len, after.len) - head;
    while (tail < room and std.mem.eql(u8, before[before.len - 1 - tail], after[after.len - 1 - tail])) tail += 1;

    var out: std.ArrayList(Line) = try .initCapacity(gpa, before.len + after.len);
    errdefer out.deinit(gpa);
    for (before[0..head], 1..) |text, number| {
        out.appendAssumeCapacity(.{ .kind = .same, .old = @intCast(number), .new = @intCast(number), .text = text });
    }
    const search: Search = .{
        .old = before[head .. before.len - tail],
        .new = after[head .. after.len - tail],
        .out = &out,
        .base = @intCast(head),
    };
    try middle(gpa, search);
    for (before[before.len - tail ..], 0..) |text, index| {
        out.appendAssumeCapacity(.{
            .kind = .same,
            .old = @intCast(before.len - tail + index + 1),
            .new = @intCast(after.len - tail + index + 1),
            .text = text,
        });
    }
    try order(gpa, out.items);

    return out.toOwnedSlice(gpa);
}

/// Adds the lines between the equal start and end.
fn middle(
    /// Owns the temporary memory.
    gpa: Allocator,
    /// The two sides.
    search: Search,
) Allocator.Error!void {
    var trace: std.ArrayList(u32) = .empty;
    defer trace.deinit(gpa);
    const start = search.out.items.len;
    if (try forward(gpa, search, &trace)) |edits| {
        backward(search, trace.items, edits);
        std.mem.reverse(Line, search.out.items[start..]);
        return;
    }
    for (0..search.old.len) |x| search.add(.removed, x, 0);
    for (0..search.new.len) |y| search.add(.added, 0, y);
}

/// The number of changed lines.
///
/// ```zig
/// const stats: stdx.Io.Terminal.diff.Stats = stdx.Io.Terminal.diff.countChanges(lines);
/// ```
pub const Stats = struct {
    /// The lines of the new text only.
    added: usize = 0,
    /// The lines of the old text only.
    removed: usize = 0,
};

/// Counts the changed lines.
///
/// Returns the counts.
///
/// ```zig
/// const stats = countChanges(lines); // `stats.added` and `stats.removed`
/// ```
pub fn countChanges(
    /// The lines of a diff.
    lines: []const Line,
) Stats {
    var stats: Stats = .{};
    for (lines) |line| switch (line.kind) {
        .added => stats.added += 1,
        .removed => stats.removed += 1,
        .same, .header => {},
    };

    return stats;
}

/// The numbers of the next lines of a hunk.
const Hunk = struct {
    /// The next old number.
    old: u32 = 0,
    /// The next new number.
    new: u32 = 0,
    /// The old lines that the hunk still has.
    old_left: u32 = 0,
    /// The new lines that the hunk still has.
    new_left: u32 = 0,

    /// Reads `@@ -12,3 +12,4 @@`. A header that it cannot read gives no lines.
    fn parse(
        /// The header line.
        header: []const u8,
    ) Hunk {
        var hunk: Hunk = .{};
        var parts = std.mem.tokenizeScalar(u8, header, ' ');
        _ = parts.next();
        const old = range(parts.next() orelse return hunk, '-') orelse return hunk;
        const new = range(parts.next() orelse return hunk, '+') orelse return hunk;
        hunk = .{ .old = old[0], .old_left = old[1], .new = new[0], .new_left = new[1] };

        return hunk;
    }

    /// Reads `-12,3` or `+12`. Returns the first number and the count.
    fn range(
        /// The part of the header.
        part: []const u8,
        /// `-` or `+`.
        sign: u8,
    ) ?[2]u32 {
        if (part.len < 2 or part[0] != sign) return null;
        var numbers = std.mem.splitScalar(u8, part[1..], ',');
        const first = std.fmt.parseInt(u32, numbers.first(), 10) catch return null;
        const count = std.fmt.parseInt(u32, numbers.next() orelse "1", 10) catch return null;

        return .{ first, count };
    }

    /// Gives the line of a diff for one line of the hunk.
    fn take(
        /// The hunk, with lines left.
        hunk: *Hunk,
        /// The line, with its mark.
        text: []const u8,
    ) Line {
        const mark: u8 = if (text.len == 0) ' ' else text[0];
        const kind: Kind = switch (mark) {
            '-' => .removed,
            '+' => .added,
            // lint:allow switch_else: each other byte is a line of both sides.
            else => .same,
        };
        var line: Line = .{ .kind = kind, .text = text[@min(text.len, 1)..] };
        if (kind != .added) {
            line.old = hunk.old;
            hunk.old +|= 1;
            hunk.old_left -|= 1;
        }
        if (kind != .removed) {
            line.new = hunk.new;
            hunk.new +|= 1;
            hunk.new_left -|= 1;
        }

        return line;
    }
};

/// Reads a unified diff, such as the output of `diff -u` or `git diff`. The
/// lines that name files and hunks are `.header` lines. It accepts a diff that
/// is not correct.
///
/// ```zig
/// const lines = try stdx.Io.Terminal.diff.parseUnified(gpa, patch);
/// defer gpa.free(lines);
/// ```
///
/// Returns the lines. The caller frees the slice. The lines are parts of `text`.
///
/// Errors:
/// - `error.OutOfMemory`: the allocator had no memory.
/// - `error.TooLarge`: the diff has more than `lines_max` lines.
pub fn parseUnified(
    /// Owns the result.
    gpa: Allocator,
    /// The diff.
    text: []const u8,
) DiffError![]Line {
    const source = try split(gpa, text);
    defer gpa.free(source);
    var out: std.ArrayList(Line) = try .initCapacity(gpa, source.len);
    errdefer out.deinit(gpa);
    var hunk: Hunk = .{};
    for (source) |line| {
        // "\ No newline at end of file" is not a line of a side.
        if (std.mem.startsWith(u8, line, "\\")) continue;
        if (hunk.old_left > 0 or hunk.new_left > 0) {
            out.appendAssumeCapacity(hunk.take(line));
            continue;
        }
        if (std.mem.startsWith(u8, line, "@@")) hunk = .parse(line);
        out.appendAssumeCapacity(.{ .kind = .header, .text = line });
    }

    return out.toOwnedSlice(gpa);
}

/// The words of one line.
const Words = struct {
    /// Where each word ends.
    ends: [words_max]usize = undefined,
    /// The number of words.
    len: usize = 0,

    /// Cuts a line into names, runs of spaces, operators and other characters.
    /// The last word takes the rest of a line with too many.
    fn of(
        /// The line.
        text: []const u8,
    ) Words {
        var words: Words = .{};
        var at: usize = 0;
        while (at < text.len) {
            const class = classOf(text[at]);
            var end = at + 1;
            while (class != .other and end < text.len and classOf(text[end]) == class) end += 1;
            // A character of more than one byte stays whole.
            while (end < text.len and text[end] & 0xc0 == 0x80) end += 1;
            if (words.len == words_max - 1) end = text.len;
            words.ends[words.len] = end;
            words.len += 1;
            at = end;
        }

        return words;
    }

    /// Gives the word at `index` of the line `text`.
    fn get(
        /// The words.
        words: *const Words,
        /// The line of the words.
        text: []const u8,
        /// Less than `len`.
        index: usize,
    ) []const u8 {
        const start = if (index == 0) 0 else words.ends[index - 1];

        return text[start..words.ends[index]];
    }
};

/// The kind of a byte for `Words`.
const Class = enum { name, space, operator, other };

/// Gives the kind of a byte.
fn classOf(
    /// The byte.
    byte: u8,
) Class {
    if (std.ascii.isAlphanumeric(byte) or byte == '_') return .name;
    if (byte == ' ' or byte == '\t') return .space;
    if (std.mem.findScalar(u8, "<>=!+-*/%&|^~", byte) != null) return .operator;

    return .other;
}

/// The changed parts of a pair of lines.
///
/// ```zig
/// const changes: stdx.Io.Terminal.diff.Changes = stdx.Io.Terminal.diff.changedWords("a < b", "a <= b");
/// ```
pub const Changes = struct {
    /// The parts of the old line.
    old_ranges: [words_max]Range = undefined,
    /// The number of items of `old_ranges`.
    old_len: usize = 0,
    /// The parts of the new line.
    new_ranges: [words_max]Range = undefined,
    /// The number of items of `new_ranges`.
    new_len: usize = 0,

    /// Gives the changed parts of the old line.
    ///
    /// ```zig
    /// const ranges = changes.old(); // the parts of the old line to mark
    /// ```
    pub fn old(
        /// The changes.
        changes: *const Changes,
    ) []const Range {
        return changes.old_ranges[0..changes.old_len];
    }

    /// Gives the changed parts of the new line.
    ///
    /// ```zig
    /// const ranges = changes.new(); // the parts of the new line to mark
    /// ```
    pub fn new(
        /// The changes.
        changes: *const Changes,
    ) []const Range {
        return changes.new_ranges[0..changes.new_len];
    }
};

/// Adds a word to a list of ranges. It joins a range that it touches.
fn addRange(
    /// The list.
    ranges: *[words_max]Range,
    /// Its number of items.
    len: *usize,
    /// The words of the line.
    list: *const Words,
    /// The index of the word.
    index: usize,
) void {
    const start = if (index == 0) 0 else list.ends[index - 1];
    if (len.* > 0 and ranges[len.* - 1].end == start) {
        ranges[len.* - 1].end = list.ends[index];
        return;
    }
    ranges[len.*] = .{ .start = start, .end = list.ends[index] };
    len.* += 1;
}

/// Finds the words that changed between two lines. Lines with less than a third of
/// their words in common have no marked parts, because all of the line changed.
///
/// ```zig
/// const changes = stdx.Io.Terminal.diff.changedWords("if (a < b)", "if (a <= b)");
/// // changes.old() is the `<`, and changes.new() is the `<=`.
/// ```
///
/// Returns the changed parts of both lines.
pub fn changedWords(
    /// The old line.
    old: []const u8,
    /// The new line.
    new: []const u8,
) Changes {
    const a: Words = .of(old);
    const b: Words = .of(new);
    // The longest common part of the words from each pair of places.
    var common: [words_max + 1][words_max + 1]u8 = undefined;
    var i = a.len + 1;
    while (i > 0) {
        i -= 1;
        var j = b.len + 1;
        while (j > 0) {
            j -= 1;
            common[i][j] = if (i == a.len or j == b.len)
                0
            else if (std.mem.eql(u8, a.get(old, i), b.get(new, j)))
                common[i + 1][j + 1] + 1
            else
                @max(common[i + 1][j], common[i][j + 1]);
        }
    }
    var changes: Changes = .{};
    if (@as(usize, common[0][0]) * 3 < @max(a.len, b.len)) return changes;
    var x: usize = 0;
    var y: usize = 0;
    while (x < a.len or y < b.len) {
        if (x < a.len and y < b.len and std.mem.eql(u8, a.get(old, x), b.get(new, y))) {
            x += 1;
            y += 1;
        } else if (x < a.len and (y == b.len or common[x + 1][y] >= common[x][y + 1])) {
            addRange(&changes.old_ranges, &changes.old_len, &a, x);
            x += 1;
        } else {
            addRange(&changes.new_ranges, &changes.new_len, &b, y);
            y += 1;
        }
    }

    return changes;
}
