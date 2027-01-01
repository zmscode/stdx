//! A small full screen program, to show `stdx.Io.Terminal.Session`. Run it with
//! `zig build demo`.

const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;
const draw = Terminal.draw;

const files = [_][]const u8{ "Session.zig", "Screen.zig", "Region.zig", "render.zig", "draw.zig", "layout.zig" };

const State = struct {
    selected: u16 = 0,
    help: bool = false,
    ticks: usize = 0,
    /// What the last event was, for the footer.
    last: [48]u8 = @splat(' '),
};

pub fn main(init: std.process.Init) !void {
    const session = Terminal.Session.start(init.io, init.gpa, .{ .mouse = true }) catch |err| switch (err) {
        error.NotATerminal => return std.log.err("the demo needs a terminal", .{}),
        else => |other| return other,
    };
    defer session.stop();

    var state: State = .{};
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
    state.last = @splat(' ');
    switch (event) {
        .key => |key| {
            if (key.is(.char('q')) or key.is(.ctrl('c'))) return false;
            if (key.is(.up) or key.is(.char('k'))) state.selected -|= 1;
            if (key.is(.down) or key.is(.char('j'))) state.selected += 1;
            if (key.is(.char('?'))) state.help = !state.help;
            if (key.is(.escape)) state.help = false;
            _ = std.fmt.bufPrint(&state.last, "key: {t}", .{key.code}) catch {};
        },
        .mouse => |mouse| {
            // The first file is on line 2 of the screen.
            if (mouse.action == .press and mouse.position.row >= 2) state.selected = mouse.position.row - 2;
            _ = std.fmt.bufPrint(&state.last, "mouse: {d},{d}", .{ mouse.position.row, mouse.position.column }) catch {};
        },
        .text => |text| _ = std.fmt.bufPrint(&state.last, "paste: {d} bytes", .{text.len}) catch {},
        .resize, .unknown => {},
    }
    state.selected = @min(state.selected, files.len - 1);

    return true;
}

/// Draws one frame.
fn view(area: Terminal.Region, state: *const State) !void {
    const header, const body, const footer = area.splitRows(.{ .{ .cells = 1 }, .fill, .{ .cells = 1 } });
    const list, const detail = body.splitColumns(.{ .{ .percent = 30 }, .fill });

    try draw.writeRule(header, header.columns, .{ .title = "stdx demo", .line = .heavy, .alignment = .centre });
    try drawList(list, state.selected);
    try drawDetail(detail, state);

    footer.print("q quit   up/down select   ? help", .{ .dim = true });
    _ = footer.printAt(.{ .column = footer.columns -| 20 }, &state.last, .{ .dim = true });
    if (state.help) try drawHelp(body);
}

fn drawList(area: Terminal.Region, selected: u16) !void {
    try draw.writeBox(area, &.{}, .{ .title = "Files", .width = area.columns, .height = area.rows });
    const inside = area.inset(1);
    for (files, 0..) |name, index| {
        const row: u16 = @intCast(index);
        const chosen = row == selected;
        const style: Terminal.Style = if (chosen)
            .{ .bold = true, .foreground = .{ .basic = .black }, .background = .{ .basic = .cyan } }
        else
            .{};
        if (chosen) inside.row(row).fill(" ", style);
        _ = inside.printAt(.{ .row = row, .column = 1 }, name, style);
    }
}

fn drawDetail(area: Terminal.Region, state: *const State) !void {
    try draw.writeBox(area, &.{}, .{
        .title = files[state.selected],
        .width = area.columns,
        .height = area.rows,
    });
    const inside = area.inset(2);
    const done = @as(f64, @floatFromInt(state.ticks % 101)) / 100;
    inside.row(0).print(draw.Spinner.dots.frame(state.ticks), .{ .foreground = .{ .basic = .green } });
    _ = inside.printAt(.{ .column = 2 }, "building", .{});
    try draw.writeProgressBar(inside.row(2), done, .{ .percent = true, .gradient = .{ .stops = &.{
        .{ .r = 255, .g = 94, .b = 98 },
        .{ .r = 64, .g = 201, .b = 255 },
    } } });

    var values: [40]u64 = undefined;
    for (&values, 0..) |*value, index| value.* = (index + state.ticks) * 7 % 13;
    try draw.writeSparkline(inside.row(4), &values, .{ .style = .{ .foreground = .{ .basic = .yellow } } });
}

/// A popup is drawn last, over the rest.
fn drawHelp(area: Terminal.Region) !void {
    const popup = area.sub(
        .{ .row = area.rows / 2 -| 3, .column = area.columns / 2 -| 18 },
        .{ .rows = 6, .columns = 36 },
    );
    try draw.writeBox(popup, &.{ "up, down, j, k   select", "mouse click      select", "?, escape        close", "q, ctrl-c        quit" }, .{
        .title = "Help",
        .line = .double,
        .width = popup.columns,
        .height = popup.rows,
    });
}
