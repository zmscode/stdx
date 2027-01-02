//! A whole number of any size, which you change in place.
//!
//! It wraps `std.math.big.int.Managed`. With `std`, each calculation needs a
//! result variable and each constant needs its own number. Here a method changes
//! the number, and an operand can be a plain integer.

const std = @import("std");
const Allocator = std.mem.Allocator;
const Managed = std.math.big.int.Managed;
const Const = std.math.big.int.Const;
const Mutable = std.math.big.int.Mutable;

// docs:context var total: stdx.math.BigInt = undefined;
// docs:context var other: stdx.math.BigInt = undefined;
// docs:context var balance: stdx.math.BigInt = undefined;
// docs:context var price: stdx.math.BigInt = undefined;
// docs:context var hash: stdx.math.BigInt = undefined;
// docs:context var debt: stdx.math.BigInt = undefined;
// docs:context var difference: stdx.math.BigInt = undefined;

/// The type of this file.
const BigInt = @This();

/// The number. Give it to a `std.math.big.int` function that `BigInt` lacks.
managed: Managed,

/// The longest text that `parse` reads, in bytes. A longer text takes too long.
pub const text_len_max = 10_000;

/// The errors of `parse`.
pub const ParseError = Allocator.Error || error{
    /// The text is not decimal digits with an optional `-` in front.
    InvalidCharacter,
    /// The text is longer than `text_len_max`.
    TooLong,
};

/// The errors of `div` and `rem`.
pub const DivError = Allocator.Error || error{
    /// The divisor is 0.
    DivisionByZero,
};

/// Makes a number from an integer. Free it with `deinit`.
///
/// ```zig
/// var total: stdx.math.BigInt = try .init(gpa, 1);
/// defer total.deinit();
/// // 30 factorial does not fit in a u64, or in a u100.
/// for (2..31) |factor| try total.mul(factor);
/// ```
///
/// Returns the number. The caller owns it.
pub fn init(
    /// Holds the digits. It must live as long as the number.
    gpa: Allocator,
    /// An integer of any type.
    value: anytype,
) Allocator.Error!BigInt {
    return .{ .managed = try .initSet(gpa, value) };
}

/// Reads decimal digits, with an optional `-` in front. Free the result with
/// `deinit`.
///
/// ```zig
/// var supply: stdx.math.BigInt = try .parse(gpa, "1000000000000000000000000");
/// defer supply.deinit();
/// ```
///
/// Returns the number. The caller owns it.
///
/// Errors:
/// - `error.InvalidCharacter`: any other text, and empty text.
/// - `error.TooLong`: the text is longer than `text_len_max`.
/// - `error.OutOfMemory`: `gpa` refused.
pub fn parse(
    /// Holds the digits. It must live as long as the number.
    gpa: Allocator,
    /// The full text, with no spaces.
    text: []const u8,
) ParseError!BigInt {
    if (text.len > text_len_max) return error.TooLong;

    // `std` also accepts `_`, so check each byte here.
    const digits = text[@intFromBool(std.mem.startsWith(u8, text, "-"))..];
    if (digits.len == 0) return error.InvalidCharacter;
    for (digits) |byte| {
        if (!std.ascii.isDigit(byte)) return error.InvalidCharacter;
    }

    var result: Managed = try .init(gpa);
    errdefer result.deinit();
    result.setString(10, text) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        // The bytes are digits, and 10 is a valid base.
        error.InvalidCharacter, error.InvalidBase => unreachable,
    };

    return .{ .managed = result };
}

/// Frees the digits.
///
/// ```zig
/// defer total.deinit();
/// ```
pub fn deinit(
    /// The number. Do not use it after this call.
    big: *BigInt,
) void {
    big.managed.deinit();
    big.* = undefined;
}

/// Makes a second number with the same value.
///
/// ```zig
/// var before = try total.clone();
/// defer before.deinit();
/// ```
///
/// Returns the copy. The caller owns it, and it uses the same allocator.
pub fn clone(
    /// The number to copy.
    big: BigInt,
) Allocator.Error!BigInt {
    return .{ .managed = try big.managed.clone() };
}

