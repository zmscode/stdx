//! Pure code that reads events from the bytes of a terminal in raw mode.
//! `Input` reads a file and calls it.
//!
//! ```zig
//! var parser: stdx.Io.Terminal.Parser = .{};
//! // The arrow up key, with Ctrl.
//! const parsed = parser.parse("\x1b[1;5A").?;
//! std.debug.assert(parsed.event.?.key.is(.with(.up, .{ .ctrl = true })));
//! ```

const std = @import("std");
const Position = @import("../terminal.zig").Position;

// docs:context var key: Key = undefined;
// docs:context var saveFile: *const fn () anyerror!void = undefined;
// docs:context var word_left: *const fn () void = undefined;
// docs:context var openPalette: *const fn () void = undefined;
// docs:context var showHelp: *const fn () void = undefined;
// docs:context var selectWord: *const fn () void = undefined;
// docs:context var selected: usize = undefined;
// docs:context var offset: usize = undefined;
// docs:context var openMenu: *const fn (stdx.Io.Terminal.Position) void = undefined;
// docs:context var theme: stdx.Io.Terminal.Theme = undefined;
// docs:context var onKey: *const fn (Key) anyerror!void = undefined;
// docs:context var field: stdx.Io.Terminal.TextField = undefined;
// docs:context var bytes: []const u8 = undefined;
// docs:context var start: usize = 0;

/// The keys that were down with a key or a mouse button. The order of the bits is
/// that of the escape codes.
///
/// ```zig
/// const mods: stdx.Io.Terminal.Modifiers = .{ .ctrl = true, .shift = true };
/// ```
pub const Modifiers = packed struct(u4) {
    /// Shift. A typed letter does not have it: Shift and `a` is the letter `A`.
    shift: bool = false,
    /// Alt, or Option on macOS.
    alt: bool = false,
    /// Ctrl.
    ctrl: bool = false,
    /// Super: Command on macOS, or the Windows key. Only a terminal with extended
    /// keys sends it, and the system takes many of its shortcuts.
    super: bool = false,
};

/// Which key.
///
/// ```zig
/// // The key that `Key.with` takes.
/// const code: stdx.Io.Terminal.Code = .{ .function = 5 };
/// ```
pub const Code = union(enum) {
    /// A character, as a Unicode code point.
    char: u21,
    /// F1 is 1.
    function: u8,
    /// Enter or Return.
    enter,
    /// Tab.
    tab,
    /// The key that removes the character before the cursor.
    backspace,
    /// Escape.
    escape,
    /// Insert.
    insert,
    /// The key that removes the character after the cursor.
    delete,
    /// Arrow up.
    up,
    /// Arrow down.
    down,
    /// Arrow left.
    left,
    /// Arrow right.
    right,
    /// Home.
    home,
    /// End.
    end,
    /// Page up.
    page_up,
    /// Page down.
    page_down,
};

