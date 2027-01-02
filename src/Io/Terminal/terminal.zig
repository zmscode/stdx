//! Text styles, lines and boxes, links, the clipboard, the screen, raw mode and
//! the window size of a terminal. See docs/terminal.md.
//!
//! The functions that write take a `std.Io.Terminal`, which holds the writer and
//! tells if it can read escape codes.
//!
//! ```zig
//! var buffer: [256]u8 = undefined;
//! var stderr = try io.lockStderr(&buffer, null);
//! defer io.unlockStderr();
//! const terminal = stderr.terminal();
//!
//! // A red, bold word, when the terminal permits it.
//! try stdx.Io.Terminal.writeStyled(terminal, .{ .foreground = .{ .basic = .red }, .bold = true }, "error");
//! ```

const builtin = @import("builtin");
const std = @import("std");
const Io = std.Io;

pub const RawMode = @import("input/RawMode.zig");
pub const Input = @import("input/Input.zig");
pub const draw = @import("widgets/draw.zig");
pub const Canvas = @import("widgets/canvas.zig").Canvas;
pub const Screen = @import("screen/Screen.zig");
pub const Region = @import("screen/Region.zig");
pub const Session = @import("Session.zig");

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var theme: stdx.Io.Terminal.Theme = undefined;
// docs:context var buffer: [256]u8 = undefined;
// docs:context var session: *stdx.Io.Terminal.Session = undefined;
// docs:context var token: []const u8 = undefined;
// docs:context var input: stdx.Io.Terminal.Input = undefined;

/// Puts the terminal of a `Session` back before the message of a panic. Declare
/// it in the root file: `pub const panic = stdx.Io.Terminal.panic;`.
pub const panic = @import("../../os/TerminalGuard.zig").panic;
pub const ListState = @import("widgets/controls/ListState.zig");
pub const Pointer = @import("escape/pointer.zig").Pointer;
pub const Feature = @import("escape/feature.zig").Feature;
pub const ColourDepth = @import("escape/colour_depth.zig").ColourDepth;
pub const Splitter = @import("widgets/layout/Splitter.zig");
/// A table with a header, sort, filter and a selected row.
pub const DataTable = @import("widgets/controls/DataTable.zig");
pub const TextView = @import("widgets/controls/TextView.zig");
pub const StyledText = @import("screen/StyledText.zig");
pub const Span = StyledText.Span;
pub const Focus = @import("widgets/controls/focus.zig").Focus;
pub const Tabs = @import("widgets/controls/Tabs.zig");
pub const Dialog = @import("widgets/controls/Dialog.zig");
pub const Capabilities = @import("escape/Capabilities.zig");
/// Which escape code a terminal reads for a notification.
pub const Notifications = Capabilities.Notifications;
pub const Menu = @import("widgets/controls/Menu.zig");
pub const Theme = @import("Theme.zig");
pub const Hits = @import("widgets/controls/hits.zig").Hits;
/// Light or dark, as a terminal reports it.
///
/// ```zig
/// if (event == .colour_scheme) theme = .of(event.colour_scheme);
/// ```
pub const ColourScheme = input_parser.ColourScheme;
pub const TextField = @import("widgets/controls/TextField.zig");
pub const Length = @import("../../math/layout.zig").Length;
/// Writes text without its escape codes.
pub const writeWithoutEscapes = @import("escape/strip.zig").writeWithoutEscapes;
pub const writeSafe = @import("widgets/text/safe.zig").writeSafe;
pub const Lines = @import("screen/wrap.zig").Lines;
pub const Binding = @import("widgets/controls/keys.zig").Binding;
pub const findAction = @import("widgets/controls/keys.zig").findAction;
pub const Choices = @import("widgets/controls/Choices.zig");
pub const Filter = @import("widgets/controls/Filter.zig");
pub const CodeField = @import("widgets/controls/CodeField.zig");
pub const checks = @import("widgets/controls/checks.zig");
pub const graph = @import("widgets/graph/graph.zig");
pub const DiffView = @import("widgets/text/DiffView.zig");
pub const diff = @import("widgets/text/diff.zig");
pub const CodeBlock = @import("widgets/text/CodeBlock.zig");
pub const highlight = @import("widgets/text/highlight.zig");
pub const Scroller = @import("widgets/text/Scroller.zig");
pub const Emulator = @import("widgets/embed/Emulator.zig");
pub const TerminalView = @import("widgets/embed/TerminalView.zig");
pub const TerminalPane = @import("widgets/embed/TerminalPane.zig");
pub const ControlResult = @import("widgets/controls/control.zig").Result;
pub const Button = @import("widgets/controls/Button.zig");
pub const Toggle = @import("widgets/controls/Toggle.zig");
pub const Selection = @import("widgets/controls/Selection.zig");
pub const NumberStepper = @import("widgets/controls/NumberStepper.zig");
pub const Slider = @import("widgets/controls/Slider.zig");
pub const Select = @import("widgets/controls/Select.zig");
pub const Form = @import("widgets/controls/Form.zig");
pub const TreeView = @import("widgets/controls/TreeView.zig");
pub const Toasts = @import("widgets/live/Toasts.zig");
pub const LogView = @import("widgets/live/LogView.zig");
pub const Progress = @import("widgets/live/Progress.zig");

