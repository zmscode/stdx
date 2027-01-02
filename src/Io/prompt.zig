//! Questions to the person at the terminal. The question goes to stderr, so that
//! stdout stays free for the output of the program.
//!
//! ```zig
//! var buffer: [128]u8 = undefined;
//! const name = try stdx.Io.ask(io, &buffer, "Name?");
//! if (try stdx.Io.confirm(io, "Continue?", .yes)) try start(name);
//! ```

const std = @import("std");
const Io = std.Io;
const Input = @import("Terminal/input/Input.zig");
const RawMode = @import("Terminal/input/RawMode.zig");
const parser = @import("Terminal/input/input_parser.zig");

// docs:context var start: *const fn ([]const u8) anyerror!void = undefined;
// docs:context var delete: *const fn () anyerror!void = undefined;
// docs:context var nextEvent: *const fn () anyerror!stdx.Io.Terminal.Event = undefined;
// docs:context var out: *std.Io.Writer = undefined;
// docs:context var buffer: [128]u8 = undefined;

/// How many wrong answers `confirm` and `choose` permit.
const attempts_max = 3;

/// The longest answer to `confirm` and `choose`, in bytes.
const short_len_max = 64;

/// The answer that an empty line gives.
///
/// ```zig
/// // Enter alone does not delete.
/// const is_agreed = try stdx.Io.confirm(io, "Delete?", .no);
/// ```
pub const Default = enum {
    /// An empty line is yes.
    yes,
    /// An empty line is no.
    no,
};

/// Why there is no answer.
pub const PromptError = Io.Cancelable || error{
    /// The input ended, for example when no person is there to answer.
    EndOfInput,
    /// The answer is longer than the buffer.
    AnswerTooLong,
    /// The answers were wrong too many times.
    InvalidAnswer,
    /// The input cannot be read.
    ReadFailed,
    /// The question cannot be written.
    WriteFailed,
};

/// Why `password` has no answer.
pub const PasswordError = PromptError || RawMode.EnableError || error{
    /// The person pressed Ctrl-C.
    Interrupted,
};

/// Asks for one line of text.
///
/// ```zig
/// var buffer: [128]u8 = undefined;
/// const name = try stdx.Io.ask(io, &buffer, "Name?");
/// ```
///
/// Returns the line, without its end, in `buffer`. It can be empty. It blocks
/// until the line or the input ends. With a `\r\n` line end, `\r` also needs one
/// byte of `buffer` while it reads.
///
/// Errors: see `PromptError`.
pub fn ask(
    /// Does the reads and writes.
    io: Io,
    /// Receives the answer.
    buffer: []u8,
    /// The question, on one line.
    question: []const u8,
) PromptError![]u8 {
    var streams: Streams = .init(io);

    return askFrom(streams.reader(), &streams.out.interface, buffer, question) catch |err|
        return streams.cause(err);
}

/// Asks a question that has the answer yes or no.
///
/// ```zig
/// if (try stdx.Io.confirm(io, "Delete 3 files?", .no)) try delete();
/// ```
///
/// Returns `true` for `y` or `yes`, and `false` for `n` or `no`, in each letter
/// case. An empty line gives `default`. It asks at most 3 times. An answer of more
/// than 64 bytes gives `error.AnswerTooLong`.
///
/// Errors: see `PromptError`. No input is an error, and not `default`, so that a
/// script does not agree by accident.
pub fn confirm(
    /// Does the reads and writes.
    io: Io,
    /// The question, on one line.
    question: []const u8,
    /// The answer of an empty line.
    default: Default,
) PromptError!bool {
    var streams: Streams = .init(io);

    return confirmFrom(streams.reader(), &streams.out.interface, question, default) catch |err|
        return streams.cause(err);
}

/// Asks the person to select one item of a list, by its number.
///
/// ```zig
/// const colours = [_][]const u8{ "red", "green" };
/// const picked = colours[try stdx.Io.choose(io, "Colour?", &colours)];
/// ```
///
/// Returns the index of the item. It asks for the number at most 3 times. An
/// answer of more than 64 bytes gives `error.AnswerTooLong`. An empty `items`
/// stops the program in Debug and ReleaseSafe.
///
/// Errors: see `PromptError`.
pub fn choose(
    /// Does the reads and writes.
    io: Io,
    /// The question, on one line.
    question: []const u8,
    /// The items. There must be one or more.
    items: []const []const u8,
) PromptError!usize {
    var streams: Streams = .init(io);

    return chooseFrom(streams.reader(), &streams.out.interface, question, items) catch |err|
        return streams.cause(err);
}