/// A key and its modifiers.
///
/// ```zig
/// const save: stdx.Io.Terminal.Key = .ctrl('s');
/// if (key.is(save)) try saveFile();
/// ```
pub const Key = struct {
    /// Which key.
    code: Code,
    /// The keys that were down with it.
    mods: Modifiers = .{},

    /// Enter, with no modifier.
    pub const enter: Key = .{ .code = .enter };
    /// Tab, with no modifier.
    pub const tab: Key = .{ .code = .tab };
    /// Backspace, with no modifier.
    pub const backspace: Key = .{ .code = .backspace };
    /// Escape, with no modifier.
    pub const escape: Key = .{ .code = .escape };
    /// Insert, with no modifier.
    pub const insert: Key = .{ .code = .insert };
    /// Delete, with no modifier.
    pub const delete: Key = .{ .code = .delete };
    /// Arrow up, with no modifier.
    pub const up: Key = .{ .code = .up };
    /// Arrow down, with no modifier.
    pub const down: Key = .{ .code = .down };
    /// Arrow left, with no modifier.
    pub const left: Key = .{ .code = .left };
    /// Arrow right, with no modifier.
    pub const right: Key = .{ .code = .right };
    /// Home, with no modifier.
    pub const home: Key = .{ .code = .home };
    /// End, with no modifier.
    pub const end: Key = .{ .code = .end };
    /// Page up, with no modifier.
    pub const page_up: Key = .{ .code = .page_up };
    /// Page down, with no modifier.
    pub const page_down: Key = .{ .code = .page_down };

    /// A character with no modifier.
    ///
    /// ```zig
    /// if (key.is(.char('q'))) return;
    /// ```
    pub fn char(
        /// The code point.
        point: u21,
    ) Key {
        return .{ .code = .{ .char = point } };
    }

    /// A character with Ctrl.
    ///
    /// ```zig
    /// if (key.is(.ctrl('c'))) return;
    /// ```
    pub fn ctrl(
        /// The code point. For a letter, use the small letter.
        point: u21,
    ) Key {
        return .{ .code = .{ .char = point }, .mods = .{ .ctrl = true } };
    }

    /// A character with Alt.
    ///
    /// ```zig
    /// if (key.is(.alt('b'))) word_left();
    /// ```
    pub fn alt(
        /// The code point.
        point: u21,
    ) Key {
        return .{ .code = .{ .char = point }, .mods = .{ .alt = true } };
    }

    /// A character with Super.
    ///
    /// ```zig
    /// if (key.is(.super('k'))) openPalette();
    /// ```
    pub fn super(
        /// The code point.
        point: u21,
    ) Key {
        return .{ .code = .{ .char = point }, .mods = .{ .super = true } };
    }

    /// A function key with no modifier.
    ///
    /// ```zig
    /// if (key.is(.function(1))) showHelp();
    /// ```
    pub fn function(
        /// F1 is 1.
        number: u8,
    ) Key {
        return .{ .code = .{ .function = number } };
    }

    /// Any key with any modifiers.
    ///
    /// ```zig
    /// if (key.is(.with(.left, .{ .ctrl = true, .shift = true }))) selectWord();
    /// ```
    pub fn with(
        /// Which key.
        code: Code,
        /// The modifiers.
        mods: Modifiers,
    ) Key {
        return .{ .code = code, .mods = mods };
    }

    /// Compares the key and all its modifiers.
    ///
    /// ```zig
    /// if (key.is(.up)) selected -|= 1;
    /// ```
    ///
    /// Returns `true` when both are the same.
    pub fn is(
        /// The key that the user pressed.
        key: Key,
        /// The key to find.
        other: Key,
    ) bool {
        return std.meta.eql(key, other);
    }
};

/// What a mouse did.
///
/// ```zig
/// // A click selects the row below the pointer.
/// if (mouse.action == .press and mouse.button == .left) selected = mouse.position.row;
/// ```
pub const Mouse = struct {
    /// The cell below the pointer.
    position: Position,
    /// What occurred.
    action: Action,
    /// The button, or `.none` for the wheel and for a move with no button down.
    button: Button,
    /// The keys that were down. A terminal does not send Super with the mouse.
    mods: Modifiers = .{},

    /// What occurred.
    ///
    /// ```zig
    /// if (mouse.action == .scroll_down) offset += 3;
    /// ```
    pub const Action = enum {
        /// A button went down.
        press,
        /// A button came up.
        release,
        /// The pointer moved with a button down.
        drag,
        /// The wheel turned away from the user.
        scroll_up,
        /// The wheel turned to the user.
        scroll_down,
        /// The pointer moved with no button down, after `enableMouseMotion`.
        move,
    };

    /// A button of the mouse.
    ///
    /// ```zig
    /// if (mouse.button == .right) openMenu(mouse.position);
    /// ```
    pub const Button = enum {
        /// The main button.
        left,
        /// The wheel, when pressed.
        middle,
        /// The second button.
        right,
        /// No button.
        none,
    };
};

