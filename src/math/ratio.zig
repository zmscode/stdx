//! `Percent` and `Probability`: two number types that cannot be mixed by accident.
//!
//! 25 % is 25 in one API and 0.25 in another. With these types the compiler finds
//! the mix.

const std = @import("std");
const debug = @import("../debug/debug.zig");
const fmt = @import("../fmt/fmt.zig");

// docs:context var measured: f64 = undefined;
// docs:context var used_bytes: f64 = undefined;
// docs:context var total_bytes: f64 = undefined;
// docs:context var bill: f64 = undefined;
// docs:context var dropPacket: *const fn () void = undefined;
// docs:context var hits: f64 = undefined;
// docs:context var requests: f64 = undefined;
// docs:context var loss: stdx.math.Probability = undefined;
// docs:context var disk_failure: stdx.math.Probability = undefined;
// docs:context var power_failure: stdx.math.Probability = undefined;
// docs:context var random: std.Random = undefined;

/// A number of hundredths, such as 25 %. It can be negative or more than 100,
/// as a price change or a load can be. It is always finite.
///
/// `std.zon` and `std.json` fill the field with no check. Give such a value to
/// `init` before you use it.
///
/// ```zig
/// const discount: stdx.math.Percent = .constant(15);
/// // 15 % of a price of 80 is 12.
/// std.debug.assert(discount.of(80) == 12);
/// ```
pub const Percent = struct {
    /// The number before the `%` sign: 25 for 25 %.
    value: f64,

    /// The errors of `init`.
    pub const InitError = error{
        /// The number is NaN or infinite.
        NotFinite,
    };

    /// The errors of `parse`.
    pub const ParseError = fmt.ParseFloatError;

    /// Makes a percent from the number before the `%` sign.
    ///
    /// ```zig
    /// const load: stdx.math.Percent = try .init(measured);
    /// ```
    ///
    /// Errors:
    /// - `error.NotFinite`: `value` is NaN or infinite.
    pub fn init(
        /// 25 for 25 %.
        value: f64,
    ) InitError!Percent {
        if (!std.math.isFinite(value)) return error.NotFinite;

        return .{ .value = value };
    }

    /// Makes a percent from a number that the source code gives. The build fails if
    /// the number is not finite.
    ///
    /// ```zig
    /// const tax: stdx.math.Percent = .constant(10);
    /// ```
    ///
    /// Returns the percent.
    pub fn constant(
        /// 25 for 25 %.
        comptime value: f64,
    ) Percent {
        return comptime init(value) catch @compileError("a percent must be finite");
    }

    /// Makes a percent from a fraction of one: 0.25 gives 25 %.
    ///
    /// ```zig
    /// const used: stdx.math.Percent = try .fromFraction(used_bytes / total_bytes);
    /// ```
    ///
    /// Errors:
    /// - `error.NotFinite`: the result is NaN or infinite.
    pub fn fromFraction(
        /// 1 is the whole.
        value: f64,
    ) InitError!Percent {
        return init(value * 100);
    }

    /// Reads a percent, such as `25`, `25%` or `-2.5%`. `stdx.flags` uses it.
    ///
    /// ```zig
    /// const limit: stdx.math.Percent = try .parse("80%");
    /// ```
    ///
    /// Errors:
    /// - `error.InvalidCharacter`: the text is not a number with an optional `%`.
    /// - `error.Overflow`: the number is too large.
    pub fn parse(
        /// The full text, with no spaces.
        text: []const u8,
    ) ParseError!Percent {
        const digits = if (std.mem.endsWith(u8, text, "%")) text[0 .. text.len - 1] else text;

        return .{ .value = try fmt.parseFloat(f64, digits) };
    }

    /// Returns the percent as a fraction of one: 25 % gives 0.25.
    ///
    /// ```zig
    /// const half = stdx.math.Percent.constant(50).fraction(); // 0.5
    /// ```
    pub fn fraction(
        /// The percent.
        percent: Percent,
    ) f64 {
        return percent.value / 100;
    }

    /// Returns this part of `amount`: 25 % of 80 is 20.
    ///
    /// ```zig
    /// const tip = stdx.math.Percent.constant(10).of(bill);
    /// ```
    pub fn of(
        /// The percent.
        percent: Percent,
        /// The whole.
        amount: f64,
    ) f64 {
        return amount * percent.value / 100;
    }

    /// Converts to a probability.
    ///
    /// ```zig
    /// const drop_rate = try stdx.math.Percent.constant(2).toProbability();
    /// ```
    ///
    /// Errors:
    /// - `error.OutOfRange`: the percent is not from 0 to 100.
    pub fn toProbability(
        /// The percent.
        percent: Percent,
    ) Probability.InitError!Probability {
        return .init(percent.value / 100);
    }

    /// Writes the percent with its sign, such as `25%`. Use it with `{f}`.
    ///
    /// ```zig
    /// try writer.print("{f}", .{stdx.math.Percent.constant(25)}); // 25%
    /// ```
    ///
    /// Errors:
    /// - `error.WriteFailed`: `writer` refused.
    pub fn format(
        /// The percent.
        percent: Percent,
        /// Gets the text.
        writer: *std.Io.Writer,
    ) std.Io.Writer.Error!void {
        try writer.print("{d}%", .{percent.value});
    }
};

