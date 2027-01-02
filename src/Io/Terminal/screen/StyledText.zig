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

// docs:context var output_of_a_program: []const u8 = undefined;
// docs:context var log: StyledText = undefined;
// docs:context var diff: StyledText = undefined;
// docs:context var view: stdx.Io.Terminal.TextView = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var bytes: []const u8 = undefined;

/// The type of this file: text with styles.
const StyledText = @This();
const Style = terminal_module.Style;
const Colour = terminal_module.Colour;

/// A style for a part of a text.
///
/// ```zig
/// // The first 5 bytes are bold.
/// const span: Span = .{ .start = 0, .end = 5, .style = .{ .bold = true } };
/// ```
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
const State = enum {
    /// Plain text.
    text,
    /// After the Escape byte.
    escape,
    /// In a code with more bytes after Escape, such as `ESC ) 0`.
    intermediate,
    /// In a code that starts with `ESC [`.
    control,
    /// In a code with a string, such as `ESC ]`.
    string,
    /// After an Escape byte in a string.
    string_escape,
    /// After `ESC (`, which selects a set of characters.
    charset,
};

/// The text, with no escape codes.
bytes: std.ArrayList(u8) = .empty,
/// The styled parts, in the order of the text. Text between them has no style.
spans: std.ArrayList(Span) = .empty,
/// The style that the codes of `appendAnsi` set last.
style: Style = .{},
/// The part of an escape code that `appendAnsi` is in.
state: State = .text,
/// The numbers of the code that `appendAnsi` reads.
parameters: [parameters_max]u8 = undefined,
/// The bytes in `parameters`. `parameters_max` + 1 for a code that is too long.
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
/// - `error.OutOfMemory`: the allocator had no memory. The text can then hold
///   `part` with no style.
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

/// Adds the output of a program. Its style codes become styles. It removes most
/// other codes, and each control byte below a space but new line and tab. A part
/// can end in the middle of a code. It also changes the line-drawing letters of
/// `ESC ( 0` to box characters.
///
/// A code with a byte between `ESC` and its last byte, such as `ESC ) B`, leaves
/// that last byte in the text. `ESC ( B` is the exception.
///
/// ```zig
/// try log.appendAnsi(gpa, bytes);
/// ```
///
/// Errors:
/// - `error.OutOfMemory`: the allocator had no memory. The text then holds the
///   start of `part`.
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

/// Removes the first `count` bytes, such as the old lines of a long log. It keeps
/// the style of the text that stays, and the memory. A `count` above the length
/// of the text stops the program in a safe build.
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

/// Tells if `byte` is text: a byte from a space up, a new line or a tab.
fn isPlain(
    /// The byte.
    byte: u8,
) bool {
    return byte >= ' ' or byte == '\n' or byte == '\t';
}