/// Asks for a secret, and does not show what the person types. When stdin is not
/// a terminal, it reads one line, so that a script can give the secret.
///
/// Fill the buffer with zeros after use, with `std.crypto.secureZero`.
///
/// ```zig
/// var buffer: [128]u8 = undefined;
/// defer std.crypto.secureZero(u8, &buffer);
/// const secret = try stdx.Io.password(io, &buffer, "Password:");
/// ```
///
/// Returns the secret in `buffer`. On a terminal, Backspace removes a character,
/// Ctrl-U removes all, Enter ends, Ctrl-C gives `error.Interrupted`, and Ctrl-D
/// on an empty secret gives `error.EndOfInput`.
///
/// Errors: see `PasswordError`.
pub fn password(
    /// Does the reads and writes.
    io: Io,
    /// Receives the secret.
    buffer: []u8,
    /// The question, on one line.
    question: []const u8,
) PasswordError![]u8 {
    const stdin: Io.File = .stdin();
    if (!try stdin.isTty(io)) return ask(io, buffer, question);

    var streams: Streams = .init(io);
    const out = &streams.out.interface;
    const raw = try RawMode.enable(io, stdin, .{});
    defer raw.disable(io);
    out.print("{s} ", .{question}) catch return error.WriteFailed;

    var input_buffer: [256]u8 = undefined;
    defer std.crypto.secureZero(u8, &input_buffer);
    var input: Input = .init(stdin, &input_buffer);
    var secret: Secret = .{ .buffer = buffer };
    while (!secret.is_done) {
        const event = input.next(io) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            // lint:allow switch_else: each other read error has one cause here.
            else => return error.ReadFailed,
        };
        try secret.take(event orelse return error.EndOfInput);
    }
    out.writeAll("\n") catch return error.WriteFailed;

    return buffer[0..secret.len];
}

/// As `ask`, with your reader and writer. Use it in tests.
///
/// ```zig
/// var in: std.Io.Reader = .fixed("Ana\n");
/// const name = try askFrom(&in, out, &buffer, "Name?");
/// ```
///
/// Returns and fails as `ask` does.
pub fn askFrom(
    /// Gives the answer.
    in: *Io.Reader,
    /// Gets the question.
    out: *Io.Writer,
    /// Receives the answer.
    buffer: []u8,
    /// The question.
    question: []const u8,
) PromptError![]u8 {
    out.print("{s} ", .{question}) catch return error.WriteFailed;
    out.flush() catch return error.WriteFailed;

    return readLine(in, buffer);
}

/// As `confirm`, with your reader and writer. Use it in tests.
///
/// ```zig
/// var in: std.Io.Reader = .fixed("y\n");
/// const is_agreed = try confirmFrom(&in, out, "Continue?", .no);
/// ```
///
/// Returns and fails as `confirm` does.
pub fn confirmFrom(
    /// Gives the answer.
    in: *Io.Reader,
    /// Gets the question.
    out: *Io.Writer,
    /// The question.
    question: []const u8,
    /// The answer of an empty line.
    default: Default,
) PromptError!bool {
    const hint = if (default == .yes) "[Y/n]" else "[y/N]";
    var buffer: [short_len_max]u8 = undefined;

    for (0..attempts_max) |_| {
        out.print("{s} {s} ", .{ question, hint }) catch return error.WriteFailed;
        out.flush() catch return error.WriteFailed;
        const answer = std.mem.trim(u8, try readLine(in, &buffer), " \t");
        if (answer.len == 0) return default == .yes;
        if (isWord(answer, &.{ "y", "yes" })) return true;
        if (isWord(answer, &.{ "n", "no" })) return false;
    }

    return error.InvalidAnswer;
}

/// As `choose`, with your reader and writer. Use it in tests.
///
/// ```zig
/// var in: std.Io.Reader = .fixed("2\n");
/// const index = try chooseFrom(&in, out, "Colour?", &.{ "red", "green" });
/// ```
///
/// Returns and fails as `choose` does.
pub fn chooseFrom(
    /// Gives the answer.
    in: *Io.Reader,
    /// Gets the question.
    out: *Io.Writer,
    /// The question.
    question: []const u8,
    /// The items.
    items: []const []const u8,
) PromptError!usize {
    std.debug.assert(items.len > 0);
    out.print("{s}\n", .{question}) catch return error.WriteFailed;
    for (items, 1..) |item, number| {
        out.print("  {d}) {s}\n", .{ number, item }) catch return error.WriteFailed;
    }
    var buffer: [short_len_max]u8 = undefined;

    for (0..attempts_max) |_| {
        out.print("Number (1 to {d}): ", .{items.len}) catch return error.WriteFailed;
        out.flush() catch return error.WriteFailed;
        const answer = std.mem.trim(u8, try readLine(in, &buffer), " \t");
        const number = std.fmt.parseInt(usize, answer, 10) catch continue;
        if (number >= 1 and number <= items.len) return number - 1;
    }

    return error.InvalidAnswer;
}