/// Whether the colours of the terminal are light or dark.
///
/// ```zig
/// // Follow the terminal.
/// if (event == .colour_scheme) theme = .of(event.colour_scheme);
/// ```
pub const ColourScheme = enum {
    /// Light text on a dark background.
    dark,
    /// Dark text on a light background.
    light,
};

/// One thing that came from the terminal.
///
/// ```zig
/// switch (event) {
///     .key => |pressed| try onKey(pressed),
///     .text => |text| field.insert(text),
///     .mouse, .resize, .focus, .colour_scheme, .unknown, .wake => {},
/// }
/// ```
pub const Event = union(enum) {
    /// A key.
    key: Key,
    /// The mouse, after `enableMouse`.
    mouse: Mouse,
    /// The window has a new size, when `Input.resize` is set, or after
    /// `enableFeature` with `.resize_reports`. Get it with `windowSizeOr`.
    resize,
    /// The window got or lost the focus, after `enableFeature` with `.focus`.
    /// `true` means that it has it.
    focus: bool,
    /// The colours of the terminal are light or dark, after `enableFeature` with
    /// `.colour_scheme`. It comes at once, and again at each change.
    colour_scheme: ColourScheme,
    /// A part of a paste, after `enablePaste`, or of the clipboard, after
    /// `expectClipboard`. A part does not split a UTF-8 character. The slice is
    /// valid until the parser reads again.
    text: []const u8,
    /// An escape code or a byte that the parser does not know. The slice points
    /// into the bytes that the parser read.
    unknown: []const u8,
    /// Another task has news, and called `Session.wake` or set `Input.wake_flag`.
    wake,
};

/// The result of one step of the parser.
///
/// ```zig
/// const parsed: stdx.Io.Terminal.Parsed = parser.parse(bytes) orelse return;
/// // Go past the bytes of this step.
/// bytes = bytes[parsed.len..];
/// ```
pub const Parsed = struct {
    /// The event, or `null` for bytes that only start or end a paste.
    event: ?Event,
    /// The number of bytes that the step used. It is more than 0.
    len: usize,
};

/// The longest escape code that the parser reads, in bytes.
pub const sequence_len_max = 32;

/// The escape code that a terminal sends after pasted text.
const paste_end = "\x1b[201~";

/// The start of the answer of a terminal that gives its clipboard.
const clipboard_start = "\x1b]52;";

/// The longest start of such an answer, up to its data.
const clipboard_header_len_max = 16;

/// The most base64 bytes of the clipboard in one event. It is a multiple of 4.
const clipboard_chunk_len_max = 256;

