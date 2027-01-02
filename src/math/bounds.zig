//! `Limit` and `Bounded`: numbers with a rule about how large they can be.
//!
//! `Limit` says "no limit" without a magic number such as 0 or -1. `Bounded`
//! keeps a number in a range, so a function does not check it again.

const std = @import("std");
const debug = @import("../debug/debug.zig");
const fmt = @import("../fmt/fmt.zig");

// docs:context const Port = stdx.math.Bounded(u16, 1, 65535);
// docs:context const Volume = stdx.math.Bounded(u8, 0, 100);
// docs:context var tryOnce: *const fn () void = undefined;
// docs:context var options: struct { size_max: ?u64 } = undefined;
// docs:context var limit: stdx.math.Limit(u32) = undefined;
// docs:context var retries: stdx.math.Limit(u32) = undefined;
// docs:context var upload_max: stdx.math.Limit(u64) = undefined;
// docs:context var read_max: stdx.math.Limit(u64) = undefined;
// docs:context var user_limit: stdx.math.Limit(u32) = undefined;
// docs:context var server_limit: stdx.math.Limit(u32) = undefined;
// docs:context var size: u64 = undefined;
// docs:context var remaining: u64 = undefined;
// docs:context var number: u16 = undefined;
// docs:context var previous: u8 = undefined;
// docs:context var step: u8 = undefined;

/// A maximum that can be infinite: a number, or no limit.
///
/// It is a tagged union, so a `switch` must handle both cases. In `config.zon`
/// it is `.unlimited` or `.{ .finite = 5 }`.
///
/// ```zig
/// const retries: stdx.math.Limit(u32) = .of(3);
/// var attempt: u32 = 0;
/// while (retries.allows(attempt + 1)) : (attempt += 1) tryOnce();
/// ```
///
/// Returns the type. The build fails if `T` is not an unsigned integer type.
pub fn Limit(
    /// The unsigned integer type of the number.
    comptime T: type,
) type {
    comptime std.debug.assert(@typeInfo(T).int.signedness == .unsigned);

    return union(enum) {
        const Self = @This();

        /// The largest value that is permitted.
        finite: T,
        /// Each value is permitted.
        unlimited,

        /// The text for a message about a wrong value. `stdx.flags` shows it.
        pub const value_hint = "use a whole number or 'unlimited'";

        /// Makes a finite limit.
        ///
        /// ```zig
        /// const connections: stdx.math.Limit(u16) = .of(100);
        /// ```
        ///
        /// Returns the limit.
        pub fn of(
            /// The largest value that is permitted.
            value: T,
        ) Self {
            return .{ .finite = value };
        }

        /// Makes a limit from an optional, where `null` means no limit.
        ///
        /// ```zig
        /// const size: stdx.math.Limit(u64) = .fromOptional(options.size_max);
        /// ```
        ///
        /// Returns the limit.
        pub fn fromOptional(
            /// The largest value, or `null`.
            value: ?T,
        ) Self {
            return if (value) |number| .{ .finite = number } else .unlimited;
        }

        /// Returns the number, or `null` when there is no limit.
        ///
        /// ```zig
        /// if (limit.toOptional()) |number| try writer.print("{d}", .{number});
        /// ```
        pub fn toOptional(
            /// The limit.
            limit: Self,
        ) ?T {
            return switch (limit) {
                .finite => |number| number,
                .unlimited => null,
            };
        }

        /// Tells if a value is within the limit. The limit itself is permitted.
        ///
        /// ```zig
        /// if (!upload_max.allows(size)) return error.TooLarge;
        /// ```
        ///
        /// Returns `true` when `value` is not larger than the limit.
        pub fn allows(
            /// The limit.
            limit: Self,
            /// The value to test.
            value: T,
        ) bool {
            return switch (limit) {
                .finite => |number| value <= number,
                .unlimited => true,
            };
        }

        /// Returns `value`, or the limit when `value` is larger.
        ///
        /// ```zig
        /// const chunk = read_max.clamp(remaining);
        /// ```
        pub fn clamp(
            /// The limit.
            limit: Self,
            /// The value to reduce.
            value: T,
        ) T {
            return switch (limit) {
                .finite => |number| @min(number, value),
                .unlimited => value,
            };
        }

        /// Returns the smaller of two limits. A number is smaller than no limit.
        ///
        /// ```zig
        /// const effective = user_limit.tighter(server_limit);
        /// ```
        pub fn tighter(
            /// The first limit.
            a: Self,
            /// The second limit.
            b: Self,
        ) Self {
            return switch (a) {
                .finite => |number| .{ .finite = b.clamp(number) },
                .unlimited => b,
            };
        }

        /// Reads `unlimited` or decimal digits. `stdx.flags` uses it.
        ///
        /// ```zig
        /// const limit: stdx.math.Limit(u32) = try .parse("unlimited");
        /// ```
        ///
        /// Errors:
        /// - `error.InvalidCharacter`: any other text.
        /// - `error.Overflow`: the number does not fit in `T`.
        pub fn parse(
            /// The full text, with no spaces.
            text: []const u8,
        ) fmt.ParseDecimalError!Self {
            if (std.mem.eql(u8, text, "unlimited")) return .unlimited;

            return .{ .finite = try fmt.parseDecimal(T, text) };
        }

        /// Writes the number, or `unlimited`. Use it with `{f}`.
        ///
        /// ```zig
        /// std.log.info("retries: {f}", .{retries});
        /// ```
        ///
        /// Errors:
        /// - `error.WriteFailed`: `writer` refused.
        pub fn format(
            /// The limit.
            limit: Self,
            /// Gets the text.
            writer: *std.Io.Writer,
        ) std.Io.Writer.Error!void {
            switch (limit) {
                .finite => |number| try writer.print("{d}", .{number}),
                .unlimited => try writer.writeAll("unlimited"),
            }
        }
    };
}

