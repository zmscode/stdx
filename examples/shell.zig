//! Two panels, each with a live program. Run it with `zig build shell`, or give it
//! two commands: `zig build shell -- "ls --color" "zig version"`.
//!
//! `Ctrl-]` is the key of the program itself, which no shell uses. After it:
//! `o` or an arrow moves the focus, `n` starts the command again, `q` quits, and
//! a second `Ctrl-]` sends it to the panel. A click also moves the focus.

const std = @import("std");
const stdx = @import("stdx");

const Terminal = stdx.Io.Terminal;
const TerminalPane = Terminal.TerminalPane;
const Region = Terminal.Region;

pub const panic = Terminal.panic;

const prefix: Terminal.Key = .ctrl(']');

const App = struct {
    io: std.Io,
    gpa: std.mem.Allocator,
    environ: *const std.process.Environ.Map,
    session: *Terminal.Session,
    commands: [2]?[]const u8,
    panes: [2]*TerminalPane,
    areas: [2]Region = undefined,
    focus: usize = 0,
    waits_for_command: bool = false,
    is_open: bool = true,

    /// Starts the command of a panel, or a shell.
    fn open(app: *App, index: usize) !*TerminalPane {
        const shell = app.environ.get("SHELL") orelse "/bin/sh";
        const argv: []const []const u8 = if (app.commands[index]) |line|
            &.{ shell, "-c", line }
        else
            &.{shell};
        return .start(app.io, app.gpa, .{ .argv = argv, .environ = app.environ, .session = app.session });
    }

    fn draw(app: *App) !void {
        const whole = try app.session.frame();
        const body, const footer = whole.splitRows(.{ .fill, .{ .fixed = 1 } });
        const halves = body.splitColumns(.{ .{ .percent = 50 }, .fill });
        for (halves, 0..) |half, index| app.areas[index] = app.drawFrame(half, index);
        for (app.panes, app.areas, 0..) |pane, area, index| {
            pane.draw(area, .{ .focused = index == app.focus });
        }
        app.drawFooter(footer);
        try app.session.render();
    }

    /// Draws the border and title of a panel, and returns its inside.
    fn drawFrame(app: *App, area: Region, index: usize) Region {
        const focused = index == app.focus;
        const colour: Terminal.Colour = if (focused) .{ .basic = .cyan } else .{ .basic = .bright_black };
        const style: Terminal.Style = .{ .foreground = colour };
        const last = area.rows -| 1;
        const right = area.columns -| 1;
        for (1..area.columns -| 1) |column| {
            _ = area.printAt(.{ .column = @intCast(column) }, "─", style);
            _ = area.printAt(.{ .row = last, .column = @intCast(column) }, "─", style);
        }
        for (1..area.rows -| 1) |row| {
            _ = area.printAt(.{ .row = @intCast(row) }, "│", style);
            _ = area.printAt(.{ .row = @intCast(row), .column = right }, "│", style);
        }
        _ = area.printAt(.{}, "╭", style);
        _ = area.printAt(.{ .column = right }, "╮", style);
        _ = area.printAt(.{ .row = last }, "╰", style);
        _ = area.printAt(.{ .row = last, .column = right }, "╯", style);

        const pane = app.panes[index];
        const title = if (pane.title().len > 0) pane.title() else app.commands[index] orelse "shell";
        const bar = area.sub(.{ .column = 2 }, .{ .rows = 1, .columns = area.columns -| 4 });
        const end = bar.printAt(.{}, if (focused) " ● " else " ○ ", style);
        const name_end = bar.printAt(.{ .column = end }, title, .{ .bold = focused, .foreground = colour });
        _ = bar.printAt(.{ .column = name_end }, " ", style);
        return area.inset(1);
    }

    fn drawFooter(app: *App, footer: Region) void {
        const dim: Terminal.Style = .{ .dim = true };
        const key: Terminal.Style = .{ .bold = true, .foreground = .{ .basic = .cyan } };
        var column: u16 = 1;
        if (app.waits_for_command) {
            column = footer.printAt(.{ .column = column }, " PREFIX ", .{ .bold = true, .reverse = true });
            column += 2;
        }
        const hints = [_][2][]const u8{
            .{ "ctrl-]", if (app.waits_for_command) "send it" else "then" }, .{ "o", "switch" },
            .{ "n", "restart" },                                             .{ "q", "quit" },
        };
        for (hints) |hint| {
            column = footer.printAt(.{ .column = column }, hint[0], key);
            column = footer.printAt(.{ .column = column + 1 }, hint[1], dim) + 3;
        }
    }

    fn handle(app: *App, event: Terminal.Event) !void {
        switch (event) {
            .key => |key| {
                if (app.waits_for_command) return app.command(key);
                if (key.is(prefix)) {
                    app.waits_for_command = true;
                    return;
                }
            },
            // The wheel moves the panel below the pointer, and a click takes the focus.
            .mouse => |mouse| for (app.areas, app.panes, 0..) |area, pane, index| {
                if (area.locate(mouse.position) == null) continue;
                if (mouse.action == .press) app.focus = index;
                _ = try pane.handle(area, event);
                return;
            },
            .text, .focus => {},
            .resize, .colour_scheme, .unknown, .wake => return,
        }
        if (event == .mouse) return;
        _ = try app.panes[app.focus].handle(app.areas[app.focus], event);
    }

    /// Does the key after the prefix.
    fn command(app: *App, key: Terminal.Key) !void {
        app.waits_for_command = false;
        if (key.is(prefix)) {
            _ = try app.panes[app.focus].handle(app.areas[app.focus], .{ .key = key });
            return;
        }
        switch (key.code) {
            .tab => app.focus = 1 - app.focus,
            .left => app.focus = 0,
            .right => app.focus = 1,
            .char => |letter| switch (letter) {
                'q' => app.is_open = false,
                'o' => app.focus = 1 - app.focus,
                'n' => try app.restart(),
                // lint:allow switch_else: each other letter does nothing.
                else => {},
            },
            // lint:allow switch_else: each other key does nothing.
            else => {},
        }
    }

    fn restart(app: *App) !void {
        const new = try app.open(app.focus);
        app.panes[app.focus].stop();
        app.panes[app.focus] = new;
    }
};

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const session: *Terminal.Session = try .start(init.io, init.gpa, .{
        .mouse = true,
        .wake = true,
        .extended_keys = false,
        .focus = true,
        .environ = init.environ_map,
    });
    defer session.stop();

    var app: App = .{
        .io = init.io,
        .gpa = init.gpa,
        .environ = init.environ_map,
        .session = session,
        .commands = .{ if (args.len > 1) args[1] else null, if (args.len > 2) args[2] else null },
        .panes = undefined,
    };
    app.panes[0] = try app.open(0);
    defer app.panes[0].stop();
    app.panes[1] = try app.open(1);
    defer app.panes[1].stop();

    while (app.is_open) {
        for (app.panes) |pane| try pane.update();
        try app.draw();
        const event = try session.next(null) orelse continue;
        try app.handle(event);
    }
}