/// Reads one event at a time. It keeps only the state of a paste and of the
/// clipboard.
///
/// ```zig
/// var parser: stdx.Io.Terminal.Parser = .{};
/// const parsed = parser.parse("q").?; // The key `q`, 1 byte.
/// ```
pub const Parser = struct {
    /// `true` between the start and the end of a paste.
    in_paste: bool = false,
    /// `true` from `expectClipboard` until the answer starts.
    clipboard_pending: bool = false,
    /// `true` in the data of the answer.
    in_clipboard: bool = false,
    /// `true` when the data is not base64. The rest of the answer is dropped.
    clipboard_bad: bool = false,
    /// Holds the text of the last `.text` event of the clipboard, and the start of
    /// a character that the next one completes.
    decoded: [clipboard_chunk_len_max / 4 * 3 + 3]u8 = undefined,
    /// The part of `decoded` that the next event starts with.
    carried_start: u16 = 0,
    /// The number of bytes that wait in `decoded`, from `carried_start`.
    carried_len: u16 = 0,

    /// Tells the parser that the program asked for the clipboard. Only then is
    /// `ESC ] 52 ;` an answer, and not Alt with `]`. Its text comes as `.text`
    /// events, as a paste does.
    ///
    /// ```zig
    /// parser.expectClipboard();
    /// ```
    pub fn expectClipboard(
        /// The parser.
        parser: *Parser,
    ) void {
        parser.clipboard_pending = true;
    }

    /// Reads the first event of `bytes`.
    ///
    /// ```zig
    /// while (parser.parse(bytes[start..])) |parsed| start += parsed.len;
    /// ```
    ///
    /// Returns `null` when `bytes` is empty, or ends before the event does. Then
    /// add more bytes, or call `finish` when no more come.
    pub fn parse(
        /// The parser.
        parser: *Parser,
        /// The bytes that are not read yet. A slice in the event points into them.
        bytes: []const u8,
    ) ?Parsed {
        if (bytes.len == 0) return null;
        if (parser.in_paste) return parser.paste(bytes);
        if (parser.in_clipboard) return parser.clipboard(bytes);
        if (bytes[0] != 0x1b) return plain(bytes);
        if (bytes.len == 1) return null;

        return switch (bytes[1]) {
            '[' => parser.control(bytes),
            ']' => if (parser.clipboard_pending) parser.clipboardStart(bytes) else withAlt(bytes),
            'O' => single(bytes),
            'P' => deviceString(bytes),
            // Two presses of Escape.
            0x1b => keyEvent(.escape, 1),
            // lint:allow switch_else: each other byte came with Alt.
            else => withAlt(bytes),
        };
    }

    /// Reads bytes that no more bytes follow. A lone Escape byte is the key.
    ///
    /// ```zig
    /// const parsed = parser.finish("\x1b");
    /// ```
    ///
    /// Returns an event that uses one or more bytes.
    pub fn finish(
        /// The parser.
        parser: *Parser,
        /// `parse` returned `null` for it. The function asserts that it is not
        /// empty.
        bytes: []const u8,
    ) Parsed {
        std.debug.assert(bytes.len > 0);
        if (parser.in_paste) return .{ .event = .{ .text = bytes }, .len = bytes.len };
        // The answer stopped in the middle.
        if (parser.in_clipboard) {
            parser.in_clipboard = false;

            return unknown(bytes, bytes.len);
        }
        if (bytes.len == 1 and bytes[0] == 0x1b) return keyEvent(.escape, 1);
        // Alt with `[` or `O` looks like the start of an escape code.
        if (bytes.len == 2 and bytes[0] == 0x1b and bytes[1] < 0x80) return keyEvent(.alt(bytes[1]), 2);

        return unknown(bytes, bytes.len);
    }

    /// Reads the start of the answer with the clipboard, such as `ESC ] 52 ; c ;`.
    fn clipboardStart(
        /// The parser, which expects the answer.
        parser: *Parser,
        /// The bytes from the ESC byte. At least 2.
        bytes: []const u8,
    ) ?Parsed {
        const len = @min(bytes.len, clipboard_start.len);
        if (!std.mem.eql(u8, bytes[0..len], clipboard_start[0..len])) return withAlt(bytes);
        const limit = @min(bytes.len, clipboard_header_len_max);
        const end = if (len < clipboard_start.len) null else std.mem.findScalarPos(u8, bytes[0..limit], len, ';');
        const at = end orelse return if (bytes.len < clipboard_header_len_max) null else unknown(bytes, limit);

        parser.clipboard_pending = false;
        parser.in_clipboard = true;
        parser.clipboard_bad = false;
        parser.carried_len = 0;

        return .{ .event = null, .len = at + 1 };
    }

    /// Reads the data of the clipboard in base64, up to `BEL` or `ESC \`. It
    /// returns `null` when it needs more bytes.
    fn clipboard(
        /// The parser, in an answer.
        parser: *Parser,
        /// The bytes that are not read yet. Not empty.
        bytes: []const u8,
    ) ?Parsed {
        const limit = @min(bytes.len, clipboard_chunk_len_max);
        const end = for (bytes[0..limit], 0..) |byte, index| {
            // `BEL`, `ESC` or a key that the user typed, which is not base64.
            if (!isBase64(byte)) break index;
        } else null;

        if (end == 0) {
            if (bytes[0] == 0x1b and bytes.len < 2) return null;
            const is_string_end = bytes[0] == 0x1b and bytes[1] == '\\';
            const len: usize = if (bytes[0] == 0x07) 1 else if (is_string_end) 2 else 0;
            // Bytes that are still carried are not a whole character, so they go.
            parser.in_clipboard = false;
            // Another code cut the answer. It is read as usual.
            if (len == 0) return parser.parse(bytes);

            return .{ .event = null, .len = len };
        }

        // Without an end yet, take whole groups of 4 bytes only.
        const len = end orelse limit - limit % 4;
        if (len == 0) return null;

        return parser.decode(bytes[0..len]);
    }

    /// Decodes a part of the data into a `.text` event.
    fn decode(
        /// The parser.
        parser: *Parser,
        /// Base64, at most `clipboard_chunk_len_max` bytes.
        data: []const u8,
    ) Parsed {
        const nothing: Parsed = .{ .event = null, .len = data.len };
        if (parser.clipboard_bad) return nothing;

        const carried = parser.carried_len;
        @memmove(parser.decoded[0..carried], parser.decoded[parser.carried_start..][0..carried]);
        const decoder = std.base64.standard_no_pad.Decoder;
        const source = std.mem.trimEnd(u8, data, "=");
        const size = decoder.calcSizeForSlice(source) catch return parser.spoil(nothing);
        decoder.decode(parser.decoded[carried..][0..size], source) catch return parser.spoil(nothing);

        const total = carried + size;
        const whole = wholeLen(parser.decoded[0..total]);
        parser.carried_start = @intCast(whole);
        parser.carried_len = @intCast(total - whole);
        if (whole == 0) return nothing;

        return .{ .event = .{ .text = parser.decoded[0..whole] }, .len = data.len };
    }

    /// Drops the rest of an answer that is not base64.
    fn spoil(
        /// The parser.
        parser: *Parser,
        /// What to return.
        parsed: Parsed,
    ) Parsed {
        parser.clipboard_bad = true;
        parser.carried_len = 0;

        return parsed;
    }

    /// Reads pasted text, up to the end code of the paste. It returns `null` when
    /// `bytes` holds only a start of the end code.
    fn paste(
        /// The parser, in a paste.
        parser: *Parser,
        /// The bytes that are not read yet. Not empty.
        bytes: []const u8,
    ) ?Parsed {
        if (std.mem.find(u8, bytes, paste_end)) |at| {
            if (at > 0) return .{ .event = .{ .text = bytes[0..at] }, .len = at };
            parser.in_paste = false;

            return .{ .event = null, .len = paste_end.len };
        }

        // Keep the start of an end code for the next bytes.
        var held: usize = @min(bytes.len, paste_end.len - 1);
        while (held > 0 and !std.mem.endsWith(u8, bytes, paste_end[0..held])) held -= 1;
        // Keep the start of a character too, so that no text has a part of one.
        const len = wholeLen(bytes[0 .. bytes.len - held]);
        if (len == 0) return null;

        return .{ .event = .{ .text = bytes[0..len] }, .len = len };
    }

    /// Reads an escape code that starts with `ESC [`. It returns `null` when the
    /// code is not complete.
    fn control(
        /// The parser.
        parser: *Parser,
        /// The bytes from the ESC byte. At least 2.
        bytes: []const u8,
    ) ?Parsed {
        const limit = @min(bytes.len, sequence_len_max);
        for (bytes[2..limit], 2..) |byte, index| {
            switch (byte) {
                0x20...0x3f => {},
                0x40...0x7e => return parser.sequence(bytes[0 .. index + 1]),
                // lint:allow switch_else: no other byte can be in an escape code.
                else => return unknown(bytes, index),
            }
        }

        return if (bytes.len < sequence_len_max) null else unknown(bytes, sequence_len_max);
    }

    /// Reads a whole escape code that starts with `ESC [`.
    fn sequence(
        /// The parser. The start of a paste changes it.
        parser: *Parser,
        /// The escape code, from `ESC [` to its final byte.
        code: []const u8,
    ) Parsed {
        const final = code[code.len - 1];
        var body = code[2 .. code.len - 1];
        if (report(body, final)) |event| return .{ .event = event, .len = code.len };
        const is_mouse = body.len > 0 and body[0] == '<';
        if (is_mouse) body = body[1..];

        const values = numbers(body) orelse return unknown(code, code.len);
        if (is_mouse) return mouse(code, values, final);
        if (final == '~' and values[0] == 200) {
            parser.in_paste = true;
            return .{ .event = null, .len = code.len };
        }
        const found = keyCode(values[0], final) orelse return unknown(code, code.len);
        var mods = modifiers(values[1]);
        if (final == 'Z') mods.shift = true;

        return keyEvent(.with(found, mods), code.len);
    }
};

