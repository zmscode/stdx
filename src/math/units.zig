//! `Angle` and `Distance`: a value that knows its unit.
//!
//! A function that takes an `Angle` cannot get degrees where it wants radians.
//! A program that takes a `Distance` cannot add feet to metres.

const std = @import("std");
const fmt = @import("../fmt/fmt.zig");

// docs:context var heading: stdx.math.Angle = undefined;
// docs:context var rotation: stdx.math.Angle = undefined;
// docs:context var old: stdx.math.Angle = undefined;
// docs:context var start: stdx.math.Angle = undefined;
// docs:context var end: stdx.math.Angle = undefined;
// docs:context var sweep: stdx.math.Angle = undefined;
// docs:context var angle: stdx.math.Angle = undefined;
// docs:context var radius: f64 = undefined;
// docs:context var height: stdx.math.Distance = undefined;
// docs:context var first_leg: stdx.math.Distance = undefined;
// docs:context var second_leg: stdx.math.Distance = undefined;
// docs:context var goal: stdx.math.Distance = undefined;
// docs:context var travelled: stdx.math.Distance = undefined;
// docs:context var one_way: stdx.math.Distance = undefined;
// docs:context var gap: stdx.math.Distance = undefined;
// docs:context var limit: stdx.math.Distance = undefined;
// docs:context var range: stdx.math.Distance = undefined;

/// The errors of `Angle.parse` and `Distance.parse`.
pub const ParseUnitError = fmt.ParseFloatError || error{
    /// The text ends in no unit, or in a unit that the type does not know.
    UnknownUnit,
};

