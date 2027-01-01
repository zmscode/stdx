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
const draw_module = @import("draw/draw.zig");
const list_module = @import("draw/list.zig");
const TextView = @import("widgets/TextView.zig");
const Tabs = @import("widgets/Tabs.zig");
const Dialog = @import("widgets/Dialog.zig");
const Region = @import("screen/Region.zig");

const Theme = @This();
const Style = terminal_module.Style;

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
/// files.draw(area.inset(1));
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
    try draw_module.writeBox(area, &.{}, .{
        .title = title,
        .width = area.columns,
        .height = area.rows,
        .style = if (is_focused) theme.border_focused else theme.border,
        .title_style = .{ .bold = is_focused },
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
        .selected_style = theme.selected,
        .button_style = theme.button,
    };
}