/// Reads the reports that a terminal sends of its own: focus, colour scheme and
/// window size. It returns `null` for each other code.
fn report(
    /// The bytes between `ESC [` and the final byte.
    body: []const u8,
    /// The final byte.
    final: u8,
) ?Event {
    if (body.len == 0 and final == 'I') return .{ .focus = true };
    if (body.len == 0 and final == 'O') return .{ .focus = false };
    if (final == 'n' and std.mem.eql(u8, body, "?997;1")) return .{ .colour_scheme = .dark };
    if (final == 'n' and std.mem.eql(u8, body, "?997;2")) return .{ .colour_scheme = .light };
    // The size comes with pixels too. The program asks the system for the cells.
    if (final == 't' and std.mem.startsWith(u8, body, "48;")) return .resize;

    return null;
}

/// The first 3 numbers of an escape code. A number that is not there is 0. The
/// parts after `:` are details that the parser does not use. It returns `null`
/// when a part is not a number that fits in 32 bits.
fn numbers(
    /// The numbers of an escape code, with `;` between them.
    body: []const u8,
) ?[3]u32 {
    var values: [3]u32 = @splat(0);
    var parts = std.mem.splitScalar(u8, body, ';');
    for (&values) |*value| {
        const part = parts.next() orelse break;
        const first = part[0 .. std.mem.findScalar(u8, part, ':') orelse part.len];
        if (first.len == 0) continue;
        value.* = std.fmt.parseInt(u32, first, 10) catch return null;
    }

    return values;
}

