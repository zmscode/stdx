//! The `viewBox`, the lengths, the `points` and the `style` of SVG.

const std = @import("std");
const Io = std.Io;
const syntax = @import("../../syntax/syntax.zig");
const geometry = @import("../../math/geometry.zig");
const number = @import("number.zig");
const Point = @import("path.zig").Point;

// docs:context const box: stdx.grammars.svg.ViewBox = .{ .x = 0, .y = 0, .width = 1, .height = 1 };
// docs:context var out: *std.Io.Writer = undefined;
// docs:context const view_width: f32 = 100;
// docs:context const value: []const u8 = "0 0";
// docs:context const add = struct { fn call(_: anytype) !void {} }.call;
// docs:context const apply = struct { fn call(_: anytype) !void {} }.call;

/// A rectangle of SVG. Its `y` goes down.
pub const Rect = geometry.Geometry(f32, .{}).Rect;

/// The `viewBox` attribute: the rectangle of the drawing that fills the view.
///
/// ```zig
/// const box: stdx.grammars.svg.ViewBox = try .parse("0 0 24 24");
/// ```
pub const ViewBox = struct {
    /// The left edge.
    x: f32 = 0,
    /// The top edge.
    y: f32 = 0,
    /// The width, which is not negative.
    width: f32,
    /// The height, which is not negative.
    height: f32,

    /// Reads four numbers.
    ///
    /// ```zig
    /// const box: stdx.grammars.svg.ViewBox = try .parse("0,0,10,5");
    /// ```
    ///
    /// Returns the box.
    ///
    /// Errors:
    /// - `error.InvalidViewBox`: not four numbers, or a negative size.
    pub fn parse(
        /// The text.
        text: []const u8,
    ) error{
        /// The text is not four numbers with sizes that are not negative.
        InvalidViewBox,
    }!ViewBox {
        var cursor: syntax.Cursor = .{ .text = text };
        var parts: [4]f32 = undefined;
        number.skipBlanks(&cursor);
        for (&parts, 0..) |*part, index| {
            if (index > 0) _ = number.skipComma(&cursor);
            part.* = number.take(&cursor) catch return error.InvalidViewBox;
        }
        number.skipBlanks(&cursor);
        if (!cursor.isAtEnd() or parts[2] < 0 or parts[3] < 0) return error.InvalidViewBox;

        return .{ .x = parts[0], .y = parts[1], .width = parts[2], .height = parts[3] };
    }

    /// Gives the box as a rectangle.
    ///
    /// ```zig
    /// const middle = box.rect().centre();
    /// ```
    ///
    /// Returns the rectangle.
    pub fn rect(
        /// The box. Its sizes are not negative.
        box: ViewBox,
    ) Rect {
        return .init(box.x, box.y, box.width, box.height);
    }

    /// Writes the four numbers.
    ///
    /// ```zig
    /// try out.print("{f}", .{box}); // 0 0 24 24
    /// ```
    ///
    /// Errors:
    /// - `error.WriteFailed`: `writer` refused.
    pub fn format(
        /// The box. Its numbers are finite.
        box: ViewBox,
        /// Gets the text.
        writer: *Io.Writer,
    ) Io.Writer.Error!void {
        try writer.print("{d} {d} {d} {d}", .{ box.x, box.y, box.width, box.height });
    }
};

/// The unit of a length.
///
/// ```zig
/// const width: stdx.grammars.svg.Length = try .parse("10mm");
/// const unit: stdx.grammars.svg.Unit = width.unit;
/// if (unit == .percent) std.log.info("the size depends on the parent", .{});
/// ```
pub const Unit = enum {
    /// No unit: a unit of the drawing.
    none,
    /// A pixel.
    px,
    /// A point: 1/72 of an inch.
    pt,
    /// A pica: 12 points.
    pc,
    /// A millimetre.
    mm,
    /// A centimetre.
    cm,
    /// An inch: 96 pixels.
    in,
    /// The size of the font.
    em,
    /// The height of the letter `x` of the font.
    ex,
    /// A part of 100 of another length.
    percent,
};

