//! Where the `draw` functions write: a terminal, or a region of a screen.

const std = @import("std");
const Io = std.Io;
const terminal_module = @import("../terminal.zig");
const Region = @import("../screen/Region.zig");

const Style = terminal_module.Style;
const Position = terminal_module.Position;
const Error = terminal_module.StyleError;

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var target: std.Io.Terminal = undefined;
// docs:context var options: struct { at: ?stdx.Io.Terminal.Position } = undefined;

/// A target of `draw`, with the place of the next character in a region.
///
/// ```zig
/// var canvas: Canvas = .of(terminal);
/// try canvas.text("ready", .{});
/// try canvas.newline();
/// ```
pub const Canvas = union(enum) {
    /// Characters go to the writer, at the cursor of the terminal.
    terminal: Io.Terminal,
    /// Characters go into cells.
    region: Pane,

    /// A region and its cursor.
    ///
    /// ```zig
    /// const pane: Canvas.Pane = .{ .region = area };
    /// ```
    pub const Pane = struct {
        /// The cells that it can change.
        region: Region,
        /// The cell of the next character, from the corner of the region.
        cursor: Position = .{},
    };

    /// Makes a canvas. A type that is not a target is a compile error.
    ///
    /// ```zig
    /// var canvas: Canvas = .of(target);
    /// ```
    ///
    /// Returns the canvas, with its cursor at the top left of a region.
    pub fn of(
        /// A `std.Io.Terminal` or a `Region`.
        target: anytype,
    ) Canvas {
        const Target = @TypeOf(target);
        if (Target == Io.Terminal) return .{ .terminal = target };
        if (Target == Region) return .{ .region = .{ .region = target } };
        @compileError("draw into a std.Io.Terminal or a Region, not " ++ @typeName(Target));
    }

    /// Writes one line of text with a style. In a region, text that does not fit is
    /// lost.
    ///
    /// ```zig
    /// try canvas.text("ready", .{ .bold = true });
    /// ```
    ///
    /// Errors: those of `writeStyled`. A region has none.
    pub fn text(
        /// The canvas.
        canvas: *Canvas,
        /// UTF-8 with no new line.
        bytes: []const u8,
        /// How it looks.
        style: Style,
    ) Error!void {
        switch (canvas.*) {
            .terminal => |terminal| try terminal_module.writeStyled(terminal, style, bytes),
            .region => |*pane| pane.cursor.column = pane.region.printAt(pane.cursor, bytes, style),
        }
    }

    /// Writes `glyph` `count` times. A terminal gets many copies in one write.
    ///
    /// ```zig
    /// try canvas.repeat("─", 20, .{ .dim = true });
    /// ```
    ///
    /// Errors: those of `writeStyled`. A region has none.
    pub fn repeat(
        /// The canvas.
        canvas: *Canvas,
        /// Usually one character.
        glyph: []const u8,
        /// The number of copies.
        count: usize,
        /// How they look.
        style: Style,
    ) Error!void {
        var buffer: [128]u8 = undefined;
        // A buffer of copies needs one style code for many copies, not one for each.
        const fits = glyph.len > 0 and glyph.len <= buffer.len;
        const per_write = if (canvas.* == .terminal and fits) buffer.len / glyph.len else 0;
        if (per_write == 0) {
            for (0..count) |_| try canvas.text(glyph, style);
            return;
        }
        for (0..@min(per_write, count)) |copy| @memcpy(buffer[copy * glyph.len ..][0..glyph.len], glyph);

        var rest = count;
        while (rest > 0) {
            const copies = @min(per_write, rest);
            try canvas.text(buffer[0 .. copies * glyph.len], style);
            rest -= copies;
        }
    }

    /// Goes to the start of the next line. A terminal gets a new line byte.
    ///
    /// ```zig
    /// try canvas.newline();
    /// ```
    ///
    /// Errors: those of the writer.
    pub fn newline(
        /// The canvas.
        canvas: *Canvas,
    ) Io.Writer.Error!void {
        switch (canvas.*) {
            .terminal => |terminal| try terminal.writer.writeByte('\n'),
            .region => |*pane| pane.cursor = .{ .row = pane.cursor.row +| 1 },
        }
    }

    /// Tells if `moveTo` works. A terminal without escape codes cannot move.
    ///
    /// ```zig
    /// const at = if (canvas.canMove()) options.at else null;
    /// ```
    ///
    /// Returns `true` for a region, and for a terminal with escape codes.
    pub fn canMove(
        /// The canvas.
        canvas: *const Canvas,
    ) bool {
        return switch (canvas.*) {
            .terminal => |terminal| terminal.mode == .escape_codes,
            .region => true,
        };
    }

    /// Goes to a cell: of the screen for a terminal, and of the region for a region.
    /// It does nothing on a terminal without escape codes.
    ///
    /// ```zig
    /// try canvas.moveTo(.{ .row = 2 });
    /// ```
    ///
    /// Errors: those of the writer.
    pub fn moveTo(
        /// The canvas.
        canvas: *Canvas,
        /// The cell.
        position: Position,
    ) Io.Writer.Error!void {
        switch (canvas.*) {
            .terminal => |terminal| try terminal_module.moveCursor(terminal, position),
            .region => |*pane| pane.cursor = position,
        }
    }
};
