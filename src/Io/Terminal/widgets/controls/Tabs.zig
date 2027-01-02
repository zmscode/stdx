//! A row of titles, of which one is selected.
//!
//! ```zig
//! var tabs: stdx.Io.Terminal.Tabs = .{};
//! // For each event:
//! if (tabs.handle(event)) continue;
//! // In each frame:
//! tabs.draw(line, &.{ "Preview", "Info" }, .{});
//! if (tabs.selected == 1) drawInfo(below);
//! ```

const std = @import("std");
const terminal_module = @import("../../terminal.zig");
const input_parser = @import("../../input/input_parser.zig");
const glyph_module = @import("../../screen/glyph.zig");
const Region = @import("../../screen/Region.zig");

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context const line: stdx.Io.Terminal.Region = undefined;
// docs:context const below: stdx.Io.Terminal.Region = undefined;
// docs:context var tabs: stdx.Io.Terminal.Tabs = undefined;
// docs:context var drawInfo: *const fn (stdx.Io.Terminal.Region) void = undefined;

/// The type of this file.
const Tabs = @This();
const Style = terminal_module.Style;

/// The most tabs.
pub const tabs_max = 16;

/// The index of the selected tab, from 0.
selected: usize = 0,
/// Where the last `draw` wrote each title.
places: [tabs_max]?Region.Rect = @splat(null),
/// The tabs of the last `draw`.
count: usize = 0,

/// The settings of `draw`.
///
/// ```zig
/// // Two cells between the tabs.
/// tabs.draw(area.row(0), &.{ "Preview", "Info" }, .{ .gap = 2 });
/// ```
pub const DrawOptions = struct {
    /// The style of the tabs that are not selected.
    style: Style = .{ .dim = true },
    /// The style of the selected tab.
    selected_style: Style = .{ .bold = true, .underline = true },
    /// The cells between two tabs.
    gap: u16 = 1,
};

/// Writes the titles on the first line of `area`, each with a space at both sides.
/// Titles that do not fit are cut or not shown, but the keys can select them. It
/// keeps the places of the titles for the clicks that `handle` gets.
///
/// `titles` has at most `tabs_max` items. More is an assertion failure.
///
/// ```zig
/// tabs.draw(area.row(0), &.{ "Preview", "Info" }, .{});
/// ```
pub fn draw(
    /// The tabs.
    tabs: *Tabs,
    /// Where to write.
    area: Region,
    /// At most `tabs_max` titles.
    titles: []const []const u8,
    /// The styles.
    options: DrawOptions,
) void {
    std.debug.assert(titles.len <= tabs_max);
    tabs.count = titles.len;
    tabs.selected = @min(tabs.selected, titles.len -| 1);
    tabs.places = @splat(null);
    var column: u16 = 0;
    for (titles, 0..) |title, index| {
        const width: u16 = @intCast(@min(glyph_module.textWidth(title) + 2, area.columns));
        const place = area.sub(.{ .column = column }, .{ .rows = 1, .columns = width });
        const style = if (index == tabs.selected) options.selected_style else options.style;
        place.fill(" ", style);
        _ = place.printAt(.{ .column = 1 }, title, style);
        if (place.columns > 0) tabs.places[index] = place.rect();
        column +|= width +| options.gap;
    }
}

/// Selects a tab with a click of any button of the mouse on its title, or with
/// Left and Right. The keys go from the last tab to the first, and back. A key
/// with a modifier does nothing. Give it key events only while the tabs have the
/// focus.
///
/// ```zig
/// if (tabs.handle(event)) continue;
/// ```
///
/// Returns `true` when it used the event. Before the first `draw`, it returns
/// `false`.
pub fn handle(
    /// The tabs.
    tabs: *Tabs,
    /// The event.
    event: input_parser.Event,
) bool {
    switch (event) {
        .key => |key| {
            if (tabs.count == 0) return false;
            if (key.is(.left)) {
                tabs.selected = (tabs.selected + tabs.count - 1) % tabs.count;
            } else if (key.is(.right)) {
                tabs.selected = (tabs.selected + 1) % tabs.count;
            } else return false;

            return true;
        },
        .mouse => |mouse| {
            if (mouse.action != .press) return false;
            const point: Region.Point = .{ .x = mouse.position.column, .y = mouse.position.row };
            for (tabs.places[0..tabs.count], 0..) |place, index| {
                if (place == null or !place.?.contains(point)) continue;
                tabs.selected = index;

                return true;
            }

            return false;
        },
        .resize, .focus, .colour_scheme, .text, .unknown, .wake => return false,
    }
}
