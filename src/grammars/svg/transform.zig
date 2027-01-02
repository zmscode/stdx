//! The `transform` attribute of SVG: a list of functions that move, scale and turn.

const std = @import("std");
const Io = std.Io;
const syntax = @import("../../syntax/syntax.zig");
const linear = @import("../../math/linear.zig");
const number = @import("number.zig");

// docs:context const x: f32 = 1;
// docs:context const y: f32 = 2;
// docs:context var out: *std.Io.Writer = undefined;
// docs:context const value: []const u8 = "scale(2)";
// docs:context var list: stdx.grammars.svg.Transforms = undefined;
// docs:context const apply = struct { fn call(_: anytype) !void {} }.call;

/// A transform as a matrix of 3 by 3, for points with a third part of 1.
pub const Matrix = linear.Matrix(f32, 3, 3);

/// Why a `transform` cannot be read.
pub const TransformError = error{
    /// A function that SVG does not have, a wrong number of arguments, or a wrong
    /// byte.
    InvalidTransform,
};

/// A move of the origin.
///
/// ```zig
/// const move: stdx.grammars.svg.Transform = .{ .translate = stdx.grammars.svg.Translate{ .x = 10 } };
/// try out.print("{f}", .{move});
/// ```
pub const Translate = struct {
    /// The horizontal move.
    x: f32,
    /// The vertical move.
    y: f32 = 0,
};

/// A change of size.
///
/// ```zig
/// // Twice as wide, with the same height.
/// const wide: stdx.grammars.svg.Transform = .{ .scale = stdx.grammars.svg.Scale{ .x = 2, .y = 1 } };
/// try out.print("{f}", .{wide});
/// ```
pub const Scale = struct {
    /// The horizontal factor.
    x: f32,
    /// The vertical factor.
    y: f32,
};

/// A turn round a point.
///
/// ```zig
/// // A quarter turn about the centre of a 24 by 24 image.
/// const turn: stdx.grammars.svg.Transform = .{ .rotate = stdx.grammars.svg.Rotate{ .degrees = 90, .cx = 12, .cy = 12 } };
/// try out.print("{f}", .{turn});
/// ```
pub const Rotate = struct {
    /// The angle. A positive angle turns the `x` axis towards the `y` axis.
    degrees: f32,
    /// The `x` of the point that does not move.
    cx: f32 = 0,
    /// The `y` of that point.
    cy: f32 = 0,
};

/// One function of a `transform`.
///
/// ```zig
/// const turn: stdx.grammars.svg.Transform = try .parse("rotate(90)");
/// ```
pub const Transform = union(enum) {
    /// `matrix(a b c d e f)`.
    matrix: [6]f32,
    /// `translate(x y)`.
    translate: Translate,
    /// `scale(x y)`.
    scale: Scale,
    /// `rotate(angle cx cy)`.
    rotate: Rotate,
    /// `skewX(angle)`, in degrees.
    skew_x: f32,
    /// `skewY(angle)`, in degrees.
    skew_y: f32,

    /// Reads exactly one function.
    ///
    /// ```zig
    /// const move: stdx.grammars.svg.Transform = try .parse("translate(1, 2)");
    /// ```
    ///
    /// Returns the function.
    ///
    /// Errors: those of `TransformError`.
    pub fn parse(
        /// The text.
        text: []const u8,
    ) TransformError!Transform {
        var list: Transforms = .init(text);
        const first = try list.next() orelse return error.InvalidTransform;
        if (try list.next() != null) return error.InvalidTransform;

        return first;
    }

    /// Gives the matrix of the function.
    ///
    /// ```zig
    /// const moved = transform.toMatrix().apply(.{ x, y, 1 });
    /// ```
    ///
    /// Returns the matrix.
    pub fn toMatrix(
        /// The function.
        transform: Transform,
    ) Matrix {
        return switch (transform) {
            .matrix => |m| of(m),
            .translate => |move| of(.{ 1, 0, 0, 1, move.x, move.y }),
            .scale => |scale| of(.{ scale.x, 0, 0, scale.y, 0, 0 }),
            .rotate => |turn| rotation(turn),
            .skew_x => |angle| of(.{ 1, 0, @tan(std.math.degreesToRadians(angle)), 1, 0, 0 }),
            .skew_y => |angle| of(.{ 1, @tan(std.math.degreesToRadians(angle)), 0, 1, 0, 0 }),
        };
    }

    /// Writes the function as SVG reads it.
    ///
    /// ```zig
    /// try out.print("{f}", .{transform}); // translate(1 2)
    /// ```
    ///
    /// Errors:
    /// - `error.WriteFailed`: `writer` refused.
    pub fn format(
        /// The function. Its numbers are finite.
        transform: Transform,
        /// Gets the text.
        writer: *Io.Writer,
    ) Io.Writer.Error!void {
        switch (transform) {
            .matrix => |m| try writer.print("matrix({d} {d} {d} {d} {d} {d})", .{ m[0], m[1], m[2], m[3], m[4], m[5] }),
            .translate => |move| try writer.print("translate({d} {d})", .{ move.x, move.y }),
            .scale => |scale| try writer.print("scale({d} {d})", .{ scale.x, scale.y }),
            .rotate => |turn| try writer.print("rotate({d} {d} {d})", .{ turn.degrees, turn.cx, turn.cy }),
            .skew_x => |angle| try writer.print("skewX({d})", .{angle}),
            .skew_y => |angle| try writer.print("skewY({d})", .{angle}),
        }
    }
};