/// An angle. It holds radians, and you select the unit when you make or read it.
/// A positive angle turns from the x axis towards the y axis.
///
/// ```zig
/// const turn: stdx.math.Angle = .fromDegrees(90);
/// const y = turn.sin(); // 1
/// ```
pub const Angle = struct {
    /// The angle in radians. It can be more than a full turn, or negative.
    radians: f64,

    /// No turn.
    pub const zero: Angle = .{ .radians = 0 };

    /// Makes an angle from radians.
    ///
    /// ```zig
    /// const angle: stdx.math.Angle = .fromRadians(std.math.pi);
    /// ```
    ///
    /// Returns the angle.
    pub fn fromRadians(
        /// A full turn is 2π.
        radians: f64,
    ) Angle {
        return .{ .radians = radians };
    }

    /// Makes an angle from degrees.
    ///
    /// ```zig
    /// const right: stdx.math.Angle = .fromDegrees(90);
    /// ```
    ///
    /// Returns the angle.
    pub fn fromDegrees(
        /// A full turn is 360.
        value: f64,
    ) Angle {
        return .{ .radians = value * std.math.rad_per_deg };
    }

    /// Makes an angle from turns.
    ///
    /// ```zig
    /// const half: stdx.math.Angle = .fromTurns(0.5);
    /// ```
    ///
    /// Returns the angle.
    pub fn fromTurns(
        /// A full turn is 1.
        value: f64,
    ) Angle {
        return .{ .radians = value * std.math.tau };
    }

    /// Returns the angle in degrees.
    ///
    /// ```zig
    /// const shown = heading.degrees();
    /// ```
    pub fn degrees(
        /// The angle.
        angle: Angle,
    ) f64 {
        return angle.radians * std.math.deg_per_rad;
    }

    /// Returns the angle in turns.
    ///
    /// ```zig
    /// const laps = rotation.turns();
    /// ```
    pub fn turns(
        /// The angle.
        angle: Angle,
    ) f64 {
        return angle.radians / std.math.tau;
    }

    /// Returns the sum of two angles. It does not wrap at a full turn.
    ///
    /// ```zig
    /// const heading = old.add(.fromDegrees(15));
    /// ```
    pub fn add(
        /// The first angle.
        a: Angle,
        /// The second angle.
        b: Angle,
    ) Angle {
        return .{ .radians = a.radians + b.radians };
    }

    /// Returns `a` minus `b`. It does not wrap at a full turn.
    ///
    /// ```zig
    /// const swept = end.sub(start);
    /// ```
    pub fn sub(
        /// The angle to subtract from.
        a: Angle,
        /// The angle to subtract.
        b: Angle,
    ) Angle {
        return .{ .radians = a.radians - b.radians };
    }

    /// Returns the angle times a number.
    ///
    /// ```zig
    /// const halfway = sweep.scale(0.5);
    /// ```
    pub fn scale(
        /// The angle.
        angle: Angle,
        /// A negative number turns the other way.
        factor: f64,
    ) Angle {
        return .{ .radians = angle.radians * factor };
    }

    /// Returns the same direction, from 0 up to one full turn.
    ///
    /// ```zig
    /// const heading = stdx.math.Angle.fromDegrees(-90).wrapped(); // 270°
    /// ```
    pub fn wrapped(
        /// A finite angle.
        angle: Angle,
    ) Angle {
        const result = @mod(angle.radians, std.math.tau);

        // A very small negative angle rounds to a full turn.
        return .{ .radians = if (result == std.math.tau) 0 else result };
    }

    /// Returns the shortest turn from `from` to `to`, from minus half a turn up to
    /// half a turn. A half turn gives the negative value.
    ///
    /// ```zig
    /// // From 350° to 10° is 20° forwards, not 340° back.
    /// const turn = stdx.math.Angle.shortest(.fromDegrees(350), .fromDegrees(10));
    /// ```
    pub fn shortest(
        /// The direction at the start.
        from: Angle,
        /// The direction at the end.
        to: Angle,
    ) Angle {
        const forwards = to.sub(from).add(.fromTurns(0.5)).wrapped();

        return forwards.sub(.fromTurns(0.5));
    }

    /// Returns the sine.
    ///
    /// ```zig
    /// const height = radius * angle.sin();
    /// ```
    pub fn sin(
        /// The angle.
        angle: Angle,
    ) f64 {
        return @sin(angle.radians);
    }

    /// Returns the cosine.
    ///
    /// ```zig
    /// const width = radius * angle.cos();
    /// ```
    pub fn cos(
        /// The angle.
        angle: Angle,
    ) f64 {
        return @cos(angle.radians);
    }

    /// Reads an angle with its unit: `90deg`, `1.5rad` or `0.25turn`. A number
    /// alone is an error, because its unit is not known. `stdx.flags` uses it.
    ///
    /// ```zig
    /// const heading: stdx.math.Angle = try .parse("90deg");
    /// ```
    ///
    /// Errors:
    /// - `error.UnknownUnit`: the text does not end in `deg`, `rad` or `turn`.
    /// - `error.InvalidCharacter`: the text before the unit is not a number.
    /// - `error.Overflow`: the number is too large.
    pub fn parse(
        /// The full text, with no spaces.
        text: []const u8,
    ) ParseUnitError!Angle {
        const parts = splitUnit(text);
        const Unit = enum { deg, rad, turn };
        const unit = std.meta.stringToEnum(Unit, parts.unit) orelse return error.UnknownUnit;
        const value = try fmt.parseFloat(f64, parts.number);

        return switch (unit) {
            .deg => fromDegrees(value),
            .rad => fromRadians(value),
            .turn => fromTurns(value),
        };
    }

    /// Writes the angle in degrees, such as `90deg`. Use it with `{f}`.
    ///
    /// ```zig
    /// try writer.print("{f}", .{heading});
    /// ```
    ///
    /// Errors:
    /// - `error.WriteFailed`: `writer` refused.
    pub fn format(
        /// The angle.
        angle: Angle,
        /// Gets the text.
        writer: *std.Io.Writer,
    ) std.Io.Writer.Error!void {
        try writer.print("{d}deg", .{angle.degrees()});
    }
};