/// The secret that a person types.
///
/// ```zig
/// var buffer: [128]u8 = undefined;
/// var secret: Secret = .{ .buffer = &buffer };
/// // Give each event of the keyboard to `take`, until Enter.
/// while (!secret.is_done) try secret.take(try nextEvent());
/// ```
pub const Secret = struct {
    /// Receives the secret.
    buffer: []u8,
    /// The number of bytes of the secret.
    len: usize = 0,
    /// `true` after Enter.
    is_done: bool = false,

    /// Applies one event of the keyboard.
    ///
    /// ```zig
    /// var secret: Secret = .{ .buffer = &buffer };
    /// try secret.take(.{ .key = .char('a') });
    /// ```
    ///
    /// Errors: see `PasswordError`.
    pub fn take(
        /// The secret.
        secret: *Secret,
        /// A key or a paste. Each other event changes nothing.
        event: parser.Event,
    ) PasswordError!void {
        switch (event) {
            .key => |key| try secret.press(key),
            .text => |text| try secret.add(text),
            .mouse, .resize, .focus, .colour_scheme, .unknown, .wake => {},
        }
    }

    /// Applies one key to the secret.
    fn press(
        /// The secret.
        secret: *Secret,
        /// The key.
        key: parser.Key,
    ) PasswordError!void {
        if (key.is(.ctrl('c'))) return error.Interrupted;
        if (key.is(.ctrl('d')) and secret.len == 0) return error.EndOfInput;
        if (key.is(.ctrl('u'))) secret.len = 0;
        if (key.is(.enter)) secret.is_done = true;
        if (key.is(.backspace)) secret.removeLast();
        if (key.mods.ctrl or key.mods.alt or key.mods.super) return;
        if (key.code != .char) return;

        var bytes: [4]u8 = undefined;
        // The parser gives only code points that UTF-8 can hold.
        const size = std.unicode.utf8Encode(key.code.char, &bytes) catch return;
        try secret.add(bytes[0..size]);
    }

    /// Adds `text` to the secret, or nothing when it does not fit.
    fn add(
        /// The secret.
        secret: *Secret,
        /// The bytes to add.
        text: []const u8,
    ) PasswordError!void {
        if (text.len > secret.buffer.len - secret.len) return error.AnswerTooLong;
        @memcpy(secret.buffer[secret.len..][0..text.len], text);
        secret.len += text.len;
    }

    /// Removes one character, which can be more than one byte.
    fn removeLast(
        /// The secret.
        secret: *Secret,
    ) void {
        // A byte of the form 10xxxxxx continues a character.
        while (secret.len > 0) {
            secret.len -= 1;
            if (secret.buffer[secret.len] & 0xc0 != 0x80) break;
        }
    }
};

/// The streams of the process. It reads one byte at a time, so that no input for
/// the next question is lost.
const Streams = struct {
    byte: [1]u8,
    in: Io.File.Reader,
    out: Io.File.Writer,
    io: Io,

    /// Makes the streams, with no buffer on stderr.
    fn init(
        /// Does the reads and writes.
        io: Io,
    ) Streams {
        return .{
            .byte = undefined,
            .in = undefined,
            .out = Io.File.stderr().writerStreaming(io, &.{}),
            .io = io,
        };
    }

    /// Makes the reader of stdin. `streams` must not move after this call.
    fn reader(
        /// The streams.
        streams: *Streams,
    ) *Io.Reader {
        streams.in = Io.File.stdin().readerStreaming(streams.io, &streams.byte);

        return &streams.in.interface;
    }

    /// A reader hides a cancel request behind `ReadFailed`.
    fn cause(
        /// The streams.
        streams: *Streams,
        /// The error of the question.
        err: PromptError,
    ) PromptError {
        if (err != error.ReadFailed) return err;
        const failure = streams.in.err orelse return err;

        return if (failure == error.Canceled) error.Canceled else err;
    }
};

/// Reads one line, without `\n` or `\r\n`. A line that is too long is read to
/// its end, and gives `error.AnswerTooLong`.
fn readLine(
    /// Gives the line.
    in: *Io.Reader,
    /// Receives the line.
    buffer: []u8,
) PromptError![]u8 {
    var len: usize = 0;
    var is_ended = false;
    while (!is_ended) {
        const byte = in.takeByte() catch |err| switch (err) {
            error.EndOfStream => if (len == 0) return error.EndOfInput else break,
            error.ReadFailed => return error.ReadFailed,
        };
        is_ended = byte == '\n';
        if (is_ended) continue;
        if (len == buffer.len) {
            // Drop the rest, so that it does not answer the next question.
            _ = in.discardDelimiterInclusive('\n') catch {};
            return error.AnswerTooLong;
        }
        buffer[len] = byte;
        len += 1;
    }
    if (len > 0 and buffer[len - 1] == '\r') len -= 1;

    return buffer[0..len];
}

/// Tells if `answer` is one of `words`, in each letter case.
fn isWord(
    /// The answer.
    answer: []const u8,
    /// The words.
    words: []const []const u8,
) bool {
    for (words) |word| {
        if (std.ascii.eqlIgnoreCase(answer, word)) return true;
    }

    return false;
}
