//! One set of styles for a whole program, in a dark and a light form. Each method
//! gives the settings of a part, so that a call names the theme and no colours.
//!
//! ```zig
//! var theme: stdx.Io.Terminal.Theme = .dark;
//! // For each event, to follow the terminal:
//! if (event == .colour_scheme) theme = .of(event.colour_scheme);
//! // In each frame:
//! stdx.Io.Terminal.draw.writeList(area, names, &list, theme.list());
//! ```

const terminal_module = @import("terminal.zig");
const input_parser = @import("input/input_parser.zig");
const layout = @import("../../math/layout.zig");
const draw_module = @import("widgets/draw.zig");
const list_module = @import("widgets/layout/list.zig");
const TextView = @import("widgets/controls/TextView.zig");
const Tabs = @import("widgets/controls/Tabs.zig");
const Dialog = @import("widgets/controls/Dialog.zig");
const Menu = @import("widgets/controls/Menu.zig");
const Region = @import("screen/Region.zig");

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var screen: stdx.Io.Terminal.Screen = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var line: stdx.Io.Terminal.Region = undefined;
// docs:context const draw = stdx.Io.Terminal.draw;
// docs:context var names: []const []const u8 = undefined;
// docs:context var rows: []const []const []const u8 = undefined;
// docs:context var list: stdx.Io.Terminal.ListState = undefined;
// docs:context var state: stdx.Io.Terminal.ListState = undefined;
// docs:context var text: []const u8 = undefined;
// docs:context var view: stdx.Io.Terminal.TextView = undefined;
// docs:context var focus: stdx.Io.Terminal.Focus(enum { files, other }) = undefined;
// docs:context var tabs: stdx.Io.Terminal.Tabs = undefined;
// docs:context var menu: stdx.Io.Terminal.Menu = undefined;
// docs:context var dialog: stdx.Io.Terminal.Dialog = undefined;

/// This file is the type itself.
const Theme = @This();
const Style = terminal_module.Style;
const Rgb = terminal_module.Rgb;
const Colour = terminal_module.Colour;

/// The colours of a theme of your own.
///
/// ```zig
/// const palette: stdx.Io.Terminal.Theme.Palette = .{
///     .text = .{ .r = 224, .g = 224, .b = 224 },
///     .background = .{ .r = 16, .g = 20, .b = 24 },
///     .accent = .{ .r = 255, .g = 136, .b = 0 },
/// };
/// const theme: stdx.Io.Terminal.Theme = .fromPalette(palette);
/// ```
pub const Palette = struct {
    /// Usual text.
    text: Rgb,
    /// Behind all text.
    background: Rgb,
    /// The focus and the selection.
    accent: Rgb,
    /// Text that matters less. `null` mixes it from `text` and `background`.
    muted: ?Rgb = null,
    /// A border. `null` mixes it from `text` and `background`.
    border: ?Rgb = null,

    /// A palette as a person writes it, such as in a `config.zon` file.
    ///
    /// ```zig
    /// const hex: stdx.Io.Terminal.Theme.Palette.Hex = .{
    ///     .text = "#e0e0e0",
    ///     .background = "#101418",
    ///     .accent = "#f80",
    /// };
    /// const palette: stdx.Io.Terminal.Theme.Palette = try .parse(hex);
    /// ```
    pub const Hex = struct {
        /// See `Palette.text`.
        text: []const u8,
        /// See `Palette.background`.
        background: []const u8,
        /// See `Palette.accent`.
        accent: []const u8,
        /// See `Palette.muted`.
        muted: ?[]const u8 = null,
        /// See `Palette.border`.
        border: ?[]const u8 = null,
    };

    /// Reads colours such as `#ff8800` and `#f80`.
    ///
    /// ```zig
    /// const palette: stdx.Io.Terminal.Theme.Palette = try .parse(.{
    ///     .text = "#e0e0e0",
    ///     .background = "#101418",
    ///     .accent = "#f80",
    /// });
    /// ```
    ///
    /// Returns the palette.
    ///
    /// Errors:
    /// - `error.InvalidColour`: one text is not a colour.
    pub fn parse(
        /// The text of each colour.
        hex: Hex,
    ) Rgb.ParseError!Palette {
        return .{
            .text = try .parse(hex.text),
            .background = try .parse(hex.background),
            .accent = try .parse(hex.accent),
            .muted = if (hex.muted) |text| try .parse(text) else null,
            .border = if (hex.border) |text| try .parse(text) else null,
        };
    }
};