const input_parser = @import("input/input_parser.zig");
const colour_module = @import("../../colour/colour.zig");
pub const Parser = input_parser.Parser;
pub const Parsed = input_parser.Parsed;
pub const Event = input_parser.Event;
pub const Key = input_parser.Key;
pub const Code = input_parser.Code;
pub const Modifiers = input_parser.Modifiers;
pub const Mouse = input_parser.Mouse;
pub const sequence_len_max = input_parser.sequence_len_max;

/// One of the 16 colours that each colour terminal has. It is
/// `stdx.colour.BasicColour`.
pub const BasicColour = colour_module.BasicColour;

/// A colour from its parts. It is `stdx.colour.Rgb`.
pub const Rgb = colour_module.Rgb;

/// The colour of text, or of the space behind it.
///
/// ```zig
/// const red: stdx.Io.Terminal.Colour = .{ .basic = .red };
/// const orange: stdx.Io.Terminal.Colour = .{ .rgb = .{ .r = 255, .g = 136, .b = 0 } };
/// ```
pub const Colour = union(enum) {
    /// The colour that the terminal uses without a style.
    default,
    /// One of 16 colours.
    basic: BasicColour,
    /// A number in the table of 256 colours. Some old terminals do not have it.
    indexed: u8,
    /// A 24-bit colour. Some terminals do not have it.
    rgb: Rgb,
};

/// How text looks. The default changes nothing.
///
/// ```zig
/// const heading: stdx.Io.Terminal.Style = .{ .bold = true, .underline = true };
/// try stdx.Io.Terminal.writeStyled(terminal, heading, "Results");
/// ```
pub const Style = struct {
    /// The colour of the text.
    foreground: Colour = .default,
    /// The colour behind the text.
    background: Colour = .default,
    /// Heavy letters.
    bold: bool = false,
    /// Faint letters.
    dim: bool = false,
    /// Slanted letters.
    italic: bool = false,
    /// A line below the text.
    underline: bool = false,
    /// A line through the text.
    strikethrough: bool = false,
    /// Swaps the colour of the text and the colour behind it.
    reverse: bool = false,
    /// The shape of the line, when `underline` is on. A terminal that cannot show
    /// it gets a plain line.
    underline_style: UnderlineStyle = .single,
    /// The colour of the line. The default is the colour of the text.
    underline_colour: Colour = .default,
    /// Where the text goes on a click, or `""` for no link. It must have printable
    /// ASCII only: see `writeFileUri` for a file. A `Screen` copies it.
    link: []const u8 = "",
};

/// The shape of an underline.
///
/// ```zig
/// // A wave below a wrong word.
/// const wrong: stdx.Io.Terminal.Style = .{ .underline = true, .underline_style = .curly };
/// ```
pub const UnderlineStyle = enum {
    /// One straight line.
    single,
    /// Two lines.
    double,
    /// A wave, as an editor marks an error.
    curly,
    /// Dots.
    dotted,
    /// Short lines.
    dashed,
};

/// The size of a terminal window, in character cells.
///
/// ```zig
/// const size = try stdx.Io.Terminal.windowSizeOr(io, .stdout(), .standard);
/// const half = size.columns / 2;
/// ```
pub const Size = struct {
    /// The number of lines.
    rows: u16,
    /// The number of cells in one line.
    columns: u16,

    /// 24 rows of 80 columns, the classic size.
    pub const standard: Size = .{ .rows = 24, .columns = 80 };
};

/// A cell of the screen. The first row and the first column are 0.
///
/// ```zig
/// // The third line, the fifth cell.
/// try stdx.Io.Terminal.moveCursor(terminal, .{ .row = 2, .column = 4 });
/// ```
pub const Position = struct {
    /// The line, from the top.
    row: u16 = 0,
    /// The cell, from the left.
    column: u16 = 0,
};

