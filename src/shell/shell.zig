//! Shell words from any bytes, for a program that writes shell text. See shell.md.
//!
//! Adapted from baskingspot/stdx. The `.bash` and `.fish` byte classes are those
//! of direnv. See THIRD_PARTY.md.

const std = @import("std");
const Io = std.Io;

/// The shell that reads the word.
pub const Dialect = enum {
    /// Single quotes, for `sh`, dash, bash and zsh.
    posix,
    /// `$'...'` quoting, for bash and zsh. The output is one line of ASCII.
    bash,
    /// Single quotes of fish.
    fish,
};

/// Writes `bytes` as one word that the shell reads back without a change. A word
/// that is safe without quotes stays as it is, but not in `.fish`.
///
/// A shell word cannot hold a zero byte, so a value with one does not come back.
/// Do not write the word first in a command: `a=b` there sets a variable.
pub fn quote(dialect: Dialect, out: *Io.Writer, bytes: []const u8) Io.Writer.Error!void {
    if (bytes.len == 0) return out.writeAll("''");

    switch (dialect) {
        .posix => try quotePosix(out, bytes),
        .bash => try quoteBash(out, bytes),
        .fish => try quoteFish(out, bytes),
    }
}

test quote {
    var buffer: [32]u8 = undefined;
    var out: Io.Writer = .fixed(&buffer);

    try quote(.posix, &out, "it's");

    try std.testing.expectEqualStrings("'it'\\''s'", out.buffered());
}

fn quotePosix(out: *Io.Writer, bytes: []const u8) Io.Writer.Error!void {
    if (isBarePosix(bytes)) return out.writeAll(bytes);

    try out.writeByte('\'');
    for (bytes) |byte| {
        // A single quote cannot be inside single quotes.
        if (byte == '\'') {
            try out.writeAll("'\\''");
        } else {
            try out.writeByte(byte);
        }
    }
    try out.writeByte('\'');
}

fn isBarePosix(bytes: []const u8) bool {
    // zsh expands a word such as `=ls` to the path of the command.
    if (bytes[0] == '=') return false;

    for (bytes) |byte| {
        const is_bare = std.ascii.isAlphanumeric(byte) or
            std.mem.findScalar(u8, "_@%+=:,./-", byte) != null;
        if (!is_bare) return false;
    }

    return true;
}

fn quoteBash(out: *Io.Writer, bytes: []const u8) Io.Writer.Error!void {
    if (isBareBash(bytes)) return out.writeAll(bytes);

    try out.writeAll("$'");
    for (bytes) |byte| {
        switch (byte) {
            '\'', '\\' => try out.print("\\{c}", .{byte}),
            '\t' => try out.writeAll("\\t"),
            '\n' => try out.writeAll("\\n"),
            '\r' => try out.writeAll("\\r"),
            0x00...0x08, 0x0b, 0x0c, 0x0e...0x1f, 0x7f...0xff => {
                try out.print("\\x{x:0>2}", .{byte});
            },
            else => try out.writeByte(byte),
        }
    }
    try out.writeByte('\'');
}

/// direnv keeps lowercase letters out of this set, so they get quotes.
fn isBareBash(bytes: []const u8) bool {
    for (bytes) |byte| {
        switch (byte) {
            ','...'9', '@'...'Z', '_' => {},
            else => return false,
        }
    }

    return true;
}

/// Fish has no `$'...'`, so an escape for a byte goes between two quoted parts.
fn quoteFish(out: *Io.Writer, bytes: []const u8) Io.Writer.Error!void {
    try out.writeByte('\'');
    for (bytes) |byte| {
        switch (byte) {
            '\'', '\\' => try out.print("\\{c}", .{byte}),
            '\t' => try out.writeAll("'\\t'"),
            '\n' => try out.writeAll("'\\n'"),
            '\r' => try out.writeAll("'\\r'"),
            0x00...0x08, 0x0b, 0x0c, 0x0e...0x1f, 0x7f...0xff => {
                try out.print("'\\X{x:0>2}'", .{byte});
            },
            else => try out.writeByte(byte),
        }
    }
    try out.writeByte('\'');
}
