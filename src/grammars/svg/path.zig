//! Path data: the `d` attribute of SVG, one command at a time.

const std = @import("std");
const Io = std.Io;
const syntax = @import("../../syntax/syntax.zig");
const geometry = @import("../../math/geometry.zig");
const number = @import("number.zig");

// docs:context var out: *std.Io.Writer = undefined;
// docs:context const command: stdx.grammars.svg.Command = .{ .vertical_to = 1 };
// docs:context const step: stdx.grammars.svg.Step = .{ .command = .{ .vertical_to = 1 } };
// docs:context const d: []const u8 = "M0 0";
// docs:context var path: stdx.grammars.svg.PathData = undefined;
// docs:context var count: usize = 0;
// docs:context const draw = struct { fn call(_: anytype) !void {} }.call;

/// A point of SVG. Its `y` goes down.
pub const Point = geometry.Geometry(f32, .{}).Point;

/// A curve with two control points.
///
/// ```zig
/// const curve: stdx.grammars.svg.Cubic = .{
///     .first = .{ .x = 0, .y = 5 },
///     .second = .{ .x = 5, .y = 5 },
///     .to = .{ .x = 5, .y = 0 },
/// };
/// try out.print("{f}", .{stdx.grammars.svg.Command{ .cubic_to = curve }});
/// ```
pub const Cubic = struct {
    /// The control point of the start.
    first: Point,
    /// The control point of the end.
    second: Point,
    /// Where the curve ends.
    to: Point,
};

/// A curve whose first control point mirrors that of the curve before it.
///
/// ```zig
/// // The first control point mirrors the one of the last curve.
/// const curve: stdx.grammars.svg.SmoothCubic = .{ .second = .{ .x = 5, .y = 5 }, .to = .{ .x = 10, .y = 0 } };
/// try out.print("{f}", .{stdx.grammars.svg.Command{ .smooth_cubic_to = curve }});
/// ```
pub const SmoothCubic = struct {
    /// The control point of the end.
    second: Point,
    /// Where the curve ends.
    to: Point,
};

/// A curve with one control point.
///
/// ```zig
/// const curve: stdx.grammars.svg.Quadratic = .{ .control = .{ .x = 5, .y = 10 }, .to = .{ .x = 10, .y = 0 } };
/// try out.print("{f}", .{stdx.grammars.svg.Command{ .quadratic_to = curve }});
/// ```
pub const Quadratic = struct {
    /// The control point.
    control: Point,
    /// Where the curve ends.
    to: Point,
};

/// A part of an ellipse.
///
/// ```zig
/// // A half circle with a radius of 5.
/// const arc: stdx.grammars.svg.Arc = .{ .rx = 5, .ry = 5, .sweep = true, .to = .{ .x = 10, .y = 0 } };
/// try out.print("{f}", .{stdx.grammars.svg.Command{ .arc_to = arc }});
/// ```
pub const Arc = struct {
    /// The horizontal radius.
    rx: f32,
    /// The vertical radius.
    ry: f32,
    /// The turn of the ellipse, in degrees.
    rotation: f32 = 0,
    /// Takes the longer way round.
    large_arc: bool = false,
    /// Goes in the direction of positive angles.
    sweep: bool = false,
    /// Where the arc ends.
    to: Point,
};