/// A part of a theme that a person can have trouble to read.
///
/// ```zig
/// if (theme.check(4.5)) |problem| {
///     std.log.warn("{s}: contrast {d:.1}", .{ problem.part, problem.contrast });
/// }
/// ```
pub const Problem = struct {
    /// The name of the field, such as `"muted"`.
    part: []const u8,
    /// The contrast of its two colours, from 1 to 21.
    contrast: f32,
};

/// Usual text.
text: Style = .{},
/// Text that matters less, such as a hint.
muted: Style = .{ .dim = true },
/// A thing that stands out, such as a spinner.
accent: Style,
/// A border.
border: Style = .{ .dim = true },
/// The border of the part that has the focus.
border_focused: Style,
/// The selected item or button.
selected: Style,
/// A button that is not selected.
button: Style,
/// The names of the columns of a table, and the selected tab.
header: Style = .{ .bold = true, .underline = true },

/// For a dark background.
pub const dark: Theme = .{
    .accent = .{ .foreground = .{ .basic = .cyan } },
    .border_focused = .{ .foreground = .{ .basic = .cyan } },
    .selected = .{ .bold = true, .foreground = .{ .basic = .black }, .background = .{ .basic = .cyan } },
    .button = .{ .foreground = .{ .basic = .black }, .background = .{ .basic = .white } },
};

/// For a light background.
pub const light: Theme = .{
    .accent = .{ .foreground = .{ .basic = .blue } },
    .border_focused = .{ .foreground = .{ .basic = .blue } },
    .selected = .{ .bold = true, .foreground = .{ .basic = .white }, .background = .{ .basic = .blue } },
    .button = .{ .foreground = .{ .basic = .white }, .background = .{ .basic = .black } },
};

/// Makes a theme from your colours. `text`, `muted`, `accent`, `border`,
/// `border_focused` and `header` have the background of the palette. Thus, fill
/// the screen with `text` before you draw.
///
/// ```zig
/// const theme: stdx.Io.Terminal.Theme = .fromPalette(palette);
/// screen.area().fill(" ", theme.text);
/// ```
///
/// Returns the theme.
pub fn fromPalette(
    /// The colours.
    palette: Palette,
) Theme {
    const background = palette.background;
    const muted = palette.muted orelse Rgb.mix(palette.text, background, 0.3);
    const border = palette.border orelse Rgb.mix(palette.text, background, 0.55);
    const text = coloured(palette.text, background);
    var selected = coloured(readableOn(palette.accent, palette), palette.accent);
    selected.bold = true;
    var header = text;
    header.bold = true;
    header.underline = true;

    return .{
        .text = text,
        .muted = coloured(muted, background),
        .accent = coloured(palette.accent, background),
        .border = coloured(border, background),
        .border_focused = coloured(palette.accent, background),
        .selected = selected,
        .button = coloured(background, palette.text),
        .header = header,
    };
}

/// Finds the first part with too little contrast. Use it in a test, or when a user
/// gives a theme. It checks a part only when both colours are RGB or indexed
/// colours from 16, because the user of a terminal chooses how the others look.
/// It does not check `border`, which is not text.
///
/// ```zig
/// if (theme.check(4.5)) |problem| std.log.warn("{s} is hard to read", .{problem.part});
/// ```
///
/// Returns the problem, or `null` when all parts have the contrast.
pub fn check(
    /// The theme.
    theme: Theme,
    /// WCAG asks for 4.5 for usual text, and 3 for large text.
    minimum: f32,
) ?Problem {
    const parts = [_][]const u8{ "text", "muted", "accent", "border_focused", "selected", "button", "header" };
    inline for (parts) |part| {
        const style = @field(theme, part);
        if (rgbOf(style.foreground)) |foreground| {
            if (rgbOf(style.background)) |background| {
                const contrast = foreground.contrast(background);
                if (contrast < minimum) return .{ .part = part, .contrast = contrast };
            }
        }
    }

    return null;
}

/// Makes a style from two RGB colours.
fn coloured(
    /// The colour of the text.
    foreground: Rgb,
    /// The colour behind the text.
    background: Rgb,
) Style {
    return .{ .foreground = .{ .rgb = foreground }, .background = .{ .rgb = background } };
}

/// Gives the colour of text on `behind`: one of the palette if it has enough
/// contrast, else black or white.
fn readableOn(
    /// The background of the text.
    behind: Rgb,
    /// The colours of the theme.
    palette: Palette,
) Rgb {
    const own = higher(behind, palette.background, palette.text);
    if (own.contrast(behind) >= 4.5) return own;

    return higher(behind, .black, .white);
}

/// Gives the one of two colours with more contrast on `behind`, or `one` when
/// they are equal.
fn higher(
    /// The background.
    behind: Rgb,
    /// The first colour.
    one: Rgb,
    /// The second colour.
    two: Rgb,
) Rgb {
    return if (one.contrast(behind) >= two.contrast(behind)) one else two;
}

