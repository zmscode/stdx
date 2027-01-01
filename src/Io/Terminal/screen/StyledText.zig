//! Text with more than one style, such as a diff or the coloured output of a
//! program. Give its `text` and `spans` to a `TextView`.
//!
//! ```zig
//! var log: stdx.Io.Terminal.StyledText = .{};
//! defer log.deinit(gpa);
//! try log.append(gpa, "error: ", .{ .bold = true });
//! try log.appendAnsi(gpa, output_of_a_program);
//! view.draw(area, log.text(), .{ .spans = log.spans.items });
//! ```

const std = @import("std");
const Allocator = std.mem.Allocator;
const terminal_module = @import("../terminal.zig");

const StyledText = @This();
const Style = terminal_module.Style;
const Colour = terminal_module.Colour;

/// A style for a part of a text.
pub const Span = struct {
    /// The first byte.
    start: usize,
    /// The byte after the last one.
    end: usize,
    /// How the part looks. A default colour keeps the colour of the view.
    style: Style,
};

/// The most bytes of the numbers of one escape code. A longer code is not read.
const parameters_max = 32;

/// The part of an escape code that `appendAnsi` is in.
const State = enum { text, escape, control, string, string_escape, charset };

/// The text, with no escape codes.
bytes: std.ArrayList(u8) = .empty,
/// The styled parts, in the order of the text. Text between them has no style.
spans: std.ArrayList(Span) = .empty,
/// The style that the codes of `appendAnsi` set last.
style: Style = .{},
state: State = .text,
parameters: [parameters_max]u8 = undefined,
parameters_len: usize = 0,
/// `true` while letters stand for the lines of a box or a tree.
line_drawing: bool = false,

/// Frees the text.
///
/// ```zig
/// defer log.deinit(gpa);
/// ```
pub fn deinit(
    /// The styled text.
    styled: *StyledText,
    /// The allocator of `append`.
    gpa: Allocator,
) void {
    styled.bytes.deinit(gpa);
    styled.spans.deinit(gpa);
    styled.* = undefined;
}

/// Removes all text and styles, and keeps the memory.
///
/// ```zig
/// log.clear();
/// ```
pub fn clear(
    /// The styled text.
    styled: *StyledText,
) void {
    styled.bytes.clearRetainingCapacity();
    styled.spans.clearRetainingCapacity();
    styled.style = .{};
    styled.state = .text;
    styled.line_drawing = false;
}

/// Gives all of the text, with no styles.
///
/// ```zig
/// const plain = log.text();
/// ```
///
/// Returns the bytes. They stay valid until the text changes.
pub fn text(
    /// The styled text.
    styled: *const StyledText,
) []const u8 {
    return styled.bytes.items;
}

/// Adds `part` with one style.
///
/// ```zig
/// try diff.append(gpa, "+ added\n", .{ .foreground = .{ .basic = .green } });
/// ```
///
/// Errors:
/// - `error.OutOfMemory`: the allocator had no memory.
pub fn append(
    /// The styled text.
    styled: *StyledText,
    /// Owns the text.
    gpa: Allocator,
    /// UTF-8 text. It is not read for escape codes.
    part: []const u8,
    /// How it looks.
    style: Style,
) Allocator.Error!void {
    if (part.len == 0) return;
    const start = styled.bytes.items.len;
    try styled.bytes.appendSlice(gpa, part);
    if (std.meta.eql(style, Style{})) return;
    if (styled.spans.items.len > 0) {
        const last = &styled.spans.items[styled.spans.items.len - 1];
        if (last.end == start and std.meta.eql(last.style, style)) {
            last.end += part.len;
            return;
        }
    }
    try styled.spans.append(gpa, .{ .start = start, .end = start + part.len, .style = style });
}

/// Adds the output of a program: its colour codes become styles, and its other
/// codes are removed. A part can end in the middle of a code.
///
/// ```zig
/// try log.appendAnsi(gpa, bytes);
/// ```
///
/// Errors:
/// - `error.OutOfMemory`: the allocator had no memory.
pub fn appendAnsi(
    /// The styled text.
    styled: *StyledText,
    /// Owns the text.
    gpa: Allocator,
    /// The bytes of the program.
    part: []const u8,
) Allocator.Error!void {
    var start: usize = 0;
    for (part, 0..) |byte, index| {
        if (styled.state == .text and isPlain(byte) and !styled.line_drawing) continue;
        try styled.append(gpa, part[start..index], styled.style);
        start = index + 1;
        try styled.take(gpa, byte);
    }
    if (start < part.len) try styled.append(gpa, part[start..], styled.style);
}

/// Removes the first `count` bytes, such as the old lines of a long log.
///
/// ```zig
/// log.removeStart(log.text().len / 2);
/// ```
pub fn removeStart(
    /// The styled text.
    styled: *StyledText,
    /// At most the length of the text.
    count: usize,
) void {
    styled.bytes.replaceRangeAssumeCapacity(0, count, "");
    var kept: usize = 0;
    for (styled.spans.items) |span| {
        if (span.end <= count) continue;
        styled.spans.items[kept] = .{ .start = span.start -| count, .end = span.end - count, .style = span.style };
        kept += 1;
    }
    styled.spans.shrinkRetainingCapacity(kept);
}

/// A byte of text, and not a control or the start of a code.
fn isPlain(byte: u8) bool {
    return byte >= ' ' or byte == '\n' or byte == '\t';
}

