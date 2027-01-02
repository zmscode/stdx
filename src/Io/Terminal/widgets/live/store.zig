//! Copies text from the caller into the fixed buffers of a live widget.

const std = @import("std");

// docs:context var entry: struct { bytes: [64]u8, len: u16 } = undefined;
// docs:context var text: []const u8 = "";

/// Copies as much of `text` as fits, and never a part of a UTF-8 character.
///
/// ```zig
/// entry.len = copy(&entry.bytes, text);
/// ```
///
/// Returns the number of bytes that it copied.
pub fn copy(
    /// Gets the bytes.
    buffer: []u8,
    /// Any bytes.
    text: []const u8,
) u16 {
    var len: usize = @min(text.len, buffer.len, std.math.maxInt(u16));
    // A character has at most 3 bytes after its first one.
    for (0..3) |_| {
        if (len == 0 or len == text.len or text[len] & 0xc0 != 0x80) break;
        len -= 1;
    }
    @memcpy(buffer[0..len], text[0..len]);

    return @intCast(len);
}