/// Gives the parts of a colour, or `null` when the user of the terminal chooses
/// how it looks.
fn rgbOf(
    /// The colour.
    colour: Colour,
) ?Rgb {
    return switch (colour) {
        .default, .basic => null,
        .indexed => |index| if (index < 16) null else .fromIndexed(index),
        .rgb => |rgb| rgb,
    };
}

/// Gives the theme for the colours of the terminal.
///
/// ```zig
/// const theme: stdx.Io.Terminal.Theme = .of(.light);
/// ```
///
/// Returns `dark` or `light`.
pub fn of(
    /// From a `.colour_scheme` event.
    scheme: input_parser.ColourScheme,
) Theme {
    return switch (scheme) {
        .dark => dark,
        .light => light,
    };
}

/// Draws a box that fills `area`, with the border of the theme.
///
/// ```zig
/// try theme.box(area, "Files", focus.is(.files));
/// draw.writeList(area.inset(1), names, &state, theme.list());
/// ```
///
/// Errors: those of `draw.writeBox`.
pub fn box(
    /// The theme.
    theme: Theme,
    /// Where to draw.
    area: Region,
    /// Goes in the top line.
    title: []const u8,
    /// Picks `border_focused`.
    is_focused: bool,
) draw_module.Error!void {
    var title_style = theme.text;
    title_style.bold = is_focused;
    try draw_module.writeBox(area, &.{}, .{
        .title = title,
        .width = area.columns,
        .height = area.rows,
        .style = if (is_focused) theme.border_focused else theme.border,
        .title_style = title_style,
    });
}

/// Gives the settings of `draw.writeList`.
///
/// ```zig
/// draw.writeList(area, names, &state, theme.list());
/// ```
///
/// Returns the settings. Change a field for more, such as the marker.
pub fn list(
    /// The theme.
    theme: Theme,
) list_module.ListOptions {
    return .{ .style = theme.text, .selected_style = theme.selected };
}

/// Gives the settings of `draw.writeTable`.
///
/// ```zig
/// draw.writeTable(area, rows, &state, theme.table(&.{ .fill, .{ .fixed = 6 } }, &.{ "name", "size" }));
/// ```
///
/// Returns the settings.
pub fn table(
    /// The theme.
    theme: Theme,
    /// One width for each column.
    widths: []const layout.Length,
    /// The names of the columns. Empty means no header.
    header: []const []const u8,
) list_module.TableOptions {
    return .{
        .widths = widths,
        .header = header,
        .header_style = theme.header,
        .style = theme.text,
        .selected_style = theme.selected,
    };
}

/// Gives the settings of `TextView.draw`.
///
/// ```zig
/// view.draw(area, text, theme.textView());
/// ```
///
/// Returns the settings.
pub fn textView(
    /// The theme.
    theme: Theme,
) TextView.DrawOptions {
    return .{ .style = theme.text, .scrollbar = .{ .track_style = theme.muted, .thumb_style = theme.accent } };
}

/// Gives the settings of `Tabs.draw`.
///
/// ```zig
/// tabs.draw(line, &.{ "Preview", "Info" }, theme.tabs());
/// ```
///
/// Returns the settings.
pub fn tabs(
    /// The theme.
    theme: Theme,
) Tabs.DrawOptions {
    return .{ .style = theme.muted, .selected_style = theme.header };
}

/// Gives the settings of `Menu.draw`.
///
/// ```zig
/// try menu.draw(screen.area(), theme.menu(&.{ "Open", "Rename" }));
/// ```
///
/// Returns the settings.
pub fn menu(
    /// The theme.
    theme: Theme,
    /// The text of each action.
    items: []const []const u8,
) Menu.DrawOptions {
    return .{
        .items = items,
        .style = theme.border_focused,
        .text_style = theme.text,
        .selected_style = theme.selected,
    };
}

/// Gives the settings of `Dialog.draw`.
///
/// ```zig
/// try dialog.draw(screen.area(), theme.dialog("Quit", "Are you sure?", &.{ "Yes", "No" }));
/// ```
///
/// Returns the settings.
pub fn dialog(
    /// The theme.
    theme: Theme,
    /// Goes in the top line of the box.
    title: []const u8,
    /// The question.
    message: []const u8,
    /// The text of each button.
    buttons: []const []const u8,
) Dialog.DrawOptions {
    return .{
        .title = title,
        .message = message,
        .buttons = buttons,
        .style = theme.border_focused,
        .text_style = theme.text,
        .selected_style = theme.selected,
        .button_style = theme.button,
    };
}