/// The number in an escape code is 1 more than the bits of the modifiers. Bits
/// above Super are states such as Caps Lock.
fn modifiers(
    /// The number from the escape code. 0 and 1 mean no modifier.
    value: u32,
) Modifiers {
    return @bitCast(@as(u4, @truncate(value -| 1)));
}

/// Gives the key of an escape code, or `null` when the code is not a key.
fn keyCode(
    /// The first number of the code, or 0.
    first: u32,
    /// The final byte of the code.
    final: u8,
) ?Code {
    return switch (final) {
        'A' => .up,
        'B' => .down,
        'C' => .right,
        'D' => .left,
        'H' => .home,
        'F' => .end,
        'Z' => .tab,
        'P' => .{ .function = 1 },
        'Q' => .{ .function = 2 },
        // A report of the cursor position also ends in `R`.
        'R' => if (first <= 1) .{ .function = 3 } else null,
        'S' => .{ .function = 4 },
        '~' => tildeCode(first),
        'u' => pointCode(first),
        // lint:allow switch_else: each other final byte is not a key.
        else => null,
    };
}

/// The length of `bytes` without a character that is not complete at its end.
fn wholeLen(
    /// Text in UTF-8.
    bytes: []const u8,
) usize {
    // The first byte of a character is at most 4 bytes from its end.
    // `@min` with 3 gives a `u2`, which cannot hold 4.
    const back_max: usize = @min(bytes.len, 3);
    for (1..back_max + 1) |back| {
        const byte = bytes[bytes.len - back];
        if (byte & 0xc0 == 0x80) continue;
        const need = std.unicode.utf8ByteSequenceLength(byte) catch break;

        return if (need > back) bytes.len - back else bytes.len;
    }

    return bytes.len;
}

