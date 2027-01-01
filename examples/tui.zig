//! A small full screen program, to show `stdx.Io.Terminal.Session`. Run it with
//! `zig build demo`.

const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;
const draw = Terminal.draw;

const files = [_][]const u8{
    "Session.zig",   "Screen.zig", "Region.zig",   "render.zig", "cell.zig",
    "glyph.zig",     "canvas.zig", "draw.zig",     "list.zig",   "ListState.zig",
    "TextField.zig", "layout.zig", "terminal.zig", "Input.zig",  "input_parser.zig",
    "RawMode.zig",
};

/// The buttons of the footer.
const Button = enum { pause, help, clear, quit };

/// What a drag of the mouse changes. It stays until the button comes up, also
/// when the pointer leaves the part.
const Drag = enum { none, progress, paint, erase };

/// The parts that the last frame drew, so that the mouse can find them.
const Areas = struct {
    filter: ?Terminal.Region = null,
    list: ?Terminal.Region = null,
    progress: ?Terminal.Region = null,
    table: ?Terminal.Region = null,
    pad: ?Terminal.Region = null,
    help: ?Terminal.Region = null,
    buttons: std.EnumArray(Button, ?Terminal.Region) = .initFill(null),
};

const pad_rows = 64;
const pad_columns = 256;

const State = struct {
    list: Terminal.ListState = .{},
    table: Terminal.ListState = .{},
    filter: Terminal.TextField,
    /// The files that match the filter.
    names: [files.len][]const u8 = files,
    count: usize = files.len,
    areas: Areas = .{},
    drag: Drag = .none,
    /// The border between the two panels, and the one above the paint box.
    side: Terminal.Splitter = .{ .percent = 30, .min = 12, .rest_min = 24 },
    upper: Terminal.Splitter = .{ .direction = .rows, .size = 9, .min = 3, .rest_min = 3 },
    focused: bool = true,
    /// What the terminal says about its colours.
    scheme: Terminal.ColourScheme = .dark,
    painted: std.StaticBitSet(pad_rows * pad_columns) = .empty,
    help: bool = false,
    paused: bool = false,
    /// The progress, from 0 to 100.
    percent: usize = 0,
    ticks: usize = 0,
    /// Where the mouse is, after it moved or clicked.
    pointer_at: ?Terminal.Position = null,
    /// What the mouse did last, for the footer.
    note: [32]u8 = @splat(' '),
};

pub fn main(init: std.process.Init) !void {
    const session = Terminal.Session.start(init.io, init.gpa, .{ .hover = true, .focus = true, .colour_scheme = true }) catch |err| switch (err) {
        error.NotATerminal => return std.log.err("the demo needs a terminal", .{}),
        else => |other| return other,
    };
    defer session.stop();

    var filter_buffer: [64]u8 = undefined;
    var state: State = .{ .filter = .init(&filter_buffer) };
    // The animation follows the clock, because a moving mouse sends many events.
    const step: std.Io.Duration = .fromMilliseconds(100);
    var next_step = std.Io.Timestamp.now(init.io, .awake).addDuration(step);
    while (true) {
        try view(try session.frame(), &state);
        try session.render();

        const now = std.Io.Timestamp.now(init.io, .awake);
        const left = now.durationTo(next_step);
        if (left.nanoseconds <= 0) {
            advance(&state);
            next_step = now.addDuration(step);
            continue;
        }
        const event = try session.next(left) orelse continue;
        if (!update(&state, event)) break;
    }
}

/// Moves the animation by one step.
fn advance(state: *State) void {
    state.ticks += 1;
    // A drag on the bar holds it still.
    const holds = state.paused or !state.focused or state.drag == .progress;
    if (!holds) state.percent = (state.percent + 1) % 101;
}

/// Changes the state for an event. Returns `false` to end the program.
fn update(state: *State, event: Terminal.Event) bool {
    switch (event) {
        .key => |key| {
            if (key.is(.ctrl('c'))) return false;
            if (key.is(.escape)) {
                // Escape closes the help, then empties the filter, then ends.
                if (state.help) state.help = false else if (state.filter.len > 0) state.filter.clear() else return false;
            } else if (key.is(.char('?'))) {
                state.help = !state.help;
            } else if (!state.list.handle(key, state.count)) {
                _ = state.filter.handle(key);
            }
        },
        .mouse => |mouse| if (!onMouse(state, mouse)) return false,
        .text => |text| state.filter.insert(text),
        .focus => |focused| state.focused = focused,
        .colour_scheme => |scheme| state.scheme = scheme,
        .resize, .unknown => {},
    }
    match(state);

    return true;
}

