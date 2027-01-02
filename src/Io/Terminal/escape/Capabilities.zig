//! What a terminal can do. The environment gives a first guess, and the answers of
//! the terminal to `query` correct it. A terminal that does not answer keeps the
//! guess. `Session` does both.
//!
//! ```zig
//! var capabilities: stdx.Io.Terminal.Capabilities = .fromEnvironment(init.environ_map);
//! try writer.writeAll(stdx.Io.Terminal.Capabilities.query);
//! // Read until `read` returns true, or for a short time.
//! _ = capabilities.read(replies);
//! ```

const std = @import("std");
const ColourDepth = @import("colour_depth.zig").ColourDepth;

// docs:context var init: std.process.Init = undefined;
// docs:context var session: *stdx.Io.Terminal.Session = undefined;
// docs:context var replies: []u8 = undefined;
// docs:context var bytes: []u8 = undefined;
// docs:context var len: usize = undefined;

/// This file is the type itself.
const Capabilities = @This();

/// Which escape code a terminal reads for a notification.
///
/// ```zig
/// const kind = session.capabilities.notifications;
/// try stdx.Io.Terminal.notify(terminal, kind, "check", "2 errors");
/// ```
pub const Notifications = enum {
    /// It shows none.
    none,
    /// OSC 9, as iTerm2, Ghostty and WezTerm.
    iterm,
    /// OSC 777, as foot and rxvt.
    rxvt,
    /// OSC 99, as kitty.
    kitty,
};

/// The most bytes of the name of a terminal.
pub const name_len_max = 64;

/// The codes that ask. Each terminal answers the last one, the device attributes,
/// so its answer comes last.
pub const query = "\x1b[>0q" ++ // The name and the version.
    "\x1b[48;2;1;2;3m\x1bP$qm\x1b\\\x1b[0m" ++ // Does it keep a 24-bit colour?
    "\x1bP+q536d756c78\x1b\\" ++ // `Smulx`, the shapes of underlines.
    "\x1b[?2026$p\x1b[?2027$p\x1b[?2031$p\x1b[?2048$p" ++ // Modes.
    "\x1b[?u" ++ // The kitty keyboard protocol.
    "\x1b[c";

/// Asks if it has the text size code of kitty. It writes a large space at the top
/// left, so send it before `query` on the alternate screen only. The two places
/// of the cursor differ by 2 columns when the terminal has the code.
pub const text_scale_query = "\x1b[H\x1b[?6n\x1b]66;s=2; \x07\x1b[?6n";

/// Text can be larger than a cell, with `Region.printScaled`.
text_scaling: bool = false,
/// The column of the first cursor report of `text_scale_query`.
probe_column: ?u16 = null,
/// The colours that it shows.
colour_depth: ColourDepth = .full,
/// Curly and other underlines, and their colours.
styled_underlines: bool = false,
/// A frame shows in one step.
synchronized_output: bool = false,
/// A joined emoji is one character of 2 cells.
graphemes: bool = false,
/// It tells when the colours change between light and dark.
colour_scheme_reports: bool = false,
/// It reports its size through the input.
resize_reports: bool = false,
/// The extended keys.
kitty_keyboard: bool = false,
/// The code for a notification.
notifications: Notifications = .iterm,
/// `true` after the terminal answered.
answered: bool = false,
/// Room for the name.
name_buffer: [name_len_max]u8 = @splat(0),
/// The bytes of the name.
name_len: usize = 0,

/// Gives the name and the version that the terminal sent.
///
/// ```zig
/// std.log.info("terminal: {s}", .{capabilities.name()});
/// ```
///
/// Returns `""` when it sent none.
pub fn name(
    /// The capabilities.
    capabilities: *const Capabilities,
) []const u8 {
    return capabilities.name_buffer[0..capabilities.name_len];
}

/// Guesses from `TERM`, `TERM_PROGRAM` and `COLORTERM`. The names set the colour
/// depth, the underlines and the notification code only.
///
/// ```zig
/// const capabilities: stdx.Io.Terminal.Capabilities = .fromEnvironment(init.environ_map);
/// ```
///
/// Returns the guess.
pub fn fromEnvironment(
    /// The environment of the program.
    environ: *const std.process.Environ.Map,
) Capabilities {
    var capabilities: Capabilities = .{ .colour_depth = .detect(environ) };
    capabilities.know(environ.get("TERM") orelse "");
    capabilities.know(environ.get("TERM_PROGRAM") orelse "");

    return capabilities;
}