/// Tells if `byte` can be a part of base64.
fn isBase64(
    /// One byte.
    byte: u8,
) bool {
    return std.ascii.isAlphanumeric(byte) or byte == '+' or byte == '/' or byte == '=';
}

/// Gives the key of a code that ends in `~`, or `null`.
fn tildeCode(
    /// The first number of the code.
    number: u32,
) ?Code {
    return switch (number) {
        1, 7 => .home,
        2 => .insert,
        3 => .delete,
        4, 8 => .end,
        5 => .page_up,
        6 => .page_down,
        11...15 => .{ .function = @intCast(number - 10) },
        17...21 => .{ .function = @intCast(number - 11) },
        23, 24 => .{ .function = @intCast(number - 12) },
        // lint:allow switch_else: each other number is not a key.
        else => null,
    };
}

/// The key of an extended key code, which gives a code point. It returns `null`
/// for a code point that is not a key.
fn pointCode(
    /// The code point that the terminal sent.
    point: u32,
) ?Code {
    return switch (point) {
        9 => .tab,
        13 => .enter,
        27 => .escape,
        127 => .backspace,
        // Unicode keeps this range for private use. Terminals put keys such as
        // Caps Lock there.
        0...8, 10...12, 14...26, 28...31, 0xd800...57398, 57427...0xf8ff => null,
        // The keys of the number pad, in this range.
        57399...57408 => .{ .char = @intCast('0' + point - 57399) },
        57409 => .{ .char = '.' },
        57410 => .{ .char = '/' },
        57411 => .{ .char = '*' },
        57412 => .{ .char = '-' },
        57413 => .{ .char = '+' },
        57414 => .enter,
        57415 => .{ .char = '=' },
        57416 => .{ .char = ',' },
        57417 => .left,
        57418 => .right,
        57419 => .up,
        57420 => .down,
        57421 => .page_up,
        57422 => .page_down,
        57423 => .home,
        57424 => .end,
        57425 => .insert,
        57426 => .delete,
        // lint:allow switch_else: each other code point is a character.
        else => if (point <= 0x10ffff) .{ .char = @intCast(point) } else null,
    };
}

/// Reads `ESC [ < button ; column ; row M`, or `m` for a release. A code that
/// makes no sense is `.unknown`.
fn mouse(
    /// The whole escape code.
    code: []const u8,
    /// The button bits, the column and the row. The column and the row count from 1.
    values: [3]u32,
    /// `M`, or `m` for a release.
    final: u8,
) Parsed {
    const bits, const column, const row = values;
    const is_known = (final == 'M' or final == 'm') and bits < 128 and
        column >= 1 and column <= 65536 and row >= 1 and row <= 65536;
    if (!is_known) return unknown(code, code.len);

    const button: Mouse.Button = switch (@as(u2, @truncate(bits))) {
        0 => .left,
        1 => .middle,
        2 => .right,
        3 => .none,
    };
    const is_wheel = bits & 64 != 0;
    // The wheel can also turn to a side, which the parser does not report.
    if (is_wheel and button != .left and button != .middle) return unknown(code, code.len);
    const is_motion = bits & 32 != 0;
    // Only a pointer that moves can have no button.
    if (!is_wheel and button == .none and !is_motion) return unknown(code, code.len);

    var action: Mouse.Action = if (is_motion) .drag else .press;
    if (is_motion and button == .none) action = .move;
    if (final == 'm') action = .release;
    if (is_wheel) action = if (button == .left) .scroll_up else .scroll_down;

    return .{ .len = code.len, .event = .{ .mouse = .{
        .position = .{ .row = @intCast(row - 1), .column = @intCast(column - 1) },
        .action = action,
        .button = if (is_wheel) .none else button,
        .mods = .{ .shift = bits & 4 != 0, .alt = bits & 8 != 0, .ctrl = bits & 16 != 0 },
    } } };
}

