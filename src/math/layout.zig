//! Divides one length into parts, for the splits of rectangles and of terminal
//! regions.
//!
//! ```zig
//! var sizes: [2]u16 = undefined;
//! stdx.math.split(u16, 80, &.{ .{ .fixed = 20 }, .fill }, &sizes); // 20 and 60
//! ```

const std = @import("std");

/// The size of one part of a split, in the units of the whole.
///
/// ```zig
/// // A screen has a side panel of 30 percent, and the text gets the rest.
/// const lengths = [_]stdx.math.Length{ .{ .percent = 30 }, .fill };
/// var widths: [lengths.len]u16 = undefined;
/// stdx.math.split(u16, 100, &lengths, &widths); // 30 and 70
/// ```
pub const Length = union(enum) {
    /// Exactly this size.
    fixed: u32,
    /// This part of the whole, in percent. A value above 100 counts as 100.
    percent: u8,
    /// At least this size, and a share of the rest.
    min: u32,
    /// An equal share of the rest.
    fill,

    /// Makes a length from `.fill`, `.{ .fixed = 3 }` or a `Length`. Zig cannot do
    /// this itself for a value that a function gets as `anytype`.
    ///
    /// ```zig
    /// const length: stdx.math.Length = .from(.{ .percent = 30 });
    /// ```
    ///
    /// Returns the length. A safe build stops the program for another enum
    /// literal. Other values of a wrong type are compile errors.
    pub fn from(
        /// The value.
        value: anytype,
    ) Length {
        const Value = @TypeOf(value);
        if (Value == Length) return value;
        // `.fill` is an enum literal, and `Length.fill` is a tag of the union. Each
        // other tag needs a number.
        if (@typeInfo(Value) != .@"struct") {
            std.debug.assert(value == .fill);
            return .fill;
        }
        const names = @typeInfo(Value).@"struct".field_names;
        if (names.len != 1) @compileError("a length has one field, such as .{ .fixed = 3 }");

        return @unionInit(Length, names[0], @field(value, names[0]));
    }
};

/// Gives the size of each part. When the parts do not fit, the last ones become
/// smaller first. A whole number type gives the first flexible parts the units
/// that do not divide.
///
/// ```zig
/// var sizes: [3]u16 = undefined;
/// stdx.math.split(u16, 10, &.{ .fill, .fill, .fill }, &sizes); // 4, 3 and 3
/// ```
pub fn split(
    /// A float type, or a whole number type.
    comptime T: type,
    /// The size to divide. It must not be negative. A safe build stops the program
    /// for a negative size.
    total: T,
    /// One length for each part.
    lengths: []const Length,
    /// Gets one size for each part. Asserts that it has the length of `lengths`.
    sizes: []T,
) void {
    std.debug.assert(lengths.len == sizes.len);
    std.debug.assert(total >= 0);
    // Wide enough for the sum of the parts.
    const Wide = if (@typeInfo(T) == .float) f128 else i128;
    var fixed: Wide = 0;
    var flexible: u32 = 0;
    for (lengths) |length| {
        fixed += wanted(Wide, total, length);
        switch (length) {
            .fixed, .percent => {},
            .min, .fill => flexible += 1,
        }
    }

    var rest: Wide = @max(@as(Wide, total) - fixed, 0);
    var left: Wide = total;
    for (lengths, sizes) |length, *size| {
        var want = wanted(Wide, total, length);
        switch (length) {
            .fixed, .percent => {},
            .min, .fill => {
                const share = if (@typeInfo(T) == .float)
                    rest / @as(Wide, @floatFromInt(flexible))
                else
                    @divTrunc(rest + flexible - 1, flexible);
                want += share;
                rest -= share;
                flexible -= 1;
            },
        }
        const got = @min(want, left);
        size.* = if (@typeInfo(T) == .float) @floatCast(got) else @intCast(got);
        left -= got;
    }
}

/// Gives the size that a part has before it gets a share of the rest.
///
/// Returns the size. It is 0 for `.fill`.
fn wanted(
    /// The type for the sums.
    comptime Wide: type,
    /// The size to divide.
    total: anytype,
    /// The length of the part.
    length: Length,
) Wide {
    const percent: u8 = switch (length) {
        .fixed, .min => |units| return if (@typeInfo(Wide) == .float) @floatFromInt(units) else units,
        .percent => |percent| @min(percent, 100),
        .fill => return 0,
    };
    if (@typeInfo(Wide) == .float) return @as(Wide, total) * @as(Wide, @floatFromInt(percent)) / 100;

    return @divTrunc(@as(Wide, total) * percent, 100);
}