/// Where `moveCursorBy` goes.
///
/// ```zig
/// try stdx.Io.Terminal.moveCursorBy(terminal, .up, 1);
/// ```
pub const Direction = enum {
    /// To the line above.
    up,
    /// To the line below.
    down,
    /// To the next cell.
    right,
    /// To the cell before.
    left,
};

/// What `clear` removes.
///
/// ```zig
/// try stdx.Io.Terminal.clear(terminal, .line_end);
/// ```
pub const Area = enum {
    /// All of the screen.
    screen,
    /// From the cursor to the end of the screen.
    screen_end,
    /// All of the line of the cursor.
    line,
    /// From the cursor to the end of its line.
    line_end,
};

/// If the output of a program has colour.
///
/// ```zig
/// // The user gave `--colour=always`.
/// stdx.Io.Terminal.setColourMode(.always);
/// ```
pub const ColourMode = enum(u8) {
    /// Colour on a terminal. `NO_COLOR` and `CLICOLOR_FORCE` change that.
    auto,
    /// Colour, also in a pipe or a file, and with `NO_COLOR`.
    always,
    /// No colour.
    never,
};

/// What `setColourMode` set last.
var colour_mode: std.atomic.Value(ColourMode) = .init(.auto);

/// Selects the colour of the whole program. It works from any thread.
///
/// It changes `detectMode` and `stdx.log`. It does not change `std`, such as a
/// panic trace, or a `std.Io.Terminal` that the program makes itself.
///
/// ```zig
/// // The user gave `--colour=never`.
/// stdx.Io.Terminal.setColourMode(.never);
/// ```
pub fn setColourMode(
    /// The new mode.
    mode: ColourMode,
) void {
    colour_mode.store(mode, .monotonic);
}

/// Gives the mode that `setColourMode` set last.
///
/// ```zig
/// const before = stdx.Io.Terminal.getColourMode();
/// defer stdx.Io.Terminal.setColourMode(before);
/// ```
///
/// Returns the mode of the program. It starts at `.auto`.
pub fn getColourMode() ColourMode {
    return colour_mode.load(.monotonic);
}

/// Tells how to write colour to `file`, with the mode of the program. Use it to
/// make a `std.Io.Terminal`.
///
/// ```zig
/// const file: std.Io.File = .stdout();
/// var out = file.writerStreaming(io, &buffer);
/// const terminal: std.Io.Terminal = .{
///     .writer = &out.interface,
///     .mode = try stdx.Io.Terminal.detectMode(io, file),
/// };
/// ```
///
/// It takes the lock on stderr for a moment, to read the environment. Do not call
/// it while you write to a locked stderr.
///
/// Returns the mode for `file`.
///
/// Errors:
/// - `error.Canceled`: a cancel request.
pub fn detectMode(
    /// Asks the system about the file.
    io: Io,
    /// The file that gets the text.
    file: Io.File,
) Io.Cancelable!Io.Terminal.Mode {
    const preference = getColourMode();
    if (preference == .never) return .no_color;

    // The first lock on stderr reads `NO_COLOR` and `CLICOLOR_FORCE`.
    _ = std.debug.lockStderr(&.{});
    std.debug.unlockStderr();
    const environ: Io.Threaded.Environ.Exist =
        if (std.Options.debug_threaded_io) |threaded| threaded.environ.exist else .{};
    const forced = preference == .always;

    return .detect(io, file, !forced and environ.NO_COLOR, forced or environ.CLICOLOR_FORCE);
}

/// The errors of `writeStyled`.
pub const StyleError = Io.Terminal.SetColorError;

/// The errors of `writeHyperlink`.
pub const HyperlinkError = Io.Writer.Error || error{
    /// The URI is empty, or has a byte that is not printable ASCII.
    InvalidUri,
};

/// The errors of `copyToClipboard`.
pub const ClipboardError = Io.Writer.Error || error{
    /// The terminal reads no escape codes.
    NotSupported,
    /// The text is longer than `clipboard_size_max`.
    TooLong,
};

/// The longest text for `copyToClipboard`, in bytes. Its escape code is then
/// at most 100,000 bytes, which is a limit of some terminals.
pub const clipboard_size_max = 74_994;