/// Reads `ESC O` and one byte, which some terminals send for arrows and F1 to F4.
fn single(
    /// The bytes from `ESC O`.
    bytes: []const u8,
) ?Parsed {
    if (bytes.len < 3) return null;
    const code: ?Code = switch (bytes[2]) {
        'M' => .enter,
        'R' => .{ .function = 3 },
        // lint:allow switch_else: the other bytes are as after `ESC [`.
        else => |final| if (final == 'Z') null else keyCode(0, final),
    };

    return keyEvent(.with(code orelse return unknown(bytes, 3), .{}), 3);
}

/// An answer of the terminal that starts with `ESC P`, such as one that came too
/// late for `Capabilities`. Else it is Alt with Shift and P.
fn deviceString(
    /// The bytes from `ESC P`.
    bytes: []const u8,
) ?Parsed {
    if (bytes.len < 3) return null;
    if (std.mem.findScalar(u8, ">01", bytes[2]) == null) return withAlt(bytes);
    if (bytes.len < 4) return null;
    if (std.mem.findScalar(u8, "|$+", bytes[3]) == null) return withAlt(bytes);
    if (std.mem.find(u8, bytes, "\x1b\\")) |end| return unknown(bytes, end + 2);

    return if (bytes.len < sequence_len_max) null else unknown(bytes, sequence_len_max);
}

/// Reads a key that came after an Escape byte, which means Alt. When no key
/// follows, the Escape byte is the Escape key.
fn withAlt(
    /// The bytes from the ESC byte. At least 2.
    bytes: []const u8,
) ?Parsed {
    var parsed = plain(bytes[1..]) orelse return null;
    if (parsed.event.? != .key) return keyEvent(.escape, 1);
    parsed.event.?.key.mods.alt = true;
    parsed.len += 1;

    return parsed;
}

/// Reads a key that is not an escape code.
fn plain(
    /// The bytes of the key and after. Not empty.
    bytes: []const u8,
) ?Parsed {
    const byte = bytes[0];
    return switch (byte) {
        '\r' => keyEvent(.enter, 1),
        '\t' => keyEvent(.tab, 1),
        0x7f => keyEvent(.backspace, 1),
        0 => keyEvent(.ctrl(' '), 1),
        1...8, 10...12, 14...26 => keyEvent(.ctrl('a' + @as(u21, byte) - 1), 1),
        0x1b => keyEvent(.escape, 1),
        0x1c...0x1f => keyEvent(.ctrl('\\' + @as(u21, byte) - 0x1c), 1),
        // lint:allow switch_else: each other byte is the start of a character.
        else => character(bytes),
    };
}

/// Reads one UTF-8 character. It returns `null` when the character is not
/// complete.
fn character(
    /// The bytes of the character and after. Not empty.
    bytes: []const u8,
) ?Parsed {
    const len = std.unicode.utf8ByteSequenceLength(bytes[0]) catch return unknown(bytes, 1);
    if (bytes.len < len) {
        for (bytes[1..]) |byte| {
            if (byte & 0xc0 != 0x80) return unknown(bytes, 1);
        }
        return null;
    }
    const point = std.unicode.utf8Decode(bytes[0..len]) catch return unknown(bytes, 1);

    return keyEvent(.char(point), len);
}

/// Makes the result for a key.
fn keyEvent(
    /// The key.
    value: Key,
    /// The number of bytes that it used.
    len: usize,
) Parsed {
    return .{ .event = .{ .key = value }, .len = len };
}

/// Makes the result for bytes that the parser does not know.
fn unknown(
    /// The bytes. The event points into them.
    bytes: []const u8,
    /// The number of bytes that it used, at most the length of `bytes`.
    len: usize,
) Parsed {
    return .{ .event = .{ .unknown = bytes[0..len] }, .len = len };
}
