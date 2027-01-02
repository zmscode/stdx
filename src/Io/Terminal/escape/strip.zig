//! Removes escape codes from text, such as the colours in the output of a program.

const std = @import("std");
const Io = std.Io;

// docs:context var out: *std.Io.Writer = undefined;

/// The byte that starts each escape code.
const escape = 0x1b;
/// The byte that can end a code with text.
const bell = 0x07;

/// Writes `text` without its escape codes. All other bytes stay, also newlines.
///
/// It removes colour and cursor codes (`ESC [`), links and titles (`ESC ]` and
/// the other string codes), and the short codes. A code with no end removes the
/// rest of the text. A byte that cannot be in a code ends the code, and stays.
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
fn codeLength(
    /// The text from the ESC byte. Not empty.
    text: []const u8,
) usize {
    if (text.len == 1) return 1;

    return switch (text[1]) {
        '[' => controlLength(text),
        ']', 'P', 'X', '^', '_' => stringLength(text),
        // The keys F1 to F4, and others: one more byte after `O`.
        'O' => if (text.len > 2 and text[2] >= ' ') 3 else 2,
        else => shortLength(text),
    };
}

/// `ESC [`, parameters, and one final byte from `@` to `~`.
fn controlLength(
    /// The text from `ESC [`.
    text: []const u8,
) usize {
    for (text[2..], 2..) |byte, index| {
        if (byte >= '@' and byte <= '~') return index + 1;
        // A byte that no code has. The code was cut short.
        if (byte < ' ' or byte > '?') return index;
    }
    return text.len;
}

/// A code with text, which ends at a bell or at `ESC \`.
fn stringLength(
    /// The text from the ESC byte of the code.
    text: []const u8,
) usize {
    for (text[2..], 2..) |byte, index| {
        if (byte == bell) return index + 1;
        if (byte == escape and index + 1 < text.len and text[index + 1] == '\\') return index + 2;
    }
    return text.len;
}

/// ESC, bytes from space to `/`, and one final byte.
fn shortLength(
    /// The text from the ESC byte. At least 2 bytes.
    text: []const u8,
) usize {
    for (text[1..], 1..) |byte, index| {
        if (byte < ' ' or byte > '/') {
            return if (byte >= '0' and byte <= '~') index + 1 else index;
        }
    }
    return text.len;
}
