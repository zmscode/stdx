//! The links of a `Screen`. A cell holds the number of its link, and the number
//! stays the same from frame to frame, so that a changed link is a changed cell.
//!
//! ```zig
//! const id = table.intern("https://ziglang.org/");
//! std.debug.assert(std.mem.eql(u8, table.get(id), "https://ziglang.org/"));
//! ```

const std = @import("std");

// docs:context var table: *LinkTable = undefined;
// docs:context var out: *std.Io.Writer = undefined;
// docs:context var uri: []const u8 = undefined;
// docs:context var cell: @import("cell.zig").Cell = undefined;

/// The type of this file: the links and their numbers.
const LinkTable = @This();

/// The most links.
pub const links_max = 1024;
/// The most bytes of all links together.
pub const bytes_max = 1 << 16;

/// Where each link starts. The next start ends it.
starts: [links_max + 1]u32 = @splat(0),
/// The text of all links.
bytes: [bytes_max]u8 = undefined,
/// The number of links.
count: u16 = 0,
/// `true` after a link had no room. `Screen.clear` then empties the table.
is_full: bool = false,

/// Keeps a copy of `uri`, once.
///
/// ```zig
/// const id = table.intern(uri);
/// ```
///
/// Returns its number, from 1. It is 0 for an empty text, for a byte that is not
/// printable ASCII, and when there is no room.
pub fn intern(
    /// The table.
    table: *LinkTable,
    /// The link.
    uri: []const u8,
) u16 {
    if (uri.len == 0) return 0;
    for (0..table.count) |index| {
        const id: u16 = @intCast(index + 1);
        if (std.mem.eql(u8, table.get(id), uri)) return id;
    }
    for (uri) |byte| {
        if (!std.ascii.isPrint(byte)) return 0;
    }
    const start = table.starts[table.count];
    if (table.count == links_max or uri.len > bytes_max - start) {
        table.is_full = true;
        return 0;
    }
    @memcpy(table.bytes[start..][0..uri.len], uri);
    table.count += 1;
    table.starts[table.count] = @intCast(start + uri.len);

    return table.count;
}

/// Gives the text of a link. The text stays valid until `reset`.
///
/// ```zig
/// try out.writeAll(table.get(cell.link));
/// ```
///
/// Returns the text. An `id` of 0 stops the program in a safe build. Do not give
/// a number that `intern` did not return.
pub fn get(
    /// The table.
    table: *const LinkTable,
    /// A number from `intern`, not 0.
    id: u16,
) []const u8 {
    return table.bytes[table.starts[id - 1]..table.starts[id]];
}

/// Removes all links. The numbers start again from 1.
///
/// ```zig
/// table.reset();
/// ```
pub fn reset(
    /// The table.
    table: *LinkTable,
) void {
    table.count = 0;
    table.is_full = false;
}