/// One command of path data. Its points are absolute, or relative to the current
/// point, as `Step.is_relative` says.
///
/// ```zig
/// const line: stdx.grammars.svg.Command = .{ .line_to = .{ .x = 10, .y = 5 } };
/// try out.print("{f}", .{line}); // L 10 5
/// ```
pub const Command = union(enum) {
    /// `M`: starts a part of the path.
    move_to: Point,
    /// `L`: a straight line.
    line_to: Point,
    /// `H`: a horizontal line to an `x`.
    horizontal_to: f32,
    /// `V`: a vertical line to a `y`.
    vertical_to: f32,
    /// `C`: a cubic curve.
    cubic_to: Cubic,
    /// `S`: a smooth cubic curve.
    smooth_cubic_to: SmoothCubic,
    /// `Q`: a quadratic curve.
    quadratic_to: Quadratic,
    /// `T`: a smooth quadratic curve.
    smooth_quadratic_to: Point,
    /// `A`: an arc.
    arc_to: Arc,
    /// `Z`: closes the current part.
    close,

    /// Gives the capital letter of the command.
    ///
    /// ```zig
    /// const letter = command.letter(); // 'L'
    /// ```
    ///
    /// Returns the letter.
    pub fn letter(
        /// The command.
        command: Command,
    ) u8 {
        return switch (command) {
            .move_to => 'M',
            .line_to => 'L',
            .horizontal_to => 'H',
            .vertical_to => 'V',
            .cubic_to => 'C',
            .smooth_cubic_to => 'S',
            .quadratic_to => 'Q',
            .smooth_quadratic_to => 'T',
            .arc_to => 'A',
            .close => 'Z',
        };
    }

    /// Writes the command with its capital letter, for absolute points.
    ///
    /// ```zig
    /// try out.print("{f}", .{command});
    /// ```
    ///
    /// Errors:
    /// - `error.WriteFailed`: `writer` refused.
    pub fn format(
        /// The command. Its numbers are finite.
        command: Command,
        /// Gets the text.
        writer: *Io.Writer,
    ) Io.Writer.Error!void {
        try (Step{ .command = command, .is_relative = false }).format(writer);
    }
};

/// A command as the path data has it.
///
/// ```zig
/// // A relative step moves from the current point.
/// const right: stdx.grammars.svg.Step = .{ .command = .{ .horizontal_to = 4 }, .is_relative = true };
/// try out.print("{f}", .{right}); // h 4
/// ```
pub const Step = struct {
    /// The command and its numbers.
    command: Command,
    /// `true` for a small letter: the points are offsets from the current point.
    is_relative: bool = false,

    /// Writes the step, with a space between the numbers.
    ///
    /// ```zig
    /// try out.print("{f}", .{step}); // l 1 -2
    /// ```
    ///
    /// Errors:
    /// - `error.WriteFailed`: `writer` refused.
    pub fn format(
        /// The step. Its numbers are finite.
        step: Step,
        /// Gets the text.
        writer: *Io.Writer,
    ) Io.Writer.Error!void {
        const letter = step.command.letter();
        try writer.writeByte(if (step.is_relative) std.ascii.toLower(letter) else letter);
        switch (step.command) {
            .move_to, .line_to, .smooth_quadratic_to => |to| try writer.print(" {d} {d}", .{ to.x, to.y }),
            .horizontal_to, .vertical_to => |value| try writer.print(" {d}", .{value}),
            .cubic_to => |curve| try writer.print(" {d} {d} {d} {d} {d} {d}", .{
                curve.first.x, curve.first.y, curve.second.x, curve.second.y, curve.to.x, curve.to.y,
            }),
            .smooth_cubic_to => |curve| try writer.print(" {d} {d} {d} {d}", .{
                curve.second.x, curve.second.y, curve.to.x, curve.to.y,
            }),
            .quadratic_to => |curve| try writer.print(" {d} {d} {d} {d}", .{
                curve.control.x, curve.control.y, curve.to.x, curve.to.y,
            }),
            .arc_to => |arc| try writer.print(" {d} {d} {d} {d} {d} {d} {d}", .{
                arc.rx,                  arc.ry,   arc.rotation, @intFromBool(arc.large_arc),
                @intFromBool(arc.sweep), arc.to.x, arc.to.y,
            }),
            .close => {},
        }
    }
};

/// Why path data cannot be read on.
pub const PathError = error{
    /// A letter that is no command, a wrong number or flag, or data that does not
    /// start with a move.
    InvalidPath,
};