/// Writes `text` with a style, and then removes all styles.
///
/// A terminal without escape codes gets the text only. The old Windows console
/// shows one of these: the basic foreground colour, bold or dim.
///
/// ```zig
/// try stdx.Io.Terminal.writeStyled(terminal, .{ .italic = true }, "optional");
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
/// - `error.Canceled` and `error.Unexpected`: the Windows console failed.
pub fn writeStyled(
    /// Gets the text.
    terminal: Io.Terminal,
    /// How the text looks.
    style: Style,
    /// The text. The function writes its escape codes as they are.
    text: []const u8,
) StyleError!void {
    const is_plain = std.meta.eql(style, Style{});
    const is_link = terminal.mode == .escape_codes and isUri(style.link);

    if (is_link) try terminal.writer.print("\x1b]8;;{s}\x1b\\", .{style.link});
    switch (terminal.mode) {
        .no_color => return terminal.writer.writeAll(text),
        .escape_codes => if (!is_plain) try writeStyleCode(terminal.writer, style),
        .windows_api => if (!is_plain) try setConsoleStyle(terminal, style),
    }
    try terminal.writer.writeAll(text);
    if (!is_plain) try terminal.setColor(.reset);
    if (is_link) try terminal.writer.writeAll("\x1b]8;;\x1b\\");
}

/// Writes one escape code with all the parts of `style`, which is not the default.
fn writeStyleCode(
    /// Gets the code.
    out: *Io.Writer,
    /// The style.
    style: Style,
) Io.Writer.Error!void {
    try out.writeAll("\x1b[");
    // The reset also gives the list a first item, so each next one starts with `;`.
    try out.writeAll("0");
    if (style.bold) try out.writeAll(";1");
    if (style.dim) try out.writeAll(";2");
    if (style.italic) try out.writeAll(";3");
    if (style.underline) switch (style.underline_style) {
        .single => try out.writeAll(";4"),
        .double => try out.writeAll(";4:2"),
        .curly => try out.writeAll(";4:3"),
        .dotted => try out.writeAll(";4:4"),
        .dashed => try out.writeAll(";4:5"),
    };
    switch (style.underline_colour) {
        .default => {},
        .basic => |basic| try out.print(";58:5:{d}", .{@backingInt(basic)}),
        .indexed => |index| try out.print(";58:5:{d}", .{index}),
        .rgb => |rgb| try out.print(";58:2::{d}:{d}:{d}", .{ rgb.r, rgb.g, rgb.b }),
    }
    if (style.reverse) try out.writeAll(";7");
    if (style.strikethrough) try out.writeAll(";9");
    try writeColourCode(out, style.foreground, 30);
    try writeColourCode(out, style.background, 40);
    try out.writeByte('m');
}

/// Writes the part of an escape code that sets one colour.
fn writeColourCode(
    /// Gets the part.
    out: *Io.Writer,
    /// The colour.
    colour: Colour,
    /// 30 for the foreground, 40 for the background.
    base: u8,
) Io.Writer.Error!void {
    switch (colour) {
        .default => {},
        .basic => |basic| {
            const number: u8 = @backingInt(basic);
            // The bright colours start 60 codes after the others.
            const offset = if (number < 8) number else number - 8 + 60;
            try out.print(";{d}", .{base + offset});
        },
        .indexed => |index| try out.print(";{d};5;{d}", .{ base + 8, index }),
        .rgb => |rgb| try out.print(";{d};2;{d};{d};{d}", .{ base + 8, rgb.r, rgb.g, rgb.b }),
    }
}

/// The Windows console holds one set of attributes, so only one part applies.
fn setConsoleStyle(
    /// A terminal in the `windows_api` mode.
    terminal: Io.Terminal,
    /// The style.
    style: Style,
) StyleError!void {
    switch (style.foreground) {
        // `std.Io.Terminal.Color` has the same names.
        .basic => |basic| switch (basic) {
            inline else => |tag| return terminal.setColor(@field(Io.Terminal.Color, @tagName(tag))),
        },
        .default, .indexed, .rgb => {},
    }
    if (style.bold) return terminal.setColor(.bold);
    if (style.dim) return terminal.setColor(.dim);
}

/// Writes `text` as a link to `uri`, with the OSC 8 escape code.
///
/// A terminal without escape codes gets the text only, as does one with the old
/// Windows console. A terminal that does not know OSC 8 also shows only the text.
///
/// ```zig
/// try stdx.Io.Terminal.writeHyperlink(terminal, "https://ziglang.org/", "Zig");
/// ```
///
/// Errors:
/// - `error.InvalidUri`: `uri` is empty, or has a byte that is not printable
///   ASCII. Such a byte could end the escape code. Encode it first, as in `%20`.
/// - `error.WriteFailed`: the writer failed.
pub fn writeHyperlink(
    /// Gets the link.
    terminal: Io.Terminal,
    /// Where the link goes. A space is permitted.
    uri: []const u8,
    /// What the user sees. The function writes its escape codes as they are.
    text: []const u8,
) HyperlinkError!void {
    if (!isUri(uri)) return error.InvalidUri;

    switch (terminal.mode) {
        .no_color, .windows_api => try terminal.writer.writeAll(text),
        .escape_codes => try terminal.writer.print(
            "\x1b]8;;{s}\x1b\\{s}\x1b]8;;\x1b\\",
            .{ uri, text },
        ),
    }
}