/// Adds to the number.
///
/// ```zig
/// try total.add(5);
/// try total.add(other); // `other` is a BigInt, or a pointer to one.
/// ```
///
/// Errors:
/// - `error.OutOfMemory`: the allocator refused. The value can be lost.
pub fn add(
    /// The number to change.
    big: *BigInt,
    /// An integer, a `BigInt` or a pointer to a `BigInt`.
    operand: anytype,
) Allocator.Error!void {
    var other = try big.operandOf(operand);
    defer other.deinit();

    try big.managed.add(&big.managed, other.get());
}

/// Subtracts from the number.
///
/// ```zig
/// try balance.sub(price);
/// ```
///
/// Errors:
/// - `error.OutOfMemory`: the allocator refused. The value can be lost.
pub fn sub(
    /// The number to change.
    big: *BigInt,
    /// An integer, a `BigInt` or a pointer to a `BigInt`.
    operand: anytype,
) Allocator.Error!void {
    var other = try big.operandOf(operand);
    defer other.deinit();

    try big.managed.sub(&big.managed, other.get());
}

/// Multiplies the number.
///
/// ```zig
/// try total.mul(1000);
/// ```
///
/// Errors:
/// - `error.OutOfMemory`: the allocator refused. The value can be lost.
pub fn mul(
    /// The number to change.
    big: *BigInt,
    /// An integer, a `BigInt` or a pointer to a `BigInt`.
    operand: anytype,
) Allocator.Error!void {
    var other = try big.operandOf(operand);
    defer other.deinit();

    try big.managed.mul(&big.managed, other.get());
}

/// Divides the number and rounds towards zero, as `@divTrunc` does.
///
/// ```zig
/// try total.div(100);
/// ```
///
/// Errors:
/// - `error.DivisionByZero`: the operand is 0. The number does not change.
/// - `error.OutOfMemory`: the allocator refused. The number does not change.
pub fn div(
    /// The number to change.
    big: *BigInt,
    /// An integer, a `BigInt` or a pointer to a `BigInt`.
    operand: anytype,
) DivError!void {
    return big.divide(operand, .quotient);
}

/// Replaces the number with the remainder of a division, as `@rem` does. The
/// remainder has the sign of the number.
///
/// ```zig
/// try hash.rem(1_000_000);
/// ```
///
/// Errors:
/// - `error.DivisionByZero`: the operand is 0. The number does not change.
/// - `error.OutOfMemory`: the allocator refused. The number does not change.
pub fn rem(
    /// The number to change.
    big: *BigInt,
    /// An integer, a `BigInt` or a pointer to a `BigInt`.
    operand: anytype,
) DivError!void {
    return big.divide(operand, .remainder);
}

/// Raises the number to a power. A large `exponent` needs much memory and time, so
/// check one that comes from outside the program.
///
/// ```zig
/// var limit: stdx.math.BigInt = try .init(gpa, 2);
/// defer limit.deinit();
/// try limit.pow(200);
/// ```
///
/// Errors:
/// - `error.OutOfMemory`: the allocator refused.
pub fn pow(
    /// The number to change.
    big: *BigInt,
    /// The power. 0 gives 1.
    exponent: u32,
) Allocator.Error!void {
    try big.managed.pow(&big.managed, exponent);
}

/// Changes the sign.
///
/// ```zig
/// debt.negate();
/// ```
pub fn negate(
    /// The number to change.
    big: *BigInt,
) void {
    if (!big.managed.toConst().eqlZero()) big.managed.negate();
}

/// Removes the sign.
///
/// ```zig
/// difference.abs();
/// ```
pub fn abs(
    /// The number to change.
    big: *BigInt,
) void {
    big.managed.abs();
}

/// Compares the number with another. It does not allocate.
///
/// ```zig
/// if (total.order(1_000_000) == .gt) return error.TooLarge;
/// ```
///
/// Returns `.lt`, `.eq` or `.gt` for the number compared with `operand`.
pub fn order(
    /// The number.
    big: BigInt,
    /// An integer, a `BigInt` or a pointer to a `BigInt`.
    operand: anytype,
) std.math.Order {
    const Type = @TypeOf(operand);
    const mine = big.managed.toConst();
    if (comptime isBig(Type)) return mine.order(operand.managed.toConst());

    // A comptime number needs a type with a size.
    const Int = if (Type == comptime_int)
        std.math.IntFittingRange(@min(operand, 0), @max(operand, 0))
    else
        Type;
    var limbs: [std.math.big.int.calcTwosCompLimbCount(@bitSizeOf(Int)) + 1]std.math.big.Limb = undefined;

    return mine.order(Mutable.init(&limbs, @as(Int, operand)).toConst());
}

