//! Divides a number of cells into parts, for the splits of a `Region`.

const std = @import("std");

/// The size of one part of a split.
pub const Length = union(enum) {
    /// Exactly this number of cells.
    cells: u16,
    /// This part of the whole, in percent. A value above 100 counts as 100.
    percent: u8,
    /// At least this number of cells, and a share of the rest.
    min: u16,
    /// An equal share of the rest.
    fill,

    /// Makes a length from `.fill`, `.{ .cells = 3 }` or a `Length`. Zig cannot do
    /// this itself for a value that a function gets as `anytype`.
    ///
    /// ```zig
    /// const length: Length = .from(.{ .percent = 30 });
    /// ```
    ///
    /// Returns the length. Another value is a compile error.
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
        if (names.len != 1) @compileError("a length has one field, such as .{ .cells = 3 }");

        return @unionInit(Length, names[0], @field(value, names[0]));
    }
};

/// Gives the size of each part. When the parts do not fit, the last ones become
/// smaller first.
///
/// ```zig
/// var sizes: [2]u16 = undefined;
/// split(80, &.{ .{ .cells = 20 }, .fill }, &sizes); // 20 and 60
/// ```
pub fn split(
    /// The number of cells to divide.
    total: u16,
    /// One length for each part.
    lengths: []const Length,
    /// Gets one size for each part. Asserts that it has the length of `lengths`.
    sizes: []u16,
) void {
    std.debug.assert(lengths.len == sizes.len);
    var fixed: u64 = 0;
    var flexible: u64 = 0;
    for (lengths, sizes) |length, *size| {
        size.* = switch (length) {
            .cells, .min => |cells| cells,
            .percent => |percent| @intCast(@as(u32, total) * @min(percent, 100) / 100),
            .fill => 0,
        };
        fixed += size.*;
        switch (length) {
            .cells, .percent => {},
            .min, .fill => flexible += 1,
        }
    }

    var rest: u64 = total -| fixed;
    var left: u16 = total;
    for (lengths, sizes) |length, *size| {
        var want: u64 = size.*;
        switch (length) {
            .cells, .percent => {},
            .min, .fill => {
                // The first parts get the cells that do not divide.
                const share = (rest + flexible - 1) / flexible;
                want += share;
                rest -= share;
                flexible -= 1;
            },
        }
        size.* = @intCast(@min(want, left));
        left -= size.*;
    }
}