/// Tells if `uri` can go into the escape code of a link.
fn isUri(
    /// The URI of a link. All bytes are permitted.
    uri: []const u8,
) bool {
    for (uri) |byte| {
        if (!std.ascii.isPrint(byte)) return false;
    }

    return uri.len > 0;
}

/// Writes the `file:` URI of `path`, for a link. It encodes the bytes that a URI
/// cannot have, such as a space.
///
/// ```zig
/// var buffer: [1024]u8 = undefined;
/// var uri: std.Io.Writer = .fixed(&buffer);
/// try stdx.Io.Terminal.writeFileUri(&uri, "/home/me/my notes.txt");
/// const style: stdx.Io.Terminal.Style = .{ .link = uri.buffered() };
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn writeFileUri(
    /// Gets the URI.
    out: *Io.Writer,
    /// An absolute path.
    path: []const u8,
) Io.Writer.Error!void {
    try out.writeAll("file://");
    // A Windows path starts with a drive, and needs one more `/`.
    if (path.len > 0 and path[0] != '/') try out.writeByte('/');
    for (path) |byte| {
        if (std.ascii.isAlphanumeric(byte) or std.mem.findScalar(u8, "/-._~:", byte) != null) {
            try out.writeByte(byte);
        } else if (byte == '\\' and builtin.os.tag == .windows) {
            try out.writeByte('/');
        } else try out.print("%{X:0>2}", .{byte});
    }
}

/// Changes the title of the window. Control bytes are removed. To put the old title
/// back, `Session.setTitle` is easier.
///
/// ```zig
/// try stdx.Io.Terminal.setTitle(terminal, "check: 2 errors");
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn setTitle(
    /// Gets the escape code.
    terminal: Io.Terminal,
    /// The new title.
    title: []const u8,
) Io.Writer.Error!void {
    if (terminal.mode != .escape_codes) return;
    try terminal.writer.writeAll("\x1b]2;");
    try writeClean(terminal.writer, title);
    try terminal.writer.writeAll("\x1b\\");
}

/// Asks the terminal to show a notification of the system. A terminal that cannot
/// does nothing. Some show it only when their window does not have the focus.
///
/// ```zig
/// const kind = session.capabilities.notifications;
/// try stdx.Io.Terminal.notify(terminal, kind, "check", "2 errors");
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn notify(
    /// Gets the escape code.
    terminal: Io.Terminal,
    /// Which code the terminal reads, from `Capabilities`.
    kind: Notifications,
    /// Who the notification is from, or `""`.
    title: []const u8,
    /// What it says.
    body: []const u8,
) Io.Writer.Error!void {
    if (terminal.mode != .escape_codes) return;
    const out = terminal.writer;
    switch (kind) {
        .none => return,
        // This code has one text only.
        .iterm => {
            try out.writeAll("\x1b]9;");
            try writeClean(out, title);
            if (title.len > 0) try out.writeAll(": ");
        },
        .rxvt => {
            try out.writeAll("\x1b]777;notify;");
            // A `;` ends the title of this code.
            var parts = std.mem.splitScalar(u8, title, ';');
            while (parts.next()) |part| {
                try writeClean(out, part);
                if (parts.peek() != null) try out.writeByte(',');
            }
            try out.writeByte(';');
        },
        // Two parts with one number: the title, then the body, which shows it.
        .kitty => {
            try out.writeAll("\x1b]99;i=1:d=0;");
            try writeClean(out, if (title.len > 0) title else body);
            try out.writeAll("\x1b\\\x1b]99;i=1:d=1:p=body;");
            if (title.len == 0) return out.writeAll("\x1b\\");
        },
    }
    try writeClean(out, body);
    try out.writeAll("\x1b\\");
}

/// Writes `text` without the bytes that could end an escape code.
fn writeClean(
    /// Gets the text.
    out: *Io.Writer,
    /// Text from the caller.
    text: []const u8,
) Io.Writer.Error!void {
    for (text) |byte| {
        if (byte >= ' ' and byte != 0x7f) try out.writeByte(byte);
    }
}