/// Returns `false` when the user clicks the quit button.
fn onMouse(state: *State, mouse: Terminal.Mouse) bool {
    var note: std.Io.Writer = .fixed(&state.note);
    state.note = @splat(' ');
    // The note is short enough for the buffer.
    note.print("{t} {d},{d}", .{ mouse.action, mouse.position.row, mouse.position.column }) catch {};
    state.pointer_at = mouse.position;
    // The popup is on top, so the borders below it do not move.
    if (!state.help and (state.side.handle(mouse) or state.upper.handle(mouse))) return true;
    switch (mouse.action) {
        .move => {},
        .press => return press(state, mouse),
        .drag => drag(state, mouse.position),
        .release => state.drag = .none,
        .scroll_up => wheel(state, mouse.position, false),
        .scroll_down => wheel(state, mouse.position, true),
    }

    return true;
}

/// Gives the cell of `position` in a part that the last frame drew.
fn hit(area: ?Terminal.Region, position: Terminal.Position) ?Terminal.Position {
    const part = area orelse return null;

    return part.locate(position);
}

fn press(state: *State, mouse: Terminal.Mouse) bool {
    const areas = &state.areas;
    const at = mouse.position;
    // The popup is on top, so it gets the click. A click outside closes it.
    if (state.help) {
        if (hit(areas.help, at) == null) state.help = false;
        return true;
    }
    for (std.enums.values(Button)) |button| {
        if (hit(areas.buttons.get(button), at) != null) return push(state, button);
    }
    switch (partAt(state, at)) {
        .list => if (state.list.at(hit(areas.list, at).?.row, state.count)) |index| state.list.select(index, state.count),
        // The first row is the header.
        .table => if (state.table.at(hit(areas.table, at).?.row -| 1, rows.len)) |index| state.table.select(index, rows.len),
        .progress => state.drag = .progress,
        .pad => state.drag = if (mouse.button == .right) .erase else .paint,
        // The buttons and the borders are done above, and the filter takes no click.
        .button, .filter, .border, .none => {},
    }
    drag(state, at);

    return true;
}

/// A part of the screen that takes the mouse.
const Part = enum { none, button, filter, list, table, border, progress, pad };

fn partAt(state: *const State, at: Terminal.Position) Part {
    const areas = &state.areas;
    // A border comes first, because it is next to other parts.
    if (state.side.over(at) or state.upper.over(at)) return .border;
    if (hit(areas.filter, at) != null) return .filter;
    for (std.enums.values(Button)) |button| {
        if (hit(areas.buttons.get(button), at) != null) return .button;
    }
    if (hit(areas.list, at) != null) return .list;
    if (hit(areas.table, at) != null) return .table;
    if (hit(areas.progress, at) != null) return .progress;

    return if (hit(areas.pad, at) != null) .pad else .none;
}

fn drag(state: *State, at: Terminal.Position) void {
    switch (state.drag) {
        .none => {},
        .progress => {
            const bar = state.areas.progress orelse return;
            // The percentage takes the last 5 cells of the line.
            const width = @max(bar.columns -| 5, 2);
            const column = @min(at.column -| bar.position.column, width - 1);
            state.percent = @as(usize, column) * 100 / (width - 1);
        },
        .paint, .erase => {
            const cell = hit(state.areas.pad, at) orelse return;
            if (cell.row >= pad_rows or cell.column >= pad_columns) return;
            state.painted.setValue(@as(usize, cell.row) * pad_columns + cell.column, state.drag == .paint);
        },
    }
}

/// The wheel moves the part below the pointer.
fn wheel(state: *State, at: Terminal.Position, down: bool) void {
    if (hit(state.areas.list, at) != null) {
        const index = if (down) state.list.selected + 1 else state.list.selected -| 1;
        state.list.select(index, state.count);
    } else if (hit(state.areas.table, at) != null) {
        const index = if (down) state.table.selected + 1 else state.table.selected -| 1;
        state.table.select(index, rows.len);
    } else if (hit(state.areas.progress, at) != null) {
        state.percent = if (down) state.percent -| 5 else @min(state.percent + 5, 100);
    }
}