/// Returns the value as a `T`, or `null` when `T` cannot hold it.
///
/// ```zig
/// const small = total.toInt(u64) orelse return error.TooLarge;
/// ```
pub fn toInt(
    /// The number.
    big: BigInt,
    /// An integer type.
    comptime T: type,
) ?T {
    return big.managed.toInt(T) catch null;
}

/// Returns the decimal digits, for a number of any size.
///
/// ```zig
/// const text = try total.toString(gpa);
/// defer gpa.free(text);
/// ```
///
/// The caller owns the text.
///
/// Errors:
/// - `error.OutOfMemory`: `gpa` refused.
pub fn toString(
    /// The number.
    big: BigInt,
    /// Holds the text.
    gpa: Allocator,
) Allocator.Error![]u8 {
    return big.managed.toConst().toStringAlloc(gpa, 10, .lower);
}

/// Writes the decimal digits. Use it with `{f}`. Unlike the `format` of `std`, it
/// writes a number of any size. It uses the allocator of the number for that.
///
/// ```zig
/// try writer.print("{f}", .{total});
/// ```
///
/// Errors:
/// - `error.WriteFailed`: `writer` refused, or there was no memory for the text.
pub fn format(
    /// The number.
    big: BigInt,
    /// Gets the text.
    writer: *std.Io.Writer,
) std.Io.Writer.Error!void {
    const gpa = big.managed.allocator;
    const text = big.toString(gpa) catch return error.WriteFailed;
    defer gpa.free(text);

    try writer.writeAll(text);
}

/// An operand of a calculation as a `Managed`, which `std` needs.
const Operand = struct {
    /// The number of the caller, or `null` when `temporary` holds it.
    borrowed: ?*const Managed,
    /// The number made from a plain integer.
    temporary: ?Managed,

    /// Returns the number. The pointer is valid while `operand` does not move.
    fn get(
        /// The operand.
        operand: *const Operand,
    ) *const Managed {
        return operand.borrowed orelse &operand.temporary.?;
    }

    /// Frees the temporary number, if there is one.
    fn deinit(
        /// The operand.
        operand: *Operand,
    ) void {
        if (operand.temporary) |*number| number.deinit();
    }
};

/// Wraps a `BigInt` or a plain integer as an `Operand`.
///
/// Returns the operand. The caller frees it with `deinit`. A pointer to a
/// `BigInt` is borrowed, and a `BigInt` value is copied.
///
/// Errors:
/// - `error.OutOfMemory`: the allocator of a number refused.
fn operandOf(
    /// The number whose allocator holds a plain integer.
    big: *const BigInt,
    /// An integer, a `BigInt` or a pointer to a `BigInt`.
    operand: anytype,
) Allocator.Error!Operand {
    const Type = @TypeOf(operand);
    if (Type == BigInt) return .{ .borrowed = null, .temporary = try operand.managed.clone() };
    if (comptime isBig(Type)) return .{ .borrowed = &operand.managed, .temporary = null };

    return .{ .borrowed = null, .temporary = try .initSet(big.managed.allocator, operand) };
}

/// The shared work of `div` and `rem`.
///
/// Errors:
/// - `error.DivisionByZero`: the operand is 0. The number does not change.
/// - `error.OutOfMemory`: an allocator refused. The value does not change.
fn divide(
    /// The number to change.
    big: *BigInt,
    /// The divisor, as for `div`.
    operand: anytype,
    /// The result that `big` receives.
    part: enum { quotient, remainder },
) DivError!void {
    var other = try big.operandOf(operand);
    defer other.deinit();
    if (other.get().toConst().eqlZero()) return error.DivisionByZero;

    var quotient: Managed = try .init(big.managed.allocator);
    defer quotient.deinit();
    var remainder: Managed = try .init(big.managed.allocator);
    defer remainder.deinit();

    // The results are new numbers, so the operand can be `big` itself.
    try quotient.divTrunc(&remainder, &big.managed, other.get());
    switch (part) {
        .quotient => big.managed.swap(&quotient),
        .remainder => big.managed.swap(&remainder),
    }
}

/// True for `BigInt` and a pointer to it.
fn isBig(
    /// The type of an operand.
    comptime T: type,
) bool {
    return T == BigInt or T == *BigInt or T == *const BigInt;
}