/// Reads path data, one command at a time. It does not allocate.
///
/// ```zig
/// var path: stdx.grammars.svg.PathData = .init("M0 0L10,5z");
/// while (try path.next()) |step| try draw(step);
/// ```
pub const PathData = struct {
    /// The data and the place of the next byte. After an error, the wrong byte.
    cursor: syntax.Cursor,
    /// The letter that more numbers repeat, or 0.
    repeat: u8 = 0,
    /// `true` after the first command.
    is_started: bool = false,
    /// `true` when a comma follows the last command, so that numbers must come.
    has_comma: bool = false,

    /// Starts at the first command.
    ///
    /// ```zig
    /// var path: stdx.grammars.svg.PathData = .init(d);
    /// ```
    ///
    /// Returns the reader.
    pub fn init(
        /// The value of `d`, decoded. The caller keeps it.
        text: []const u8,
    ) PathData {
        return .{ .cursor = .{ .text = text } };
    }

    /// Reads the next command. A number after a command repeats it, and after a
    /// move it is a line.
    ///
    /// ```zig
    /// while (try path.next()) |_| count += 1;
    /// ```
    ///
    /// Returns the command, or `null` at the end.
    ///
    /// Errors:
    /// - `error.InvalidPath`. The commands before it are valid, as SVG says. Do
    ///   not call it again.
    pub fn next(
        /// The reader.
        path: *PathData,
    ) PathError!?Step {
        const cursor = &path.cursor;
        number.skipBlanks(cursor);
        var letter = cursor.peek() orelse {
            if (path.has_comma) return error.InvalidPath;
            return null;
        };
        if (std.ascii.isAlphabetic(letter)) {
            if (path.has_comma) return error.InvalidPath;
            if (!path.is_started and std.ascii.toUpper(letter) != 'M') return error.InvalidPath;
            // The cursor stays at a letter that is no command.
            if (std.mem.findScalar(u8, "MLHVCSQTAZ", std.ascii.toUpper(letter)) == null) {
                return error.InvalidPath;
            }
            cursor.index += 1;
            number.skipBlanks(cursor);
        } else {
            letter = path.repeat;
            if (letter == 0 or !number.startsNumber(cursor.*)) return error.InvalidPath;
        }

        const is_relative = std.ascii.isLower(letter);
        const command = try path.readCommand(std.ascii.toUpper(letter));
        path.is_started = true;
        path.repeat = switch (command) {
            .move_to => if (is_relative) 'l' else 'L',
            .close => 0,
            .line_to, .horizontal_to, .vertical_to, .cubic_to, .smooth_cubic_to, .quadratic_to, .smooth_quadratic_to, .arc_to => letter,
        };
        path.has_comma = command != .close and number.skipComma(cursor);

        return .{ .command = command, .is_relative = is_relative };
    }

    /// Reads the numbers of a command.
    fn readCommand(
        /// The reader, at the first number.
        path: *PathData,
        /// The capital letter.
        letter: u8,
    ) PathError!Command {
        return switch (letter) {
            'M' => .{ .move_to = try path.readPoint(true) },
            'L' => .{ .line_to = try path.readPoint(true) },
            'H' => .{ .horizontal_to = try path.readNumber(true) },
            'V' => .{ .vertical_to = try path.readNumber(true) },
            'C' => .{ .cubic_to = .{
                .first = try path.readPoint(true),
                .second = try path.readPoint(false),
                .to = try path.readPoint(false),
            } },
            'S' => .{ .smooth_cubic_to = .{ .second = try path.readPoint(true), .to = try path.readPoint(false) } },
            'Q' => .{ .quadratic_to = .{ .control = try path.readPoint(true), .to = try path.readPoint(false) } },
            'T' => .{ .smooth_quadratic_to = try path.readPoint(true) },
            'A' => .{ .arc_to = .{
                .rx = try path.readNumber(true),
                .ry = try path.readNumber(false),
                .rotation = try path.readNumber(false),
                .large_arc = try path.readFlag(),
                .sweep = try path.readFlag(),
                .to = try path.readPoint(false),
            } },
            'Z' => .close,
            // lint:allow switch_else: `next` refuses each other letter.
            else => unreachable,
        };
    }

    /// Reads one number of a command.
    fn readNumber(
        /// The reader.
        path: *PathData,
        /// `true` for the first number, which has no comma before it.
        is_first: bool,
    ) PathError!f32 {
        if (!is_first) _ = number.skipComma(&path.cursor);

        return number.take(&path.cursor) catch error.InvalidPath;
    }

    /// Reads an `x` and a `y`.
    fn readPoint(
        /// The reader.
        path: *PathData,
        /// `true` for the first point of a command.
        is_first: bool,
    ) PathError!Point {
        const x = try path.readNumber(is_first);

        return .{ .x = x, .y = try path.readNumber(false) };
    }

    /// Reads a flag of an arc: one `0` or `1`, which needs nothing after it.
    fn readFlag(
        /// The reader.
        path: *PathData,
    ) PathError!bool {
        _ = number.skipComma(&path.cursor);
        if (path.cursor.eat('0')) return false;
        if (path.cursor.eat('1')) return true;

        return error.InvalidPath;
    }
};