/// Reads one byte that `appendAnsi` cannot copy as it is.
///
/// Errors:
/// - `error.OutOfMemory`: the allocator had no memory.
fn take(
    /// The styled text.
    styled: *StyledText,
    /// Owns the text.
    gpa: Allocator,
    /// The byte.
    byte: u8,
) Allocator.Error!void {
    switch (styled.state) {
        .text => {
            if (byte == 0x1b) styled.state = .escape;
            // Other control bytes, such as a carriage return, are removed.
            if (isPlain(byte)) try styled.append(gpa, lineDrawing(byte) orelse &.{byte}, styled.style);
        },
        .escape => styled.state = switch (byte) {
            '[' => .control,
            // The first Escape was alone. This one starts a code.
            0x1b => .escape,
            ']', 'P', 'X', '^', '_' => .string,
            '(' => .charset,
            // Such as `ESC ) 0`, which has one more byte.
            ' '...'\'', ')'...'/' => .intermediate,
            // lint:allow switch_else: each other code has this one byte.
            else => .text,
        },
        .intermediate => {
            if (byte < ' ' or byte > '/') styled.state = .text;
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

/// Reads one byte of an `ESC [` code, and applies the code at its last byte.
fn takeControl(
    /// The styled text, in the `control` state.
    styled: *StyledText,
    /// The byte.
    byte: u8,
) void {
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

/// Gives the character that `byte` stands for in the line-drawing set, or `null`
/// when the set does not change it.
fn lineDrawing(
    /// The letter.
    byte: u8,
) ?[]const u8 {
    const letters = "jklmnqtuvwx";
    const lines = [letters.len][]const u8{ "┘", "┐", "┌", "└", "┼", "─", "├", "┤", "┴", "┬", "│" };
    const index = std.mem.findScalar(u8, letters, byte) orelse return null;

    return lines[index];
}

/// Changes `style` as the numbers of an `ESC [ … m` code tell.
fn applyStyle(
    /// The style to change.
    style: *Style,
    /// The text between `ESC [` and `m`.
    parameters: []const u8,
) void {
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

/// Turns on the underline with a shape.
fn setUnderline(
    /// The style to change.
    style: *Style,
    /// The shape of the line.
    shape: terminal_module.UnderlineStyle,
) void {
    style.underline = true;
    style.underline_style = shape;
}

/// Applies one code with `:` between its parts.
fn applyGroup(
    /// The style to change.
    style: *Style,
    /// The code, such as `4:3`.
    group: []const u8,
) void {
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
        38 => style.foreground = groupColour(group) orelse style.foreground,
        48 => style.background = groupColour(group) orelse style.background,
        58 => style.underline_colour = groupColour(group) orelse style.underline_colour,
        // lint:allow switch_else: each other code has no parts.
        else => {},
    }
}

/// Reads a colour with `:` between its parts, such as `38:2::255:0:0`.
///
/// Returns `null` when the parts make no colour.
fn groupColour(
    /// The whole group, which starts with 38, 48 or 58.
    group: []const u8,
) ?Colour {
    var numbers = std.mem.splitScalar(u8, group, ':');
    _ = numbers.next();
    // Six parts have a colour space before the red, which we do not use.
    if (std.mem.count(u8, group, ":") < 5) return extended(&numbers);
    if ((nextNumber(&numbers) orelse return null) != 2) return null;
    _ = numbers.next();
    const r = nextNumber(&numbers) orelse return null;
    const g = nextNumber(&numbers) orelse return null;
    const b = nextNumber(&numbers) orelse return null;

    return .{ .rgb = .{ .r = r, .g = g, .b = b } };
}

/// Gives one of the 16 basic colours.
fn basic(
    /// The number of the colour, from 0 to 7.
    number: u8,
    /// `true` for the bright colour.
    is_bright: bool,
) Colour {
    return .{ .basic = @fromBackingInt(if (is_bright) number + 8 else number) };
}

/// Reads `5;n` or `2;r;g;b`, which follow 38, 48 and 58. Gives `null` for another
/// kind, or for a number that is absent or above 255.
fn extended(
    /// The numbers after 38, 48 or 58. It takes those that it reads.
    numbers: *std.mem.SplitIterator(u8, .scalar),
) ?Colour {
    const kind = nextNumber(numbers) orelse return null;
    if (kind == 5) return .{ .indexed = nextNumber(numbers) orelse return null };
    if (kind != 2) return null;
    const r = nextNumber(numbers) orelse return null;
    const g = nextNumber(numbers) orelse return null;
    const b = nextNumber(numbers) orelse return null;

    return .{ .rgb = .{ .r = r, .g = g, .b = b } };
}

/// Gives the next number of `numbers`, or `null` when there is none or it is above
/// 255. It skips one empty part.
fn nextNumber(
    /// The parts of a code. It takes those that it reads.
    numbers: *std.mem.SplitIterator(u8, .scalar),
) ?u8 {
    // The colon form of a colour has an empty part for the colour space.
    var part = numbers.next() orelse return null;
    if (part.len == 0) part = numbers.next() orelse return null;

    return std.fmt.parseInt(u8, part, 10) catch null;
}