/// Asks the terminal to put `text` on the clipboard, with the OSC 52 escape code.
/// It also works through SSH. Flush the writer to send it.
///
/// The terminal does not reply. Some terminals ignore the request, or ask the user
/// first. Thus success does not tell you that the clipboard changed.
///
/// ```zig
/// try stdx.Io.Terminal.copyToClipboard(terminal, token);
/// ```
///
/// Errors:
/// - `error.NotSupported`: the mode of `terminal` is not `escape_codes`. A pipe
///   has this mode, and so does a terminal when `NO_COLOR` is set.
/// - `error.TooLong`: `text` is longer than `clipboard_size_max`.
/// - `error.WriteFailed`: the writer failed.
pub fn copyToClipboard(
    /// Gets the request.
    terminal: Io.Terminal,
    /// Any bytes. An empty slice empties the clipboard in most terminals.
    text: []const u8,
) ClipboardError!void {
    switch (terminal.mode) {
        .no_color, .windows_api => return error.NotSupported,
        .escape_codes => {},
    }
    if (text.len > clipboard_size_max) return error.TooLong;

    try terminal.writer.writeAll("\x1b]52;c;");
    try std.base64.standard.Encoder.encodeWriter(terminal.writer, text);
    try terminal.writer.writeByte(0x07);
}

/// Asks the terminal for the text of the clipboard, with the OSC 52 escape code.
/// Flush the writer to send it. With `Session`, use `Session.requestClipboard`,
/// which also tells the parser to expect the answer.
///
/// A terminal can refuse, or ask the user first. Then no answer comes.
///
/// ```zig
/// input.parser.expectClipboard();
/// try stdx.Io.Terminal.requestClipboard(terminal);
/// ```
///
/// Errors:
/// - `error.NotSupported`: the mode of `terminal` is not `escape_codes`.
/// - `error.WriteFailed`: the writer failed.
pub fn requestClipboard(
    /// Gets the request.
    terminal: Io.Terminal,
) (Io.Writer.Error || error{NotSupported})!void {
    if (terminal.mode != .escape_codes) return error.NotSupported;
    try terminal.writer.writeAll("\x1b]52;c;?\x07");
}

/// Moves the cursor to a cell. As each function for the screen, it writes nothing
/// when the mode of `terminal` is not `escape_codes`.
///
/// ```zig
/// try stdx.Io.Terminal.moveCursor(terminal, .{ .row = 2, .column = 4 });
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn moveCursor(
    /// Gets the escape code.
    terminal: Io.Terminal,
    /// The cell. The terminal keeps the cursor inside the screen.
    position: Position,
) Io.Writer.Error!void {
    if (terminal.mode != .escape_codes) return;

    // The escape code counts from 1.
    try terminal.writer.print("\x1b[{d};{d}H", .{
        @as(u32, position.row) + 1,
        @as(u32, position.column) + 1,
    });
}

/// Moves the cursor from where it is. It stops at the edge of the screen.
///
/// ```zig
/// try stdx.Io.Terminal.moveCursorBy(terminal, .up, 1);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn moveCursorBy(
    /// Gets the escape code.
    terminal: Io.Terminal,
    /// The way to go.
    direction: Direction,
    /// The number of cells or lines. 0 does nothing.
    count: u16,
) Io.Writer.Error!void {
    // A terminal reads 0 in the escape code as 1.
    if (terminal.mode != .escape_codes or count == 0) return;

    const final: u8 = switch (direction) {
        .up => 'A',
        .down => 'B',
        .right => 'C',
        .left => 'D',
    };
    try terminal.writer.print("\x1b[{d}{c}", .{ count, final });
}

/// Hides the cursor. Call `showCursor` before the program ends.
///
/// ```zig
/// try stdx.Io.Terminal.hideCursor(terminal);
/// defer stdx.Io.Terminal.showCursor(terminal) catch {};
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn hideCursor(
    /// Gets the escape code.
    terminal: Io.Terminal,
) Io.Writer.Error!void {
    try writeControl(terminal, "\x1b[?25l");
}

/// Shows the cursor again.
///
/// ```zig
/// try stdx.Io.Terminal.showCursor(terminal);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn showCursor(
    /// Gets the escape code.
    terminal: Io.Terminal,
) Io.Writer.Error!void {
    try writeControl(terminal, "\x1b[?25h");
}

/// Removes text from the screen. The cursor does not move.
///
/// ```zig
/// // Write a new progress line over the old one.
/// try terminal.writer.writeByte('\r');
/// try stdx.Io.Terminal.clear(terminal, .line);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn clear(
    /// Gets the escape code.
    terminal: Io.Terminal,
    /// What to remove.
    area: Area,
) Io.Writer.Error!void {
    try writeControl(terminal, switch (area) {
        .screen => "\x1b[2J",
        .screen_end => "\x1b[J",
        .line => "\x1b[2K",
        .line_end => "\x1b[K",
    });
}

