//! Removes escape codes from text, such as the colours in the output of a program.

const std = @import("std");
const Io = std.Io;

const escape = 0x1b;
const bell = 0x07;

/// Writes `text` without its escape codes. All other bytes stay, also newlines.
///
/// It removes colour and cursor codes (`ESC [`), links and titles (`ESC ]` and
/// the other string codes), and the short codes. A code with no end removes the
/// rest of the text.
///
/// ```zig
/// var result = try stdx.os.run(gpa, io, &.{ "zig", "build", "--color", "on" }, .{});
/// defer result.deinit(gpa);
/// try stdx.Io.Terminal.writeWithoutEscapes(out, result.stderr);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn writeWithoutEscapes(
    /// Gets the plain text.
    out: *Io.Writer,
    /// The text with codes.
    text: []const u8,
) Io.Writer.Error!void {
    var rest = text;
    // Each turn removes at least one byte.
    while (std.mem.findScalar(u8, rest, escape)) |start| {
        try out.writeAll(rest[0..start]);
        rest = rest[start..];
        rest = rest[codeLength(rest)..];
    }
    try out.writeAll(rest);
}

/// The length of the code at the start of `text`, which starts with ESC.
fn codeLength(text: []const u8) usize {
    if (text.len == 1) return 1;

    return switch (text[1]) {
        '[' => controlLength(text),
        ']', 'P', 'X', '^', '_' => stringLength(text),
        else => shortLength(text),
    };
}

/// `ESC [`, parameters, and one final byte from `@` to `~`.
fn controlLength(text: []const u8) usize {
    for (text[2..], 2..) |byte, index| {
        if (byte >= '@' and byte <= '~') return index + 1;
        // A byte that no code has. The code was cut short.
        if (byte < ' ' or byte > '?') return index;
    }
    return text.len;
}

/// A code with text, which ends at a bell or at `ESC \`.
fn stringLength(text: []const u8) usize {
    for (text[2..], 2..) |byte, index| {
        if (byte == bell) return index + 1;
        if (byte == escape and index + 1 < text.len and text[index + 1] == '\\') return index + 2;
    }
    return text.len;
}

/// ESC, bytes from space to `/`, and one final byte.
fn shortLength(text: []const u8) usize {
    for (text[1..], 1..) |byte, index| {
        if (byte < ' ' or byte > '/') {
            return if (byte >= '0' and byte <= '~') index + 1 else index;
        }
    }
    return text.len;
}