/// A number with a unit, such as a `width`.
///
/// ```zig
/// const width: stdx.grammars.svg.Length = try .parse("10mm");
/// ```
pub const Length = struct {
    /// The number.
    value: f32,
    /// Its unit.
    unit: Unit = .none,

    /// Reads a number and then its unit, with no space between them.
    ///
    /// ```zig
    /// const half: stdx.grammars.svg.Length = try .parse("50%");
    /// ```
    ///
    /// Returns the length.
    ///
    /// Errors:
    /// - `error.InvalidLength`: no number, or a unit that SVG does not have.
    pub fn parse(
        /// The text. It can have blanks at its ends.
        text: []const u8,
    ) error{
        /// The text is not a number with a unit of SVG.
        InvalidLength,
    }!Length {
        var cursor: syntax.Cursor = .{ .text = std.mem.trim(u8, text, " \t\r\n\x0c") };
        const value = number.take(&cursor) catch return error.InvalidLength;
        const suffix = cursor.rest();
        if (suffix.len == 0) return .{ .value = value };
        if (std.mem.eql(u8, suffix, "%")) return .{ .value = value, .unit = .percent };
        const unit = std.meta.stringToEnum(Unit, suffix) orelse return error.InvalidLength;
        if (unit == .none or unit == .percent) return error.InvalidLength;

        return .{ .value = value, .unit = unit };
    }

    /// Gives the length in pixels, by the 96 pixels of an inch.
    ///
    /// ```zig
    /// const width = length.pixels() orelse view_width;
    /// ```
    ///
    /// Returns `null` for `em`, `ex` and `%`, which depend on other values.
    pub fn pixels(
        /// The length.
        length: Length,
    ) ?f32 {
        const factor: f32 = switch (length.unit) {
            .none, .px => 1,
            .pt => 96.0 / 72.0,
            .pc => 16,
            .mm => 96.0 / 25.4,
            .cm => 96.0 / 2.54,
            .in => 96,
            .em, .ex, .percent => return null,
        };
        return length.value * factor;
    }

    /// Writes the number and its unit.
    ///
    /// ```zig
    /// try out.print("{f}", .{length}); // 10mm
    /// ```
    ///
    /// Errors:
    /// - `error.WriteFailed`: `writer` refused.
    pub fn format(
        /// The length. Its number is finite.
        length: Length,
        /// Gets the text.
        writer: *Io.Writer,
    ) Io.Writer.Error!void {
        const suffix = switch (length.unit) {
            .none => "",
            .percent => "%",
            .px, .pt, .pc, .mm, .cm, .in, .em, .ex => @tagName(length.unit),
        };
        try writer.print("{d}{s}", .{ length.value, suffix });
    }
};

/// Why a list of points cannot be read on.
pub const PointsError = error{
    /// A wrong number, or an `x` with no `y`.
    InvalidPoints,
};

/// The `points` attribute, one point at a time.
///
/// ```zig
/// var points: stdx.grammars.svg.Points = .init("0,0 10,0 5,8");
/// while (try points.next()) |point| try add(point);
/// ```
pub const Points = struct {
    /// The text and the place of the next byte.
    cursor: syntax.Cursor,

    /// Starts at the first point.
    ///
    /// ```zig
    /// var points: stdx.grammars.svg.Points = .init(value);
    /// ```
    ///
    /// Returns the reader.
    pub fn init(
        /// The value of `points`, decoded. The caller keeps it.
        text: []const u8,
    ) Points {
        return .{ .cursor = .{ .text = text } };
    }

    /// Reads the next point.
    ///
    /// ```zig
    /// const first = try points.next();
    /// ```
    ///
    /// Returns it, or `null` at the end.
    ///
    /// Errors: those of `PointsError`. The points before it are valid.
    pub fn next(
        /// The reader.
        points: *Points,
    ) PointsError!?Point {
        const cursor = &points.cursor;
        const has_comma = cursor.index > 0 and number.skipComma(cursor);
        number.skipBlanks(cursor);
        if (cursor.isAtEnd()) return if (has_comma) error.InvalidPoints else null;

        const x = number.take(cursor) catch return error.InvalidPoints;
        _ = number.skipComma(cursor);
        const y = number.take(cursor) catch return error.InvalidPoints;

        return .{ .x = x, .y = y };
    }
};

/// One `name: value` pair of a `style` attribute.
///
/// ```zig
/// var style: stdx.grammars.svg.Style = .init("fill: red !important");
/// const found: ?stdx.grammars.svg.Declaration = style.next();
/// if (found) |declaration| std.log.info("{s}={s}", .{ declaration.name, declaration.value });
/// ```
pub const Declaration = struct {
    /// The name of the property.
    name: []const u8,
    /// Its value, with no blanks or comments at its ends and no `!important`.
    value: []const u8,
    /// `true` for a value with `!important`, which a later value does not replace.
    is_important: bool = false,
};