/// Changes to a second, empty screen. The text of the first one stays. Call
/// `leaveAlternateScreen` before the program ends.
///
/// ```zig
/// try stdx.Io.Terminal.enterAlternateScreen(terminal);
/// defer stdx.Io.Terminal.leaveAlternateScreen(terminal) catch {};
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn enterAlternateScreen(
    /// Gets the escape code.
    terminal: Io.Terminal,
) Io.Writer.Error!void {
    try writeControl(terminal, "\x1b[?1049h");
}

/// Goes back to the first screen. Flush the writer to send it.
///
/// ```zig
/// try stdx.Io.Terminal.leaveAlternateScreen(terminal);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn leaveAlternateScreen(
    /// Gets the escape code.
    terminal: Io.Terminal,
) Io.Writer.Error!void {
    try writeControl(terminal, "\x1b[?1049l");
}

/// Asks the terminal to report mouse buttons, drags and the wheel. The user then
/// cannot select text as usual. Call `disableMouse` before the program ends.
///
/// ```zig
/// try stdx.Io.Terminal.enableMouse(terminal);
/// defer stdx.Io.Terminal.disableMouse(terminal) catch {};
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn enableMouse(
    /// Gets the escape code.
    terminal: Io.Terminal,
) Io.Writer.Error!void {
    try writeControl(terminal, "\x1b[?1002h\x1b[?1006h");
}

/// Also reports the pointer while no button is down, as `.move`, so that a program
/// can show what is below it. Call it after `enableMouse`. Each movement is then an
/// event. Call `disableMouseMotion` before the program ends.
///
/// ```zig
/// try stdx.Io.Terminal.enableMouseMotion(terminal);
/// defer stdx.Io.Terminal.disableMouseMotion(terminal) catch {};
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn enableMouseMotion(
    /// Gets the escape code.
    terminal: Io.Terminal,
) Io.Writer.Error!void {
    try writeControl(terminal, "\x1b[?1003h");
}

/// Stops the reports of a pointer with no button down.
///
/// ```zig
/// try stdx.Io.Terminal.disableMouseMotion(terminal);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn disableMouseMotion(
    /// Gets the escape code.
    terminal: Io.Terminal,
) Io.Writer.Error!void {
    try writeControl(terminal, "\x1b[?1003l");
}

/// Changes the shape of the mouse pointer. Set `.default` before the program ends.
/// With a `Screen`, set its `pointer` field in place of this call.
///
/// ```zig
/// try stdx.Io.Terminal.setPointer(terminal, .pointer);
/// defer stdx.Io.Terminal.setPointer(terminal, .default) catch {};
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn setPointer(
    /// Gets the escape code.
    terminal: Io.Terminal,
    /// The new shape.
    shape: Pointer,
) Io.Writer.Error!void {
    try writeControl(terminal, shape.code());
}

/// Stops the reports of the mouse.
///
/// ```zig
/// try stdx.Io.Terminal.disableMouse(terminal);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn disableMouse(
    /// Gets the escape code.
    terminal: Io.Terminal,
) Io.Writer.Error!void {
    try writeControl(terminal, "\x1b[?1006l\x1b[?1002l");
}

/// Asks the terminal to mark pasted text, so that `Input` gives it as `.text` and
/// not as keys. Call `disablePaste` before the program ends.
///
/// ```zig
/// try stdx.Io.Terminal.enablePaste(terminal);
/// defer stdx.Io.Terminal.disablePaste(terminal) catch {};
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn enablePaste(
    /// Gets the escape code.
    terminal: Io.Terminal,
) Io.Writer.Error!void {
    try writeControl(terminal, "\x1b[?2004h");
}

/// Stops the marks around pasted text.
///
/// ```zig
/// try stdx.Io.Terminal.disablePaste(terminal);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn disablePaste(
    /// Gets the escape code.
    terminal: Io.Terminal,
) Io.Writer.Error!void {
    try writeControl(terminal, "\x1b[?2004l");
}

/// Asks for extended keys, the first level of the kitty keyboard protocol. Then
/// Super comes, Ctrl-I differs from Tab, and Escape needs no time limit. A
/// terminal without the protocol ignores the request.
///
/// Ctrl-C is then an escape code, so it sends no signal, also with
/// `.interrupt_keys = .signals`. Call `disableExtendedKeys` before the program ends,
/// on the same screen.
///
/// ```zig
/// try stdx.Io.Terminal.enableExtendedKeys(terminal);
/// defer stdx.Io.Terminal.disableExtendedKeys(terminal) catch {};
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn enableExtendedKeys(
    /// Gets the escape code.
    terminal: Io.Terminal,
) Io.Writer.Error!void {
    try writeControl(terminal, "\x1b[>1u");
}