/// A chance from 0 (never) to 1 (always). It is never NaN.
///
/// `std.zon` and `std.json` fill the field with no check. Give such a value to
/// `init` before you use it.
///
/// ```zig
/// // A test network loses 2 % of its packets.
/// const loss: stdx.math.Probability = .constant(0.02);
/// var random: std.Random.DefaultPrng = .init(1);
/// if (loss.happens(random.random())) dropPacket();
/// ```
pub const Probability = struct {
    /// From 0 to 1.
    value: f64,

    /// The probability of an event that cannot occur.
    pub const never: Probability = .{ .value = 0 };
    /// The probability of an event that always occurs.
    pub const always: Probability = .{ .value = 1 };

    /// The errors of `init`.
    pub const InitError = error{
        /// The number is not from 0 to 1, or it is NaN.
        OutOfRange,
    };

    /// The errors of `parse`.
    pub const ParseError = fmt.ParseFloatError || InitError;

    /// Makes a probability.
    ///
    /// ```zig
    /// const hit_rate: stdx.math.Probability = try .init(hits / requests);
    /// ```
    ///
    /// Errors:
    /// - `error.OutOfRange`: `value` is not from 0 to 1, or it is NaN.
    pub fn init(
        /// From 0 to 1.
        value: f64,
    ) InitError!Probability {
        // NaN fails both comparisons.
        if (!(value >= 0 and value <= 1)) return error.OutOfRange;

        return .{ .value = value };
    }

    /// Makes a probability from a number that the source code gives. The build
    /// fails if the number is not from 0 to 1.
    ///
    /// ```zig
    /// const coin: stdx.math.Probability = .constant(0.5);
    /// ```
    ///
    /// Returns the probability.
    pub fn constant(
        /// From 0 to 1.
        comptime value: f64,
    ) Probability {
        return comptime init(value) catch @compileError("a probability is from 0 to 1");
    }

    /// Reads a probability, such as `0.25` or `25%`. `stdx.flags` uses it.
    ///
    /// ```zig
    /// const loss: stdx.math.Probability = try .parse("2%");
    /// ```
    ///
    /// Errors:
    /// - `error.InvalidCharacter`: the text is not a number with an optional `%`.
    /// - `error.Overflow`: the number is too large.
    /// - `error.OutOfRange`: the number is not from 0 to 1, or from 0 % to 100 %.
    pub fn parse(
        /// The full text, with no spaces.
        text: []const u8,
    ) ParseError!Probability {
        if (std.mem.endsWith(u8, text, "%")) {
            const percent: Percent = try .parse(text);

            return percent.toProbability();
        }

        return init(try fmt.parseFloat(f64, text));
    }

    /// Returns the probability that the event does not occur.
    ///
    /// ```zig
    /// const success = loss.complement();
    /// ```
    pub fn complement(
        /// The probability of the event.
        probability: Probability,
    ) Probability {
        probability.assertValid();

        return .{ .value = 1 - probability.value };
    }

    /// Returns the probability that two independent events both occur.
    ///
    /// ```zig
    /// const two_losses = loss.both(loss);
    /// ```
    pub fn both(
        /// The first event.
        a: Probability,
        /// The second event. It must not depend on the first.
        b: Probability,
    ) Probability {
        a.assertValid();
        b.assertValid();

        return .{ .value = a.value * b.value };
    }

    /// Returns the probability that one or both of two independent events occur.
    ///
    /// ```zig
    /// const any_failure = disk_failure.either(power_failure);
    /// ```
    pub fn either(
        /// The first event.
        a: Probability,
        /// The second event. It must not depend on the first.
        b: Probability,
    ) Probability {
        const neither = a.complement().both(b.complement());

        return neither.complement();
    }

    /// Makes one random trial.
    ///
    /// ```zig
    /// if (loss.happens(random)) dropPacket();
    /// ```
    ///
    /// Returns `true` when the event occurs. It is never true for `never`, and
    /// always true for `always`.
    pub fn happens(
        /// The chance of `true`.
        probability: Probability,
        /// The source of the random number.
        random: std.Random,
    ) bool {
        probability.assertValid();

        // The float is at least 0 and less than 1.
        return random.float(f64) < probability.value;
    }

    /// Converts to a percent.
    ///
    /// ```zig
    /// std.log.info("loss: {f}", .{loss.toPercent()}); // loss: 2%
    /// ```
    ///
    /// Returns the percent, from 0 to 100.
    pub fn toPercent(
        /// The probability.
        probability: Probability,
    ) Percent {
        probability.assertValid();

        return .{ .value = probability.value * 100 };
    }

    /// Writes the number from 0 to 1. Use it with `{f}`.
    ///
    /// ```zig
    /// try writer.print("{f}", .{stdx.math.Probability.constant(0.5)}); // 0.5
    /// ```
    ///
    /// Errors:
    /// - `error.WriteFailed`: `writer` refused.
    pub fn format(
        /// The probability.
        probability: Probability,
        /// Gets the text.
        writer: *std.Io.Writer,
    ) std.Io.Writer.Error!void {
        try writer.print("{d}", .{probability.value});
    }

    /// Stops the program if the field was set to a wrong value.
    fn assertValid(
        /// The probability to check.
        probability: Probability,
    ) void {
        const value = probability.value;
        debug.assert(value >= 0 and value <= 1, "a probability is {d}, not 0 to 1", .{value});
    }
};