/// Adds what we know about a terminal from its name.
fn know(
    /// The capabilities.
    capabilities: *Capabilities,
    /// A name such as `xterm-kitty`. Only the first `name_len_max` bytes count.
    text: []const u8,
) void {
    var buffer: [name_len_max]u8 = undefined;
    const lower = std.ascii.lowerString(&buffer, text[0..@min(text.len, buffer.len)]);
    for ([_][]const u8{ "ghostty", "kitty", "wezterm", "foot", "iterm", "vte", "contour" }) |known| {
        if (std.mem.find(u8, lower, known) != null) capabilities.styled_underlines = true;
    }
    if (std.mem.find(u8, lower, "kitty") != null) capabilities.notifications = .kitty;
    if (std.mem.find(u8, lower, "foot") != null or std.mem.find(u8, lower, "rxvt") != null) {
        capabilities.notifications = .rxvt;
    }
    if (std.mem.find(u8, lower, "apple_terminal") != null) capabilities.notifications = .none;
}

/// Takes the answers in `bytes`. It passes over other bytes, such as keys that the
/// user typed. A second call with the same bytes changes nothing.
///
/// ```zig
/// if (capabilities.read(replies[0..len])) break;
/// ```
///
/// Returns `true` when the last answer is in `bytes`.
pub fn read(
    /// The capabilities.
    capabilities: *Capabilities,
    /// What the terminal sent after `query`.
    bytes: []const u8,
) bool {
    var replies: Replies = .{ .bytes = bytes };
    var is_done = false;
    // Each call reads all the bytes again, from the first report.
    capabilities.probe_column = null;
    while (replies.next()) |reply| {
        if (!reply.is_answer) continue;
        capabilities.answered = true;
        if (reply.text[1] == 'P') {
            capabilities.readString(reply.text[2 .. reply.text.len - 2]);
        } else if (capabilities.readCode(reply.text[3..])) {
            is_done = true;
        }
    }

    return is_done;
}

/// Moves the bytes that are no answer to the start of `bytes`. They are what the
/// user typed. A report of light or dark stays too, because it is an event. A
/// part of an answer stays at the end, so that the parser reads it with the rest.
///
/// ```zig
/// const typed = bytes[0..stdx.Io.Terminal.Capabilities.keepTyped(bytes)];
/// ```
///
/// Returns the number of those bytes.
pub fn keepTyped(
    /// What the terminal sent.
    bytes: []u8,
) usize {
    var replies: Replies = .{ .bytes = bytes };
    var len: usize = 0;
    while (replies.next()) |reply| {
        if (reply.is_answer and !std.mem.startsWith(u8, reply.text, "\x1b[?997;")) continue;
        @memmove(bytes[len..][0..reply.text.len], reply.text);
        len += reply.text.len;
    }
    const part = bytes[replies.index..];
    @memmove(bytes[len..][0..part.len], part);

    return len + part.len;
}

/// A DCS answer, without its start and end.
fn readString(
    /// The capabilities.
    capabilities: *Capabilities,
    /// The bytes between `ESC P` and `ESC \`.
    body: []const u8,
) void {
    if (std.mem.startsWith(u8, body, ">|")) {
        const text = body[2..@min(body.len, 2 + name_len_max)];
        @memcpy(capabilities.name_buffer[0..text.len], text);
        capabilities.name_len = text.len;
        return capabilities.know(text);
    }
    if (std.mem.startsWith(u8, body, "1+r")) capabilities.styled_underlines = true;
    if (!std.mem.startsWith(u8, body, "1$r")) return;
    // Terminals write the colour with `;` or with `:`.
    for ([_][]const u8{ "48;2;1;2;3", "48:2:1:2:3", "48:2::1:2:3" }) |form| {
        if (std.mem.find(u8, body, form) != null) capabilities.colour_depth = .full;
    }
}