/// Gives the matrix of `matrix(a b c d e f)`.
fn of(
    /// The six numbers, column by column.
    m: [6]f32,
) Matrix {
    return .fromRows(.{ .{ m[0], m[2], m[4] }, .{ m[1], m[3], m[5] }, .{ 0, 0, 1 } });
}

/// Gives the matrix of a turn round a point.
fn rotation(
    /// The angle and the point.
    turn: Rotate,
) Matrix {
    const radians = std.math.degreesToRadians(turn.degrees);
    const cos = @cos(radians);
    const sin = @sin(radians);

    return of(.{
        cos,
        sin,
        -sin,
        cos,
        turn.cx - turn.cx * cos + turn.cy * sin,
        turn.cy - turn.cx * sin - turn.cy * cos,
    });
}

/// The functions of a `transform`, one at a time. It does not allocate.
///
/// ```zig
/// var list: stdx.grammars.svg.Transforms = .init("translate(1 2) rotate(45)");
/// while (try list.next()) |transform| try apply(transform);
/// ```
pub const Transforms = struct {
    /// The text and the place of the next byte. After an error, the wrong byte.
    cursor: syntax.Cursor,

    /// Starts at the first function.
    ///
    /// ```zig
    /// var list: stdx.grammars.svg.Transforms = .init(value);
    /// ```
    ///
    /// Returns the list.
    pub fn init(
        /// The value of `transform`, decoded. The caller keeps it.
        text: []const u8,
    ) Transforms {
        return .{ .cursor = .{ .text = text } };
    }

    /// Reads the next function.
    ///
    /// ```zig
    /// const first = try list.next();
    /// ```
    ///
    /// Returns it, or `null` at the end.
    ///
    /// Errors: those of `TransformError`. Do not call it again after one.
    pub fn next(
        /// The list.
        list: *Transforms,
    ) TransformError!?Transform {
        const cursor = &list.cursor;
        const has_comma = cursor.index > 0 and number.skipComma(cursor);
        number.skipBlanks(cursor);
        if (cursor.isAtEnd()) return if (has_comma) error.InvalidTransform else null;

        const at = cursor.index;
        const name = cursor.takeWhile(.letters);
        number.skipBlanks(cursor);
        if (!cursor.eat('(')) return error.InvalidTransform;
        number.skipBlanks(cursor);

        var arguments: [6]f32 = @splat(0);
        var count: usize = 0;
        // Each turn takes one number.
        while (!cursor.eat(')')) {
            if (count > 0) _ = number.skipComma(cursor);
            if (count == arguments.len) return error.InvalidTransform;
            arguments[count] = number.take(cursor) catch return error.InvalidTransform;
            count += 1;
            number.skipBlanks(cursor);
        }

        return make(name, arguments, count) catch |err| {
            // The cursor stays at the function that is wrong.
            cursor.index = at;
            return err;
        };
    }
};

/// Makes a function from its name and arguments.
fn make(
    /// The name.
    name: []const u8,
    /// The arguments, then zeros.
    arguments: [6]f32,
    /// The number of arguments.
    count: usize,
) TransformError!Transform {
    const Name = enum { matrix, translate, scale, rotate, skewX, skewY };
    const a = arguments;
    switch (std.meta.stringToEnum(Name, name) orelse return error.InvalidTransform) {
        .matrix => if (count == 6) return .{ .matrix = a },
        .translate => if (count == 1 or count == 2) return .{ .translate = .{ .x = a[0], .y = a[1] } },
        .scale => if (count == 1 or count == 2) {
            return .{ .scale = .{ .x = a[0], .y = if (count == 1) a[0] else a[1] } };
        },
        .rotate => if (count == 1 or count == 3) {
            return .{ .rotate = .{ .degrees = a[0], .cx = a[1], .cy = a[2] } };
        },
        .skewX => if (count == 1) return .{ .skew_x = a[0] },
        .skewY => if (count == 1) return .{ .skew_y = a[0] },
    }
    return error.InvalidTransform;
}

/// Gives the one matrix of a whole list. The functions apply from the right, as in
/// SVG.
///
/// ```zig
/// const matrix = try stdx.grammars.svg.parseTransform("translate(10 0) scale(2)");
/// ```
///
/// Returns the matrix. An empty text gives the identity. Each number is finite.
///
/// Errors: those of `TransformError`, also when a number of the matrix is too
/// large for an `f32`.
pub fn parseTransform(
    /// The value of `transform`.
    text: []const u8,
) TransformError!Matrix {
    var matrix: Matrix = .identity();
    var list: Transforms = .init(text);
    // Each function takes a part of the text.
    while (try list.next()) |transform| matrix = matrix.mul(transform.toMatrix());

    for (matrix.data) |row| {
        const numbers: [3]f32 = row;
        for (numbers) |value| {
            if (!std.math.isFinite(value)) return error.InvalidTransform;
        }
    }
    return matrix;
}