fn push(state: *State, button: Button) bool {
    switch (button) {
        .pause => state.paused = !state.paused,
        .help => state.help = true,
        .clear => state.painted = .empty,
        .quit => return false,
    }

    return true;
}

/// Keeps the names that hold the text of the filter.
fn match(state: *State) void {
    state.count = 0;
    for (files) |name| {
        if (std.ascii.findIgnoreCase(name, state.filter.text()) == null) continue;
        state.names[state.count] = name;
        state.count += 1;
    }
}

/// Draws one frame.
fn view(area: Terminal.Region, state: *State) !void {
    const header, const body, const footer = area.splitRows(.{ .{ .fixed = 1 }, .fill, .{ .fixed = 1 } });
    const side, const detail = state.side.areas(body);
    state.areas = .{};

    var title_buffer: [48]u8 = undefined;
    const focus = if (state.focused) "" else ", not focused";
    const title = try std.fmt.bufPrint(&title_buffer, "stdx demo, {t} terminal{s}", .{ state.scheme, focus });
    try draw.writeRule(header, header.columns, .{ .title = title, .line = .heavy, .alignment = .centre });
    try drawFiles(side, state);
    try drawDetail(detail, state);
    drawFooter(footer, state);
    // The popup is on top, so nothing below it reacts.
    if (state.help) return drawHelp(body, state);
    hover(area, state);
}

/// Shows what the mouse can do where it is: a shape for the pointer, and a mark
/// for a terminal that cannot change the shape.
fn hover(screen: Terminal.Region, state: *const State) void {
    const at = state.pointer_at orelse return;
    // A border that moves, or can move, comes before each part.
    for ([_]Terminal.Splitter{ state.side, state.upper }) |split| {
        if (split.pointer(at)) |shape| {
            screen.screen.pointer = shape;
            markBorder(screen, split);
            return;
        }
    }
    const part: Part = switch (state.drag) {
        .none => partAt(state, at),
        .progress => .progress,
        .paint, .erase => .pad,
    };
    screen.screen.pointer = switch (part) {
        // The borders are done above.
        .none, .border => .default,
        .button => .pointer,
        .filter => .text,
        .list => if (state.list.at(hit(state.areas.list, at).?.row, state.count) != null) .pointer else .default,
        // The first row is the header.
        .table => if (hit(state.areas.table, at).?.row > 0) .pointer else .default,
        .progress => if (state.drag == .progress) .grabbing else .grab,
        .pad => .crosshair,
    };
    if (part == .list) markFile(state, at);
}

/// Colours the border that the mouse can move.
fn markBorder(screen: Terminal.Region, split: Terminal.Splitter) void {
    const bounds = split.bounds orelse return;
    const colour: Terminal.Style = .{ .foreground = .{ .basic = .cyan } };
    const edge: u16 = @intCast(split.first -| 1);
    const row: u16 = @intCast(bounds.origin.y);
    const column: u16 = @intCast(bounds.origin.x);
    switch (split.direction) {
        .columns => screen.sub(
            .{ .row = row, .column = column + edge },
            .{ .rows = @intCast(bounds.size.height), .columns = 1 },
        ).fill("┃", colour),
        .rows => screen.sub(
            .{ .row = row + edge + 1, .column = column },
            .{ .rows = 1, .columns = @intCast(bounds.size.width) },
        ).fill("━", colour),
    }
}

/// Underlines the file below the pointer.
fn markFile(state: *const State, at: Terminal.Position) void {
    const list = state.areas.list.?;
    const row = list.locate(at).?.row;
    const index = state.list.at(row, state.count) orelse return;
    // The selected row has its own style.
    if (index == state.list.selected) return;
    _ = list.row(row).printAt(.{ .column = 1 }, state.names[index], .{ .underline = true });
}

fn drawFiles(area: Terminal.Region, state: *State) !void {
    try draw.writeBox(area, &.{}, .{ .title = "Files", .width = area.columns, .height = area.rows });
    const filter, const list = area.inset(1).splitRows(.{ .{ .fixed = 2 }, .fill });
    state.filter.draw(filter, .{ .placeholder = "filter", .focused = !state.help });
    draw.writeList(list, state.names[0..state.count], &state.list, .{ .marker = " " });
    state.areas.filter = filter.row(0);
    state.areas.list = list;
}