/// A CSI answer, after `ESC [ ?`. Returns `true` for the device attributes.
fn readCode(
    /// The capabilities.
    capabilities: *Capabilities,
    /// The bytes after `ESC [ ?`, with the final byte.
    body: []const u8,
) bool {
    if (body.len == 0) return false;
    const final = body[body.len - 1];
    if (final == 'u') capabilities.kitty_keyboard = true;
    if (final == 'y') capabilities.readMode(body[0 .. body.len - 1]);
    if (final == 'R') capabilities.readCursor(body[0 .. body.len - 1]);

    return final == 'c';
}

/// A report of the cursor, which `text_scale_query` asks for two times.
fn readCursor(
    /// The capabilities.
    capabilities: *Capabilities,
    /// The row, `;` and the column. A page number can follow.
    body: []const u8,
) void {
    var parts = std.mem.splitScalar(u8, body, ';');
    _ = parts.next();
    const column = std.fmt.parseInt(u16, parts.next() orelse "", 10) catch return;
    const first = capabilities.probe_column orelse {
        capabilities.probe_column = column;
        return;
    };
    if (column == @as(u32, first) + 2) capabilities.text_scaling = true;
}

/// The answer for a mode: its number, `;`, its state and `$`.
fn readMode(
    /// The capabilities.
    capabilities: *Capabilities,
    /// The answer without its final byte, such as `2026;1$`.
    body: []const u8,
) void {
    var parts = std.mem.splitAny(u8, body, ";$");
    const mode = std.fmt.parseInt(u16, parts.next() orelse "", 10) catch return;
    const state = std.fmt.parseInt(u8, parts.next() orelse "", 10) catch return;
    // 0 is unknown, and 4 is always off.
    if (state == 0 or state == 4) return;
    if (mode == 2026) capabilities.synchronized_output = true;
    if (mode == 2027) capabilities.graphemes = true;
    if (mode == 2031) capabilities.colour_scheme_reports = true;
    if (mode == 2048) capabilities.resize_reports = true;
}

/// Splits bytes into the answers to `query` and the rest.
const Replies = struct {
    /// What the terminal sent.
    bytes: []const u8,
    /// The index of the first byte that is not read yet.
    index: usize = 0,

    /// One answer, or bytes that are no answer.
    const Reply = struct { text: []const u8, is_answer: bool };

    /// Gives the next answer, or the bytes up to the next escape code. It returns
    /// `null` at the end, and for a part of an answer.
    fn next(
        /// The bytes and the position.
        replies: *Replies,
    ) ?Reply {
        const rest = replies.bytes[replies.index..];
        if (rest.len == 0) return null;
        const end = answerLen(rest);
        // A part of an answer ends the bytes, and `read` passes over it.
        if (end == null and isPart(rest)) return null;
        const len = end orelse plainLen(rest);
        replies.index += len;

        return .{ .text = rest[0..len], .is_answer = end != null };
    }

    /// The length of the whole answer at the start of `rest`, or `null`.
    fn answerLen(
        /// The bytes that are not read yet.
        rest: []const u8,
    ) ?usize {
        if (std.mem.startsWith(u8, rest, "\x1b[?")) {
            for (rest[3..], 3..) |byte, index| {
                if (byte >= '@' and byte <= '~') return index + 1;
            }
            return null;
        }
        if (!isStringStart(rest)) return null;
        const end = std.mem.find(u8, rest, "\x1b\\") orelse return null;

        return end + 2;
    }

    /// Tells if `rest` starts as an answer.
    fn isPart(
        /// The bytes that are not read yet.
        rest: []const u8,
    ) bool {
        return std.mem.startsWith(u8, rest, "\x1b[?") or isStringStart(rest);
    }

    /// Tells if `rest` starts as a DCS answer, which ends at `ESC \`.
    fn isStringStart(
        /// The bytes that are not read yet.
        rest: []const u8,
    ) bool {
        for ([_][]const u8{ "\x1bP>", "\x1bP0", "\x1bP1" }) |start| {
            if (std.mem.startsWith(u8, rest, start)) return true;
        }

        return false;
    }

    /// The bytes up to the next escape code.
    fn plainLen(
        /// The bytes that are not read yet. Not empty.
        rest: []const u8,
    ) usize {
        return std.mem.findScalarPos(u8, rest, 1, 0x1b) orelse rest.len;
    }
};
