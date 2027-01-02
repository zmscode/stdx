//! An ID type for each kind of thing, so that one ID cannot go where another
//! belongs.

const std = @import("std");
const fmt = @import("../fmt/fmt.zig");

// docs:context const UserId = stdx.math.Id(opaque {}, u64);
// docs:context var row: struct { user_id: u64 } = undefined;
// docs:context var id: UserId = undefined;
// docs:context var writeInt: *const fn (u64) anyerror!void = undefined;

/// Makes an ID type. Two different tags give two types, so the compiler refuses a
/// user ID where an order ID belongs.
///
/// An ID has no arithmetic and no order. Use `==` to compare two IDs of one type.
/// Use `?` for "no ID": no number has a special meaning.
///
/// Returns the type, an `enum` with the size of `Int`. The build fails if `Int`
/// is not an unsigned integer type.
///
/// `std.json` reads and writes an ID as its number. `std.zon` cannot read one,
/// so keep a plain integer in a `config.zon` file and use `from`.
///
/// ```zig
/// const User = struct {
///     id: Id,
///     const Id = stdx.math.Id(@This(), u64);
/// };
/// const Order = struct {
///     id: Id,
///     owner: User.Id,
///     const Id = stdx.math.Id(@This(), u64);
/// };
/// const owner: User.Id = .from(7);
/// const order: Order = .{ .id = .from(7), .owner = owner };
/// // `order.id == owner` does not build: the numbers are equal, the types are not.
/// std.debug.assert(order.owner == owner);
/// ```
pub fn Id(
    /// Any type. It only makes the ID type distinct, such as the struct that the
    /// ID identifies.
    comptime Tag: type,
    /// The unsigned integer type that holds the number.
    comptime Int: type,
) type {
    comptime std.debug.assert(@typeInfo(Int).int.signedness == .unsigned);

    return enum(Int) {
        _,

        /// The type that made this ID type distinct. Without a use of `Tag`, each
        /// `Id(_, Int)` would be the same type.
        pub const tag = Tag;

        /// Makes an ID from a number, such as one from a database.
        ///
        /// ```zig
        /// const id: UserId = .from(row.user_id);
        /// ```
        ///
        /// Returns the ID.
        pub fn from(
            /// Each value of `Int` is permitted.
            number: Int,
        ) @This() {
            return @fromBackingInt(number);
        }

        /// Returns the number, for a database or a network message.
        ///
        /// ```zig
        /// try writeInt(id.int());
        /// ```
        pub fn int(
            /// The ID.
            id: @This(),
        ) Int {
            return @backingInt(id);
        }

        /// Reads an ID from decimal digits. `stdx.flags` uses it.
        ///
        /// ```zig
        /// const id: UserId = try .parse("42");
        /// ```
        ///
        /// Errors:
        /// - `error.InvalidCharacter`: the text is not decimal digits.
        /// - `error.Overflow`: the number does not fit in `Int`.
        pub fn parse(
            /// The full text, with no spaces.
            text: []const u8,
        ) fmt.ParseDecimalError!@This() {
            return .from(try fmt.parseDecimal(Int, text));
        }

        /// Writes the number. Use it with `{f}`.
        ///
        /// ```zig
        /// std.log.info("user {f}", .{id}); // user 42
        /// ```
        ///
        /// Errors:
        /// - `error.WriteFailed`: `writer` refused.
        pub fn format(
            /// The ID.
            id: @This(),
            /// Gets the text.
            writer: *std.Io.Writer,
        ) std.Io.Writer.Error!void {
            try writer.print("{d}", .{@backingInt(id)});
        }
    };
}