const rows: []const []const []const u8 = &.{
    &.{ "Screen", "the cells of a frame" },
    &.{ "Region", "a rectangle of the screen" },
    &.{ "Session", "setup and cleanup" },
    &.{ "Emoji", "🇦🇺 👍🏽 👩‍💻 ❤️ are 2 cells each |" },
};

fn drawDetail(area: Terminal.Region, state: *State) !void {
    const name = if (state.count == 0) "no match" else state.names[state.list.selected];
    try draw.writeBox(area, &.{}, .{ .title = name, .width = area.columns, .height = area.rows });
    const info, const pad = state.upper.areas(area.inset(1));
    const status, const progress, _, const table = info.splitRows(.{
        .{ .fixed = 1 }, .{ .fixed = 1 }, .{ .fixed = 1 }, .fill,
    });
    status.print(draw.Spinner.dots.frame(state.ticks), .{ .foreground = .{ .basic = .green } });
    _ = status.printAt(.{ .column = 2 }, "drag the bar, or turn the wheel on it", .{ .dim = true });
    const done = @as(f64, @floatFromInt(state.percent)) / 100;
    try draw.writeProgressBar(progress, done, .{ .percent = true, .gradient = .{ .stops = &.{
        .{ .r = 255, .g = 94, .b = 98 },
        .{ .r = 64, .g = 201, .b = 255 },
    } } });
    draw.writeTable(table, rows, &state.table, .{
        .widths = &.{ .{ .fixed = 10 }, .fill },
        .header = &.{ "type", "holds" },
    });
    try drawPad(pad, state);
    state.areas.progress = progress;
    state.areas.table = table;
}

/// A place to paint with the mouse.
fn drawPad(area: Terminal.Region, state: *State) !void {
    try draw.writeBox(area, &.{}, .{
        .title = "drag to paint, right drag to erase",
        .width = area.columns,
        .height = area.rows,
        .line = .dashed,
    });
    const inside = area.inset(1);
    for (0..@min(inside.rows, pad_rows)) |row| {
        for (0..@min(inside.columns, pad_columns)) |column| {
            if (!state.painted.isSet(row * pad_columns + column)) continue;
            const shade: u8 = @intCast(column * 255 / @max(inside.columns, 1));
            const colour: Terminal.Style = .{ .foreground = .{ .rgb = .{ .r = 255 - shade, .g = 120, .b = shade } } };
            _ = inside.printAt(.{ .row = @intCast(row), .column = @intCast(column) }, "█", colour);
        }
    }
    state.areas.pad = inside;
}

/// Writes the buttons, and what the mouse did last.
fn drawFooter(area: Terminal.Region, state: *State) void {
    const labels: std.EnumArray(Button, []const u8) = .init(.{
        .pause = if (state.paused) " resume " else " pause ",
        .help = " help ",
        .clear = " clear ",
        .quit = " quit ",
    });
    var column: u16 = 0;
    for (std.enums.values(Button)) |button| {
        const label = labels.get(button);
        const place = area.sub(.{ .column = column }, .{ .rows = 1, .columns = @intCast(label.len) });
        const under = hit(place, state.pointer_at orelse .{ .row = std.math.maxInt(u16) }) != null;
        place.print(label, .{
            .bold = true,
            // The buttons stand out from the background of the terminal.
            .foreground = .{ .basic = if (state.scheme == .dark) .black else .white },
            .background = .{ .basic = if (under and !state.help) .cyan else if (state.scheme == .dark) .white else .black },
        });
        state.areas.buttons.set(button, place);
        column += @intCast(label.len + 1);
    }
    _ = area.printAt(.{ .column = @max(column + 1, area.columns -| 16) }, &state.note, .{ .dim = true });
}

/// A popup is drawn last, over the rest.
fn drawHelp(area: Terminal.Region, state: *State) !void {
    const popup = area.centred(.{ .rows = 11, .columns = 48 });
    try draw.writeBox(popup, &.{
        "letters           filter the files",
        "arrows, page      select a file",
        "?, escape         close this",
        "ctrl-c            quit",
        "",
        "click             select, or press a button",
        "drag a border     resize the panels",
        "drag the bar      set the progress",
        "wheel             move what is below it",
    }, .{ .title = "Help", .line = .double, .width = popup.columns, .height = popup.rows });
    state.areas.help = popup;
}