/// Reads one byte that `appendAnsi` cannot copy as it is.
fn take(styled: *StyledText, gpa: Allocator, byte: u8) Allocator.Error!void {
    switch (styled.state) {
        .text => {
            if (byte == 0x1b) styled.state = .escape;
            // Other control bytes, such as a carriage return, are removed.
            if (isPlain(byte)) try styled.append(gpa, lineDrawing(byte) orelse &.{byte}, styled.style);
        },
        .escape => styled.state = switch (byte) {
            '[' => .control,
            ']', 'P', 'X', '^', '_' => .string,
            '(' => .charset,
            // lint:allow switch_else: each other code has this one byte.
            else => .text,
        },
        .control => styled.takeControl(byte),
        .string => {
            if (byte == 0x07) styled.state = .text;
            if (byte == 0x1b) styled.state = .string_escape;
        },
        .string_escape => styled.state = if (byte == '\\') .text else .string,
        .charset => {
            styled.line_drawing = byte == '0';
            styled.state = .text;
        },
    }
    if (styled.state == .escape) styled.parameters_len = 0;
}

fn takeControl(styled: *StyledText, byte: u8) void {
    if (byte >= '@' and byte <= '~') {
        const is_whole = styled.parameters_len <= parameters_max;
        if (byte == 'm' and is_whole) applyStyle(&styled.style, styled.parameters[0..styled.parameters_len]);
        styled.state = .text;
        return;
    }
    if (styled.parameters_len < parameters_max) styled.parameters[styled.parameters_len] = byte;
    // One more than the room marks a code that is too long.
    styled.parameters_len = @min(styled.parameters_len + 1, parameters_max + 1);
}

/// The character that a letter stands for in the line drawing set.
fn lineDrawing(byte: u8) ?[]const u8 {
    const letters = "jklmnqtuvwx";
    const lines = [letters.len][]const u8{ "┘", "┐", "┌", "└", "┼", "─", "├", "┤", "┴", "┬", "│" };
    const index = std.mem.findScalar(u8, letters, byte) orelse return null;

    return lines[index];
}

/// Changes `style` as the numbers of an `ESC [ … m` code tell.
fn applyStyle(style: *Style, parameters: []const u8) void {
    var numbers = std.mem.splitScalar(u8, parameters, ';');
    while (numbers.next()) |part| {
        // A `:` joins the parts of one code, such as `4:3` for a curly underline.
        if (std.mem.findScalar(u8, part, ':') != null) {
            applyGroup(style, part);
            continue;
        }
        const number = std.fmt.parseInt(u8, part, 10) catch if (part.len == 0) 0 else continue;
        switch (number) {
            0 => style.* = .{},
            1 => style.bold = true,
            2 => style.dim = true,
            3 => style.italic = true,
            4 => setUnderline(style, .single),
            21 => setUnderline(style, .double),
            9 => style.strikethrough = true,
            22 => {
                style.bold = false;
                style.dim = false;
            },
            23 => style.italic = false,
            24 => style.underline = false,
            29 => style.strikethrough = false,
            30...37, 90...97 => style.foreground = basic(number % 10, number >= 90),
            40...47, 100...107 => style.background = basic(number % 10, number >= 100),
            38 => style.foreground = extended(&numbers) orelse style.foreground,
            48 => style.background = extended(&numbers) orelse style.background,
            58 => style.underline_colour = extended(&numbers) orelse style.underline_colour,
            59 => style.underline_colour = .default,
            39 => style.foreground = .default,
            49 => style.background = .default,
            // lint:allow switch_else: each other number changes nothing here.
            else => {},
        }
    }
}

fn setUnderline(style: *Style, shape: terminal_module.UnderlineStyle) void {
    style.underline = true;
    style.underline_style = shape;
}

/// Applies one code with `:` between its parts.
fn applyGroup(style: *Style, group: []const u8) void {
    var numbers = std.mem.splitScalar(u8, group, ':');
    const head = nextNumber(&numbers) orelse return;
    switch (head) {
        4 => switch (nextNumber(&numbers) orelse 1) {
            0 => style.underline = false,
            2 => setUnderline(style, .double),
            3 => setUnderline(style, .curly),
            4 => setUnderline(style, .dotted),
            5 => setUnderline(style, .dashed),
            // lint:allow switch_else: 1 and unknown shapes are a plain line.
            else => setUnderline(style, .single),
        },
        38 => style.foreground = extended(&numbers) orelse style.foreground,
        48 => style.background = extended(&numbers) orelse style.background,
        58 => style.underline_colour = extended(&numbers) orelse style.underline_colour,
        // lint:allow switch_else: each other code has no parts.
        else => {},
    }
}

fn basic(number: u8, is_bright: bool) Colour {
    return .{ .basic = @fromBackingInt(if (is_bright) number + 8 else number) };
}

/// Reads `5;n` or `2;r;g;b`, which follow 38 and 48.
fn extended(numbers: *std.mem.SplitIterator(u8, .scalar)) ?Colour {
    const kind = nextNumber(numbers) orelse return null;
    if (kind == 5) return .{ .indexed = nextNumber(numbers) orelse return null };
    if (kind != 2) return null;
    const r = nextNumber(numbers) orelse return null;
    const g = nextNumber(numbers) orelse return null;
    const b = nextNumber(numbers) orelse return null;

    return .{ .rgb = .{ .r = r, .g = g, .b = b } };
}

fn nextNumber(numbers: *std.mem.SplitIterator(u8, .scalar)) ?u8 {
    // The colon form of a colour has an empty part for the colour space.
    var part = numbers.next() orelse return null;
    if (part.len == 0) part = numbers.next() orelse return null;

    return std.fmt.parseInt(u8, part, 10) catch null;
}