/// Puts the keys back as they were.
///
/// ```zig
/// try stdx.Io.Terminal.disableExtendedKeys(terminal);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn disableExtendedKeys(
    /// Gets the escape code.
    terminal: Io.Terminal,
) Io.Writer.Error!void {
    try writeControl(terminal, "\x1b[<u");
}

/// Asks the terminal for a feature. Call `disableFeature` before the program ends.
///
/// ```zig
/// try stdx.Io.Terminal.enableFeature(terminal, .colour_scheme);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn enableFeature(
    /// Gets the escape code.
    terminal: Io.Terminal,
    /// What to ask for.
    feature: Feature,
) Io.Writer.Error!void {
    try writeControl(terminal, feature.enableCode());
}

/// Stops a feature.
///
/// ```zig
/// try stdx.Io.Terminal.disableFeature(terminal, .colour_scheme);
/// ```
///
/// Errors:
/// - `error.WriteFailed`: the writer failed.
pub fn disableFeature(
    /// Gets the escape code.
    terminal: Io.Terminal,
    /// What to stop.
    feature: Feature,
) Io.Writer.Error!void {
    try writeControl(terminal, feature.disableCode());
}

/// Writes an escape code that has no text, if the terminal reads it.
fn writeControl(
    /// Gets the escape code.
    terminal: Io.Terminal,
    /// The whole escape code.
    code: []const u8,
) Io.Writer.Error!void {
    if (terminal.mode == .escape_codes) try terminal.writer.writeAll(code);
}

/// Gets the size of the window of `file`, or `fallback` when there is none, such
/// as for a pipe.
///
/// ```zig
/// const size = try stdx.Io.Terminal.windowSizeOr(io, .stdout(), .standard);
/// ```
///
/// Returns the size of the window, or `fallback`.
///
/// Errors:
/// - `error.Canceled`: the task was cancelled.
pub fn windowSizeOr(
    /// Does the request.
    io: Io,
    /// Usually stdout or stderr.
    file: Io.File,
    /// The size to use without a window, such as `.standard`.
    fallback: Size,
) Io.Cancelable!Size {
    return try windowSize(io, file) orelse fallback;
}

/// Gets the size of the terminal window of `file`. The size changes when the user
/// changes the window, so call it again before each use.
///
/// ```zig
/// const size = try stdx.Io.Terminal.windowSize(io, .stdout());
/// const columns = if (size) |known| known.columns else 80;
/// ```
///
/// Returns `null` when `file` is not a terminal, or the system gives no size.
///
/// Errors:
/// - `error.Canceled`: the task was cancelled.
pub fn windowSize(
    /// Does the request.
    io: Io,
    /// Usually stdout or stderr.
    file: Io.File,
) Io.Cancelable!?Size {
    return switch (builtin.os.tag) {
        .windows => windowsSize(io, file),
        .wasi => null,
        // lint:allow switch_else: each other system is a POSIX system.
        else => posixSize(io, file),
    };
}

/// `windowSize` for a POSIX system.
fn posixSize(
    /// Does the request.
    io: Io,
    /// The file of the terminal.
    file: Io.File,
) Io.Cancelable!?Size {
    var winsize: std.posix.winsize = .{ .row = 0, .col = 0, .xpixel = 0, .ypixel = 0 };
    const result = (try io.operate(.{ .device_io_control = .{
        .file = file,
        .code = std.posix.T.IOCGWINSZ,
        .arg = &winsize,
    } })).device_io_control;
    // A serial line can report a size of zero.
    if (result < 0 or winsize.row == 0 or winsize.col == 0) return null;

    return .{ .rows = winsize.row, .columns = winsize.col };
}

/// `windowSize` for the Windows console.
fn windowsSize(
    /// Does the request.
    io: Io,
    /// The file of the console.
    file: Io.File,
) Io.Cancelable!?Size {
    var request = std.os.windows.CONSOLE.USER_IO.GET_SCREEN_BUFFER_INFO;
    switch (try request.operate(io, file)) {
        .SUCCESS => {},
        // lint:allow switch_else: each other status means that there is no size.
        else => return null,
    }
    const window = request.Data.dwWindowSize;
    if (window.X <= 0 or window.Y <= 0) return null;

    return .{ .rows = @intCast(window.Y), .columns = @intCast(window.X) };
}