/// An integer or a float from `low` to `high`, both included. A float is never NaN.
///
/// `std.zon` and `std.json` fill the field with no check. Give such a value to
/// `init` before you use it.
///
/// ```zig
/// const Port = stdx.math.Bounded(u16, 1, 65535);
/// const Args = struct { port: Port = .constant(8080) };
/// // `--port=0` is refused, with the range in the message.
/// ```
///
/// A float range can end in infinity. `parse` still refuses the text `inf`.
///
/// ```zig
/// const Gain = stdx.math.Bounded(f32, 0, 10);
/// const gain: Gain = try .parse("2.5");
/// ```
///
/// Returns the type. The build fails if `T` is not an integer or a float type, if
/// `low` is larger than `high`, or if one of them is NaN.
pub fn Bounded(
    /// The integer or float type of the number.
    comptime T: type,
    /// The smallest value that is permitted.
    comptime low: T,
    /// The largest value that is permitted.
    comptime high: T,
) type {
    const is_float = @typeInfo(T) == .float;
    comptime std.debug.assert(is_float or @typeInfo(T) == .int);
    // NaN fails each comparison, so this also refuses a NaN limit.
    comptime std.debug.assert(low <= high);

    return struct {
        const Self = @This();

        /// The number, from `value_min` to `value_max`.
        value: T,

        /// The smallest value that is permitted.
        pub const value_min: T = low;
        /// The largest value that is permitted.
        pub const value_max: T = high;
        /// The text for a message about a wrong value. `stdx.flags` shows it.
        pub const value_hint = std.fmt.comptimePrint(
            "use a {s} from {d} to {d}",
            .{ if (is_float) "number" else "whole number", low, high },
        );

        /// The errors of `init`.
        pub const InitError = error{
            /// The number is less than `value_min`, more than `value_max`, or NaN.
            OutOfRange,
        };

        /// The errors of `parse`.
        pub const ParseError = InitError ||
            if (is_float) fmt.ParseFloatError else fmt.ParseDecimalError;

        /// Makes a value.
        ///
        /// ```zig
        /// const port: Port = try .init(number);
        /// ```
        ///
        /// Errors:
        /// - `error.OutOfRange`: `number` is not in the range, or it is NaN.
        pub fn init(
            /// The number to check.
            number: T,
        ) InitError!Self {
            // NaN fails both comparisons.
            if (!(number >= low and number <= high)) return error.OutOfRange;

            return .{ .value = number };
        }

        /// Makes a value from a number that the source code gives. The build fails
        /// if the number is not in the range.
        ///
        /// ```zig
        /// const default_port: Port = .constant(8080);
        /// ```
        ///
        /// Returns the value.
        pub fn constant(
            /// A number in the range.
            comptime number: T,
        ) Self {
            return comptime init(number) catch @compileError("the number is out of range");
        }

        /// Makes a value from any number. A number outside the range becomes the
        /// nearer end of the range.
        ///
        /// ```zig
        /// const volume: Volume = .clamped(previous + step);
        /// ```
        ///
        /// Returns the value. Stops the program if `number` is NaN, which has no
        /// nearer end.
        pub fn clamped(
            /// Each number but NaN is permitted.
            number: T,
        ) Self {
            if (is_float) debug.assert(!std.math.isNan(number), "a bounded number is NaN", .{});

            return .{ .value = std.math.clamp(number, low, high) };
        }

        /// Reads a decimal number. An integer type takes digits, with `-` for a
        /// signed `T`. A float type takes the text that `stdx.fmt.parseFloat` takes.
        /// `stdx.flags` uses it.
        ///
        /// ```zig
        /// const port: Port = try .parse("8080");
        /// ```
        ///
        /// Errors:
        /// - `error.InvalidCharacter`: the text is not a decimal number.
        /// - `error.Overflow`: the number does not fit in `T`.
        /// - `error.OutOfRange`: the number is not in the range.
        pub fn parse(
            /// The full text, with no spaces.
            text: []const u8,
        ) ParseError!Self {
            if (is_float) return init(try fmt.parseFloat(T, text));

            return init(try fmt.parseDecimal(T, text));
        }

        /// Writes the number. Use it with `{f}`.
        ///
        /// ```zig
        /// const port: Port = .constant(8080);
        /// std.log.info("port {f}", .{port});
        /// ```
        ///
        /// Errors:
        /// - `error.WriteFailed`: `writer` refused.
        pub fn format(
            /// The value.
            bounded: Self,
            /// Gets the text.
            writer: *std.Io.Writer,
        ) std.Io.Writer.Error!void {
            try writer.print("{d}", .{bounded.value});
        }
    };
}