/// The declarations of a `style` attribute. It skips a part with no `:`, with no
/// name or with no value, as a browser does. A comment at an end of a name or a
/// value is not part of it.
///
/// ```zig
/// var style: stdx.grammars.svg.Style = .init("fill: red; stroke-width: 2");
/// while (style.next()) |declaration| try apply(declaration);
/// ```
pub const Style = struct {
    /// The text that is not read.
    rest: []const u8,

    /// Starts at the first declaration.
    ///
    /// ```zig
    /// var style: stdx.grammars.svg.Style = .init(value);
    /// ```
    ///
    /// Returns the reader.
    pub fn init(
        /// The value of `style`, decoded. The caller keeps it.
        text: []const u8,
    ) Style {
        return .{ .rest = text };
    }

    /// Reads the next declaration.
    ///
    /// ```zig
    /// const first = style.next();
    /// ```
    ///
    /// Returns it, or `null` at the end.
    pub fn next(
        /// The reader.
        style: *Style,
    ) ?Declaration {
        // Each turn takes one part of the text.
        while (style.rest.len > 0) {
            const end = findMark(style.rest, ';');
            const part = style.rest[0..end];
            style.rest = style.rest[@min(end + 1, style.rest.len)..];

            const colon = findMark(part, ':');
            if (colon == part.len) continue;
            const name = significant(part[0..colon]);
            var declaration: Declaration = .{ .name = name, .value = significant(part[colon + 1 ..]) };
            if (withoutImportant(declaration.value)) |value| {
                declaration.value = value;
                declaration.is_important = true;
            }
            if (name.len == 0 or declaration.value.len == 0) continue;

            return declaration;
        }
        return null;
    }
};

/// What a piece of CSS is. The declarations of a `style` end at a `;` that is not
/// in a comment, a string or brackets, so the reader takes it piece by piece.
const Piece = enum { space, text, open, close };

/// The pieces of CSS. A comment or a string with no end takes the rest.
const Css = syntax.Lexer(Piece, enum { main }, &.{
    .{ .mode = .main, .match = .{ .run = .{ .first = css_blanks, .rest = css_blanks } }, .kind = .space },
    .{ .mode = .main, .match = .{ .delimited = .{ .open = "/*", .close = "*/", .is_open_ended = true } }, .kind = .space },
    .{ .mode = .main, .match = .{ .delimited = .{ .open = "\"", .close = "\"", .escape = '\\', .is_open_ended = true } }, .kind = .text },
    .{ .mode = .main, .match = .{ .delimited = .{ .open = "'", .close = "'", .escape = '\\', .is_open_ended = true } }, .kind = .text },
    .{ .mode = .main, .match = .{ .scan = escapeLength }, .kind = .text },
    .{ .mode = .main, .match = .{ .literal = "(" }, .kind = .open },
    .{ .mode = .main, .match = .{ .literal = ")" }, .kind = .close },
    // A `/` that starts no comment, and the marks of a declaration, one at a time.
    .{ .mode = .main, .match = .{ .run = .{ .first = css_marks, .rest = .init("") } }, .kind = .text },
    .{ .mode = .main, .match = .{ .run = .{ .first = css_plain, .rest = css_plain } }, .kind = .text },
});

/// The blanks of CSS.
const css_blanks: syntax.ByteSet = .init(" \t\r\n\x0c");

/// The bytes that are a piece of their own.
const css_marks: syntax.ByteSet = .init("/:;");

/// The bytes that stand for themselves.
const css_plain: syntax.ByteSet = .complement(css_blanks.join(css_marks).join(.init("\"'\\()")));

/// Takes a `\` and the byte after it.
fn escapeLength(
    /// The text that is not read.
    text: []const u8,
) ?usize {
    if (text[0] != '\\') return null;

    return @min(2, text.len);
}

/// Takes the piece that starts a text.
///
/// Returns its kind and length.
fn pieceAt(
    /// The text, which is not empty.
    text: []const u8,
) Css.Found {
    // Each byte starts a piece, and an open mark is no error.
    return Css.match(.main, text) catch unreachable;
}

/// Gives the text without the blanks and comments at its ends.
fn significant(
    /// A name or a value.
    text: []const u8,
) []const u8 {
    var start: ?usize = null;
    var end: usize = 0;
    var index: usize = 0;
    // Each turn takes one piece.
    while (index < text.len) {
        const piece = pieceAt(text[index..]);
        if (piece.kind.? != .space) {
            if (start == null) start = index;
            end = index + piece.len;
        }
        index += piece.len;
    }
    return text[start orelse return "" .. end];
}

/// Gives the value without its `!important`, or `null` when it has none.
fn withoutImportant(
    /// A value with no blanks at its ends.
    value: []const u8,
) ?[]const u8 {
    const word = "important";
    if (!std.ascii.endsWithIgnoreCase(value, word)) return null;
    const head = significant(value[0 .. value.len - word.len]);
    if (!std.mem.endsWith(u8, head, "!")) return null;

    return significant(head[0 .. head.len - 1]);
}

/// Gives the index of the first `mark` that is not in quotes, in a comment or in
/// parentheses, or else the length of the text.
fn findMark(
    /// The declarations, or one of them.
    text: []const u8,
    /// The byte to find.
    comptime mark: u8,
) usize {
    var depth: usize = 0;
    var index: usize = 0;
    // Each turn takes one piece.
    while (index < text.len) {
        const piece = pieceAt(text[index..]);
        switch (piece.kind.?) {
            .open => depth += 1,
            .close => depth -|= 1,
            .text => if (depth == 0 and text[index] == mark) return index,
            .space => {},
        }
        index += piece.len;
    }
    return text.len;
}