/// A distance or a length. It holds metres, and you select the unit when you make
/// or read it. A conversion uses floats, so the result can differ in the last
/// digits.
///
/// ```zig
/// const run: stdx.math.Distance = .init(5, .km);
/// const miles = run.to(.mi); // 3.1068...
/// ```
pub const Distance = struct {
    /// The distance in metres. It can be negative, such as a height below sea level.
    metres: f64,

    /// No distance.
    pub const zero: Distance = .{ .metres = 0 };

    /// A unit of length. Each name is also the text that `parse` reads.
    ///
    /// ```zig
    /// const unit = std.meta.stringToEnum(stdx.math.Distance.Unit, "km").?;
    /// const metres = 5 * unit.inMetres(); // 5000
    /// ```
    pub const Unit = enum {
        /// Nanometre.
        nm,
        /// Micrometre.
        um,
        /// Millimetre.
        mm,
        /// Centimetre.
        cm,
        /// Metre.
        m,
        /// Kilometre.
        km,
        /// Inch: 25.4 mm.
        in,
        /// Foot: 12 inches.
        ft,
        /// Yard: 3 feet.
        yd,
        /// Mile: 1760 yards.
        mi,
        /// Nautical mile: 1852 m.
        nmi,

        /// Returns the number of metres in one of this unit.
        ///
        /// ```zig
        /// const metres = stdx.math.Distance.Unit.km.inMetres(); // 1000
        /// ```
        pub fn inMetres(
            /// The unit.
            unit: Unit,
        ) f64 {
            return switch (unit) {
                .nm => 1e-9,
                .um => 1e-6,
                .mm => 0.001,
                .cm => 0.01,
                .m => 1,
                .km => 1000,
                .in => 0.0254,
                .ft => 0.3048,
                .yd => 0.9144,
                .mi => 1609.344,
                .nmi => 1852,
            };
        }
    };

    /// Makes a distance from a number and its unit.
    ///
    /// ```zig
    /// const height: stdx.math.Distance = .init(6, .ft);
    /// ```
    ///
    /// Returns the distance.
    pub fn init(
        /// The number of units.
        value: f64,
        /// The unit of `value`.
        unit: Unit,
    ) Distance {
        return .{ .metres = value * unit.inMetres() };
    }

    /// Returns the number of units in the distance.
    ///
    /// ```zig
    /// const feet = height.to(.ft);
    /// ```
    pub fn to(
        /// The distance.
        distance: Distance,
        /// The unit of the result.
        unit: Unit,
    ) f64 {
        return distance.metres / unit.inMetres();
    }

    /// Returns the sum of two distances.
    ///
    /// ```zig
    /// const total = first_leg.add(second_leg);
    /// ```
    pub fn add(
        /// The first distance.
        a: Distance,
        /// The second distance.
        b: Distance,
    ) Distance {
        return .{ .metres = a.metres + b.metres };
    }

    /// Returns `a` minus `b`.
    ///
    /// ```zig
    /// const left = goal.sub(travelled);
    /// ```
    pub fn sub(
        /// The distance to subtract from.
        a: Distance,
        /// The distance to subtract.
        b: Distance,
    ) Distance {
        return .{ .metres = a.metres - b.metres };
    }

    /// Returns the distance times a number.
    ///
    /// ```zig
    /// const round_trip = one_way.scale(2);
    /// ```
    pub fn scale(
        /// The distance.
        distance: Distance,
        /// The number to multiply by.
        factor: f64,
    ) Distance {
        return .{ .metres = distance.metres * factor };
    }

    /// Tells which of two distances is longer.
    ///
    /// ```zig
    /// const is_near = gap.order(limit) == .lt;
    /// ```
    ///
    /// Returns `.lt`, `.eq` or `.gt` for `a` compared with `b`.
    pub fn order(
        /// The first distance. It must not be NaN.
        a: Distance,
        /// The second distance. It must not be NaN.
        b: Distance,
    ) std.math.Order {
        return std.math.order(a.metres, b.metres);
    }

    /// Reads a distance with its unit, such as `5km` or `3.5ft`. A number alone is
    /// an error. `stdx.flags` uses it.
    ///
    /// ```zig
    /// const range: stdx.math.Distance = try .parse("5km");
    /// ```
    ///
    /// Errors:
    /// - `error.UnknownUnit`: the text does not end in a name of `Unit`.
    /// - `error.InvalidCharacter`: the text before the unit is not a number.
    /// - `error.Overflow`: the number, or the number of metres, is too large.
    pub fn parse(
        /// The full text, with no spaces.
        text: []const u8,
    ) ParseUnitError!Distance {
        const parts = splitUnit(text);
        const unit = std.meta.stringToEnum(Unit, parts.unit) orelse return error.UnknownUnit;
        const result = init(try fmt.parseFloat(f64, parts.number), unit);
        if (!std.math.isFinite(result.metres)) return error.Overflow;

        return result;
    }

    /// Writes the distance in metres, such as `1500m`. Use it with `{f}`.
    ///
    /// ```zig
    /// try writer.print("{f}", .{range});
    /// ```
    ///
    /// Errors:
    /// - `error.WriteFailed`: `writer` refused.
    pub fn format(
        /// The distance.
        distance: Distance,
        /// Gets the text.
        writer: *std.Io.Writer,
    ) std.Io.Writer.Error!void {
        try writer.print("{d}m", .{distance.metres});
    }
};

/// The text before the letters at the end, and those letters.
fn splitUnit(
    /// The full text.
    text: []const u8,
) struct { number: []const u8, unit: []const u8 } {
    var start = text.len;
    while (start > 0 and std.ascii.isAlphabetic(text[start - 1])) start -= 1;

    return .{ .number = text[0..start], .unit = text[start..] };
}
