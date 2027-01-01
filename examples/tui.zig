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

const State = struct {
    list: Terminal.ListState = .{},
    filter: Terminal.TextField,
    /// The files that match the filter.
    names: [files.len][]const u8 = files,
    count: usize = files.len,
    /// Where the last frame drew the list, for the mouse.
    list_area: ?Terminal.Region = null,
    help: bool = false,
    ticks: usize = 0,
};

pub fn main(init: std.process.Init) !void {
    const session = Terminal.Session.start(init.io, init.gpa, .{ .mouse = true }) catch |err| switch (err) {
        error.NotATerminal => return std.log.err("the demo needs a terminal", .{}),
        else => |other| return other,
    };
    defer session.stop();

    var filter_buffer: [64]u8 = undefined;
    var state: State = .{ .filter = .init(&filter_buffer) };
    while (true) {
        try view(try session.frame(), &state);
        try session.render();

        const event = try session.next(.fromMilliseconds(100)) orelse {
            state.ticks += 1;
            continue;
        };
        if (!update(&state, event)) break;
    }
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
        .mouse => |mouse| click(state, mouse),
        .text => |text| state.filter.insert(text),
        .resize, .unknown => {},
    }
    match(state);

    return true;
}

fn click(state: *State, mouse: Terminal.Mouse) void {
    switch (mouse.action) {
        .scroll_up => state.list.select(state.list.selected -| 1, state.count),
        .scroll_down => state.list.select(state.list.selected + 1, state.count),
        .press => {
            const area = state.list_area orelse return;
            const cell = area.locate(mouse.position) orelse return;
            if (state.list.at(cell.row, state.count)) |index| state.list.select(index, state.count);
        },
        .release, .drag => {},
    }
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
    const side, const detail = body.splitColumns(.{ .{ .percent = 30 }, .fill });

    try draw.writeRule(header, header.columns, .{ .title = "stdx demo", .line = .heavy, .alignment = .centre });
    try drawFiles(side, state);
    try drawDetail(detail, state);
    footer.print("type to filter   up/down select   ? help   escape quit", .{ .dim = true });
    if (state.help) try drawHelp(body);
}

fn drawFiles(area: Terminal.Region, state: *State) !void {
    try draw.writeBox(area, &.{}, .{ .title = "Files", .width = area.columns, .height = area.rows });
    const filter, const list = area.inset(1).splitRows(.{ .{ .fixed = 2 }, .fill });
    state.filter.draw(filter, .{ .placeholder = "filter", .focused = !state.help });
    draw.writeList(list, state.names[0..state.count], &state.list, .{ .marker = " " });
    state.list_area = list;
}

fn drawDetail(area: Terminal.Region, state: *const State) !void {
    const name = if (state.count == 0) "no match" else state.names[state.list.selected];
    try draw.writeBox(area, &.{}, .{ .title = name, .width = area.columns, .height = area.rows });
    const spinner, const progress, const table = area.inset(2).splitRows(.{
        .{ .fixed = 2 }, .{ .fixed = 2 }, .fill,
    });
    spinner.print(draw.Spinner.dots.frame(state.ticks), .{ .foreground = .{ .basic = .green } });
    _ = spinner.printAt(.{ .column = 2 }, "building", .{});
    const done = @as(f64, @floatFromInt(state.ticks % 101)) / 100;
    try draw.writeProgressBar(progress, done, .{ .percent = true, .gradient = .{ .stops = &.{
        .{ .r = 255, .g = 94, .b = 98 },
        .{ .r = 64, .g = 201, .b = 255 },
    } } });

    var none: Terminal.ListState = .{};
    draw.writeTable(table, &.{
        &.{ "Screen", "the cells of a frame" },
        &.{ "Region", "a rectangle of the screen" },
        &.{ "Session", "setup and cleanup" },
    }, &none, .{ .widths = &.{ .{ .fixed = 10 }, .fill }, .header = &.{ "type", "holds" }, .selected_style = .{} });
}

/// A popup is drawn last, over the rest.
fn drawHelp(area: Terminal.Region) !void {
    const popup = area.centred(.{ .rows = 6, .columns = 40 });
    try draw.writeBox(popup, &.{ "letters          filter the files", "up, down, page   select", "?, escape        close", "ctrl-c           quit" }, .{
        .title = "Help",
        .line = .double,
        .width = popup.columns,
        .height = popup.rows,
    });
}
