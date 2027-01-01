//! A full screen dashboard of a made-up system: meters, charts, a table that sorts
//! and filters, a treemap, a profile and a log. Drag a border to resize, press `z`
//! to zoom a panel, `t` to change the theme and `?` for all keys.
//!
//! Run it with `zig build dashboard`. `zig build dashboard -- --snapshot 130 40`
//! writes one frame, and keys after the size press them first.

const std = @import("std");
const Io = std.Io;
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;
const draw = Terminal.draw;
const Region = Terminal.Region;
const Style = Terminal.Style;
const Colour = Terminal.Colour;
const Rgb = Terminal.Rgb;
const Key = Terminal.Key;
const Splitter = Terminal.Splitter;
const DataTable = Terminal.DataTable;
const LogView = Terminal.LogView;
const TerminalPane = Terminal.TerminalPane;

/// The key that leaves the terminal panel. Each other key goes to its program.
const leave: Key = .ctrl(']');

const step_ms = 250;
const events_max = 256;
const history_len = 120;
const cores_len = 8;

/// The colours of one theme.
const Theme = struct {
    name: []const u8,
    back: Rgb,
    text: Rgb,
    muted: Rgb,
    line: Rgb,
    accent: Rgb,
    good: Rgb,
    warn: Rgb,
    bad: Rgb,
    band: Rgb,
    stripe: Rgb,
    chosen: Rgb,
    series: [4]Rgb,
};

const themes = [_]Theme{
    .{ .name = "midnight", .back = hex("#11121d"), .text = hex("#c8d0f0"), .muted = hex("#6b739c"), .line = hex("#2e3250"), .accent = hex("#7aa2f7"), .good = hex("#8fd694"), .warn = hex("#f0c674"), .bad = hex("#f7768e"), .band = hex("#1f2135"), .stripe = hex("#16182a"), .chosen = hex("#33406b"), .series = .{ hex("#7aa2f7"), hex("#bb9af7"), hex("#5fd7c0"), hex("#ff9e64") } },
    .{ .name = "ember", .back = hex("#1c1714"), .text = hex("#f0e0c8"), .muted = hex("#93826d"), .line = hex("#43362c"), .accent = hex("#ff9f43"), .good = hex("#b8cc52"), .warn = hex("#ffd166"), .bad = hex("#ff6b5b"), .band = hex("#2d231d"), .stripe = hex("#231d18"), .chosen = hex("#5a3a22"), .series = .{ hex("#ff9f43"), hex("#e85d75"), hex("#d4b483"), hex("#7fb685") } },
    .{ .name = "paper", .back = hex("#f7f5ef"), .text = hex("#22262e"), .muted = hex("#6e6a62"), .line = hex("#cfc9ba"), .accent = hex("#1f5fbf"), .good = hex("#1d7a3a"), .warn = hex("#9a6200"), .bad = hex("#b3261e"), .band = hex("#e7e2d4"), .stripe = hex("#efebe0"), .chosen = hex("#c9daf8"), .series = .{ hex("#1f5fbf"), hex("#7b3fb3"), hex("#0f7c70"), hex("#b4541a") } },
};

/// Reads a colour of a theme.
fn hex(comptime text: []const u8) Rgb {
    return Rgb.parse(text) catch unreachable; // the text is a constant
}

const Panel = enum {
    system,
    traffic,
    services,
    memory,
    profile,
    events,
    terminal,

    fn title(panel: Panel) []const u8 {
        return switch (panel) {
            .system => "system",
            .traffic => "traffic",
            .services => "services",
            .memory => "memory map",
            .profile => "profile",
            .events => "events",
            .terminal => "terminal",
        };
    }
};
const panels = std.enums.values(Panel);

/// One node of the layout: a panel, or two nodes with a border between them.
const Node = struct {
    split: ?Splitter = null,
    first: u8 = 0,
    second: u8 = 0,
    panel: Panel = .system,

    fn cut(direction: Splitter.Direction, percent: u8, first: u8, second: u8) Node {
        const min: u16 = if (direction == .columns) 22 else 5;
        return .{ .split = .{ .direction = direction, .percent = percent, .min = min, .rest_min = min }, .first = first, .second = second };
    }

    fn leaf(panel: Panel) Node {
        return .{ .panel = panel };
    }
};

const layout_default = [_]Node{
    .cut(.columns, 34, 1, 2),
    .cut(.rows, 56, 3, 4),
    .cut(.rows, 34, 5, 6),
    .leaf(.system),
    .leaf(.memory),
    .leaf(.traffic),
    .cut(.rows, 44, 7, 8),
    .leaf(.services),
    .cut(.columns, 48, 9, 10),
    .cut(.rows, 50, 11, 12),
    .leaf(.terminal),
    .leaf(.profile),
    .leaf(.events),
};

const Service = struct {
    name: []const u8,
    group: []const u8,
    cpu: f64,
    memory: f64,
    requests: f64,
    latency: f64,
    trend: [12]u8 = @splat(2),
    down: u16 = 0,

    fn health(service: Service) enum { up, slow, down } {
        if (service.down > 0) return .down;
        return if (service.latency > 180 or service.cpu > 80) .slow else .up;
    }
};

const services_start = [_]Service{
    .{ .name = "gateway", .group = "edge", .cpu = 34, .memory = 512, .requests = 1840, .latency = 22 },
    .{ .name = "cdn-sync", .group = "edge", .cpu = 8, .memory = 128, .requests = 120, .latency = 48 },
    .{ .name = "auth", .group = "edge", .cpu = 19, .memory = 384, .requests = 760, .latency = 31 },
    .{ .name = "api", .group = "core", .cpu = 57, .memory = 1420, .requests = 1310, .latency = 64 },
    .{ .name = "billing", .group = "core", .cpu = 12, .memory = 610, .requests = 90, .latency = 140 },
    .{ .name = "search", .group = "core", .cpu = 71, .memory = 2200, .requests = 430, .latency = 190 },
    .{ .name = "feed", .group = "core", .cpu = 28, .memory = 740, .requests = 520, .latency = 75 },
    .{ .name = "postgres", .group = "data", .cpu = 44, .memory = 4100, .requests = 2300, .latency = 9 },
    .{ .name = "redis", .group = "data", .cpu = 16, .memory = 900, .requests = 5100, .latency = 2 },
    .{ .name = "kafka", .group = "data", .cpu = 37, .memory = 1800, .requests = 960, .latency = 12 },
    .{ .name = "mailer", .group = "jobs", .cpu = 6, .memory = 260, .requests = 14, .latency = 210 },
    .{ .name = "indexer", .group = "jobs", .cpu = 63, .memory = 1100, .requests = 47, .latency = 120 },
    .{ .name = "reports", .group = "jobs", .cpu = 21, .memory = 700, .requests = 6, .latency = 95 },
};
const services_len = services_start.len;
const groups = [_][]const u8{ "edge", "core", "data", "jobs" };

const Function = struct { name: []const u8, calls: f64, p50: f64, p99: f64 };

const functions_start = [_]Function{
    .{ .name = "json.parse", .calls = 48_210, .p50 = 0.8, .p99 = 4.1 },
    .{ .name = "db.query", .calls = 9_120, .p50 = 3.2, .p99 = 38 },
    .{ .name = "render.page", .calls = 2_004, .p50 = 11, .p99 = 61 },
    .{ .name = "auth.verify", .calls = 21_877, .p50 = 0.4, .p99 = 1.9 },
    .{ .name = "cache.get", .calls = 91_330, .p50 = 0.1, .p99 = 0.7 },
    .{ .name = "gzip.write", .calls = 6_480, .p50 = 1.7, .p99 = 9.4 },
    .{ .name = "sort.merge", .calls = 1_150, .p50 = 2.6, .p99 = 14 },
};
const functions_len = functions_start.len;

const Binding = struct { key: []const u8, label: []const u8 };
const bindings = [_]Binding{
    .{ .key = "1-7 Tab", .label = "focus a panel" },
    .{ .key = "ctrl-]", .label = "leave the terminal" },
    .{ .key = "z", .label = "zoom the panel" },
    .{ .key = "x  0", .label = "hide a panel, show all" },
    .{ .key = "< >  - +", .label = "width and height" },
    .{ .key = "drag", .label = "move a border" },
    .{ .key = "/", .label = "filter the services" },
    .{ .key = "←→ r", .label = "sort a table" },
    .{ .key = "t", .label = "next theme" },
    .{ .key = "space", .label = "pause" },
    .{ .key = "?", .label = "this help" },
    .{ .key = "q", .label = "quit" },
};

/// The text of the cells of the tables, kept between frames.
const Cells = struct {
    text: [services_len * 6 + functions_len * 5][32]u8 = undefined,
    used: usize = 0,

    fn print(cells: *Cells, comptime format: []const u8, args: anytype) []const u8 {
        const buffer = &cells.text[cells.used];
        cells.used += 1;
        return std.fmt.bufPrint(buffer, format, args) catch buffer[0..0]; // 32 bytes hold each value
    }
};

const Dashboard = struct {
    theme_index: usize = 0,
    nodes: [layout_default.len]Node = layout_default,
    hidden: std.EnumSet(Panel) = .empty,
    focused: Panel = .services,
    zoomed: bool = false,
    help: bool = false,
    paused: bool = false,
    filtering: bool = false,
    filter_buffer: [24]u8 = undefined,
    filter: Terminal.TextField = undefined,
    tick: u64 = 0,
    prng: std.Random.DefaultPrng = .init(7),
    services: [services_len]Service = services_start,
    functions: [functions_len]Function = functions_start,
    cores: [cores_len]f64 = .{ 42, 61, 18, 77, 35, 29, 88, 51 },
    requests: [history_len]f64 = undefined,
    errors: [history_len]f64 = undefined,
    load: [history_len]f64 = @splat(40),
    table: DataTable = .{ .sort_column = 3, .descending = true, .selected_id = 4 },
    profile: DataTable = .{ .sort_column = 3, .descending = true },
    order: [services_len]usize = undefined,
    shown: usize = 0,
    profile_order: [functions_len]usize = undefined,
    cells: Cells = .{},
    cell_store: [services_len * 7 + functions_len * 5]DataTable.Cell = undefined,
    rows: [services_len]DataTable.Row = undefined,
    function_rows: [functions_len]DataTable.Row = undefined,
    trend_text: [services_len][12 * 3]u8 = undefined,
    share_text: [functions_len][8 * 3]u8 = undefined,
    lines: [200]LogView.Line = undefined,
    log: LogView = undefined,
    areas: [panels.len]?Region = @splat(null),
    map_items: [groups.len]draw.TreemapItem = undefined,
    map_children: [groups.len][services_len]draw.TreemapItem = undefined,
    map_detail: [groups.len][16]u8 = undefined,
    child_detail: [groups.len][services_len][8]u8 = undefined,
    map_area: ?Region = null,
    /// The shell of the terminal panel. A snapshot has none.
    pane: ?*TerminalPane = null,

    fn setUp(dash: *Dashboard) void {
        dash.filter = .init(&dash.filter_buffer);
        dash.log = .{ .lines = &dash.lines };
        for (0..history_len) |_| dash.advance();
        dash.log.clear();
        dash.note(.info, "gateway", "listening on :443");
        dash.note(.info, "postgres", "checkpoint complete");
        dash.note(.warn, "search", "queue depth 412");
        dash.note(.info, "api", "deploy v2.41 healthy");
        dash.note(.err, "mailer", "smtp timeout, retrying");
    }

    fn theme(dash: *const Dashboard) Theme {
        return themes[dash.theme_index];
    }

    /// A colour on the background of the theme.
    fn fg(dash: *const Dashboard, colour: Rgb) Style {
        return .{ .foreground = .{ .rgb = colour }, .background = .{ .rgb = dash.theme().back } };
    }

    fn strong(dash: *const Dashboard, colour: Rgb) Style {
        var style = dash.fg(colour);
        style.bold = true;
        return style;
    }

    fn note(dash: *Dashboard, level: LogView.Level, source: []const u8, text: []const u8) void {
        var time: [16]u8 = undefined;
        var line: [96]u8 = undefined;
        const seconds = 12 * 3600 + dash.tick * step_ms / 1000;
        const clock = std.fmt.bufPrint(&time, "{d:0>2}:{d:0>2}:{d:0>2}", .{ seconds / 3600 % 24, seconds / 60 % 60, seconds % 60 }) catch return;
        const both = std.fmt.bufPrint(&line, "{s: <8} {s}", .{ source, text }) catch return;
        dash.log.push(level, clock, both);
    }

    /// Moves a value by a random step, and keeps it in its limits.
    fn walk(dash: *Dashboard, value: f64, step: f64, low: f64, high: f64) f64 {
        const move = (dash.prng.random().float(f64) - 0.5) * 2 * step;
        return std.math.clamp(value + move, low, high);
    }

    fn advance(dash: *Dashboard) void {
        dash.tick += 1;
        const random = dash.prng.random();
        var load: f64 = 0;
        for (&dash.cores) |*core| {
            core.* = dash.walk(core.*, 9, 3, 99);
            load += core.* / cores_len;
        }
        std.mem.copyForwards(f64, dash.load[0 .. history_len - 1], dash.load[1..]);
        dash.load[history_len - 1] = load;
        var total: f64 = 0;
        for (&dash.services, services_start) |*service, start| {
            service.cpu = dash.walk(service.cpu * 0.95 + start.cpu * 0.05, 4, 1, 99);
            service.requests = dash.walk(service.requests * 0.95 + start.requests * 0.05, start.requests / 14, 1, 9000);
            service.latency = dash.walk(service.latency * 0.92 + start.latency * 0.08, start.latency / 8 + 1, 1, 900);
            service.memory = dash.walk(service.memory, start.memory / 100, start.memory / 2, start.memory * 2);
            service.down -|= 1;
            total += service.requests;
            if (dash.tick % 2 == 0) {
                std.mem.copyForwards(u8, service.trend[0..11], service.trend[1..]);
                service.trend[11] = @intFromFloat(std.math.clamp(service.latency / start.latency * 3.5, 0, 7));
            }
        }
        std.mem.copyForwards(f64, dash.requests[0 .. history_len - 1], dash.requests[1..]);
        std.mem.copyForwards(f64, dash.errors[0 .. history_len - 1], dash.errors[1..]);
        const wave = @sin(@as(f64, @floatFromInt(dash.tick)) / 9);
        dash.requests[history_len - 1] = total / 100 + wave * 30 + random.float(f64) * 8;
        dash.errors[history_len - 1] = 12 + @max(wave, 0) * 25 + random.float(f64) * 6;
        for (&dash.functions) |*function| {
            function.calls += random.float(f64) * 40;
            function.p99 = dash.walk(function.p99, function.p99 / 20, function.p50, 120);
        }
        if (random.uintLessThan(u8, 10) == 0) dash.chatter(random);
    }

    fn chatter(dash: *Dashboard, random: std.Random) void {
        const service = &dash.services[random.uintLessThan(usize, services_len)];
        const roll = random.uintLessThan(u8, 20);
        if (roll == 0) service.down = 24;
        const level: LogView.Level, const text: []const u8 = switch (roll) {
            0 => .{ .err, "health check failed" },
            1...4 => .{ .warn, "slow response, over budget" },
            5...8 => .{ .debug, "gc cycle 3.1 ms" },
            else => .{ .info, "request batch flushed" },
        };
        dash.note(level, service.name, text);
    }

    fn frame(dash: *Dashboard, area: Region) void {
        const t = dash.theme();
        area.fill(" ", dash.fg(t.text));
        dash.areas = @splat(null);
        dash.map_area = null;
        const tall = area.rows >= 32 and area.columns >= 100;
        const head_rows: u32 = if (tall) 4 else 1;
        const parts = area.splitRows(.{ Terminal.Length{ .fixed = head_rows }, .fill, Terminal.Length{ .fixed = 1 } });
        dash.buildRows();
        if (tall) dash.banner(parts[0]) else dash.headline(parts[0]);
        for (&dash.nodes) |*node| {
            if (node.split) |*split| split.bounds = null;
        }
        if (dash.zoomed) dash.panel(dash.focused, parts[1]) else dash.tree(0, parts[1]);
        dash.footer(parts[2]);
        if (dash.help) dash.popup(area);
    }

    /// Tells if a node has a panel to show.
    fn visible(dash: *const Dashboard, index: u8) bool {
        const node = dash.nodes[index];
        if (node.split == null) return !dash.hidden.contains(node.panel);
        return dash.visible(node.first) or dash.visible(node.second);
    }

    fn tree(dash: *Dashboard, index: u8, area: Region) void {
        const node = &dash.nodes[index];
        if (node.split == null) return dash.panel(node.panel, area);
        if (!dash.visible(node.first)) return dash.tree(node.second, area);
        if (!dash.visible(node.second)) return dash.tree(node.first, area);
        const parts = node.split.?.areas(area);
        dash.tree(node.first, parts[0]);
        dash.tree(node.second, parts[1]);
    }

    /// Gives the number of the services in a state.
    fn count(dash: *const Dashboard, health: anytype) usize {
        var number: usize = 0;
        for (dash.services) |service| number += @intFromBool(service.health() == health);
        return number;
    }

    /// Writes coloured counts of the services, and gives the column after them.
    fn chips(dash: *const Dashboard, line: Region, start: u16) u16 {
        const t = dash.theme();
        var column = start;
        var buffer: [24]u8 = undefined;
        const sets = [_]struct { usize, []const u8, Rgb }{
            .{ dash.count(.up), "up", t.good },
            .{ dash.count(.slow), "slow", t.warn },
            .{ dash.count(.down), "down", t.bad },
        };
        for (sets) |set| {
            const text = std.fmt.bufPrint(&buffer, " ● {d} {s} ", .{ set[0], set[1] }) catch continue;
            var style = dash.strong(set[2]);
            style.background = .{ .rgb = t.band };
            column = line.printAt(.{ .column = column }, text, style) + 1;
        }
        return column;
    }

    fn headline(dash: *const Dashboard, line: Region) void {
        const t = dash.theme();
        draw.writeGradient(line, " ▌STDX OPS ", .{ .stops = &.{ t.series[0], t.series[1] } }, dash.strong(t.accent)) catch unreachable; // a region has no errors
        const end = dash.chips(line, 13);
        dash.status(line, end);
    }

    fn banner(dash: *const Dashboard, area: Region) void {
        const t = dash.theme();
        const gradient: draw.Gradient = .{ .stops = &.{ t.series[0], t.series[1], t.series[3] } };
        const name = area.sub(.{ .column = 2 }, .{ .rows = 3, .columns = area.columns -| 2 });
        draw.writeBanner(name, "STDX OPS", .{ .style = dash.fg(t.accent), .gradient = gradient });
        const column = draw.bannerWidth("STDX OPS") + 6;
        _ = area.printAt(.{ .row = 0, .column = column }, "production · ap-southeast-2", dash.fg(t.muted));
        _ = dash.chips(area.row(1), column);
        var buffer: [64]u8 = undefined;
        const text = std.fmt.bufPrint(&buffer, "{d:.0} req/s · {d:.0} errors/min", .{ dash.requests[history_len - 1] * 100, dash.errors[history_len - 1] }) catch return;
        _ = area.printAt(.{ .row = 2, .column = column }, text, dash.fg(t.text));
        dash.status(area.row(0), column + 30);
    }

    /// Writes the theme and the state of the data at the right of a line.
    fn status(dash: *const Dashboard, line: Region, used: u16) void {
        const t = dash.theme();
        var buffer: [48]u8 = undefined;
        const state = if (dash.paused) "‖ paused" else "▶ live";
        const text = std.fmt.bufPrint(&buffer, "◐ {s}  {s} ", .{ t.name, state }) catch return;
        const width: u16 = @intCast(draw.textWidth(text));
        if (line.columns < used + width) return;
        _ = line.printAt(.{ .column = line.columns - width }, text, dash.fg(if (dash.paused) t.warn else t.muted));
    }

    fn footer(dash: *Dashboard, line: Region) void {
        const t = dash.theme();
        var band = dash.fg(t.muted);
        band.background = .{ .rgb = t.band };
        line.fill(" ", band);
        var chip = band;
        chip.foreground = .{ .rgb = t.back };
        chip.background = .{ .rgb = t.accent };
        chip.bold = true;
        var key = band;
        key.foreground = .{ .rgb = t.text };
        key.bold = true;
        var buffer: [24]u8 = undefined;
        const name = std.fmt.bufPrint(&buffer, " {s} ", .{dash.focused.title()}) catch return;
        var column = line.printAt(.{}, name, chip) + 1;
        if (dash.focused == .terminal) {
            column = line.printAt(.{ .column = column }, "ctrl-]", key) + 1;
            _ = line.printAt(.{ .column = column }, "leaves the terminal, each other key goes to the shell", band);
            return;
        }
        const hints = [_]Binding{ .{ .key = "?", .label = "help" }, .{ .key = "z", .label = if (dash.zoomed) "unzoom" else "zoom" }, .{ .key = "t", .label = "theme" }, .{ .key = "/", .label = "filter" }, .{ .key = "< > - +", .label = "resize" }, .{ .key = "x", .label = "hide" }, .{ .key = "0", .label = "reset" }, .{ .key = "space", .label = "pause" }, .{ .key = "q", .label = "quit" } };
        for (hints) |hint| {
            if (column + hint.key.len + hint.label.len + 3 > line.columns) break;
            column = line.printAt(.{ .column = column }, hint.key, key) + 1;
            column = line.printAt(.{ .column = column }, hint.label, band) + 2;
        }
    }

    /// Draws the frame of a panel with its number, and gives the space inside.
    fn border(dash: *Dashboard, panel_id: Panel, area: Region, summary: []const u8) Region {
        const t = dash.theme();
        const focused = dash.focused == panel_id;
        const line = dash.fg(if (focused) t.accent else t.line);
        draw.writeBox(area, &.{}, .{ .width = area.columns, .height = area.rows, .style = line, .title_style = line }) catch unreachable; // a region has no errors
        area.inset(1).fill(" ", dash.fg(t.text)); // the box leaves its inside without the background
        var number = dash.strong(if (focused) t.back else t.muted);
        number.background = .{ .rgb = if (focused) t.accent else t.band };
        var buffer: [16]u8 = undefined;
        const label = std.fmt.bufPrint(&buffer, " {d} ", .{@backingInt(panel_id) + 1}) catch return area.inset(1);
        const top = area.sub(.{}, .{ .rows = 1, .columns = area.columns -| 2 });
        var column = top.printAt(.{ .column = 2 }, label, number);
        column = top.printAt(.{ .column = column }, " ", line);
        column = top.printAt(.{ .column = column }, panel_id.title(), dash.strong(if (focused) t.text else t.muted));
        column = top.printAt(.{ .column = column }, " ", line);
        if (summary.len > 0 and column + draw.textWidth(summary) + 3 < area.columns) {
            column = top.printAt(.{ .column = column }, "· ", line);
            column = top.printAt(.{ .column = column }, summary, dash.fg(t.muted));
            _ = top.printAt(.{ .column = column }, " ", line);
        }
        dash.areas[@backingInt(panel_id)] = area;
        return area.sub(.{ .row = 1, .column = 2 }, .{ .rows = area.rows -| 2, .columns = area.columns -| 4 });
    }

    fn panel(dash: *Dashboard, panel_id: Panel, area: Region) void {
        switch (panel_id) {
            .system => dash.system(area),
            .traffic => dash.traffic(area),
            .services => dash.serviceTable(area),
            .memory => dash.memoryMap(area),
            .profile => dash.profileTable(area),
            .events => dash.drawEvents(area),
            .terminal => dash.drawTerminal(area),
        }
    }

    fn severity(dash: *const Dashboard, percent: f64) Rgb {
        const t = dash.theme();
        if (percent >= 85) return t.bad;
        return if (percent >= 65) t.warn else t.good;
    }

    fn meterStyle(dash: *const Dashboard) draw.MeterOptions {
        const t = dash.theme();
        return .{ .tone = .position, .warn = 0.65, .critical = 0.85, .style = dash.fg(t.good), .warn_style = dash.fg(t.warn), .critical_style = dash.fg(t.bad), .empty_style = dash.fg(t.line) };
    }

    fn system(dash: *Dashboard, area: Region) void {
        const t = dash.theme();
        var total: f64 = 0;
        for (dash.cores) |core| total += core;
        const load = total / cores_len;
        var buffer: [32]u8 = undefined;
        const summary = std.fmt.bufPrint(&buffer, "cpu {d:.0}%", .{load}) catch "";
        var inside = dash.border(.system, area, summary);
        if (inside.rows >= 14) {
            var big: [8]u8 = undefined;
            const text = std.fmt.bufPrint(&big, "{d:.0}%", .{load}) catch "";
            draw.writeBanner(inside, text, .{ .style = dash.fg(dash.severity(load)) });
            const after = draw.bannerWidth(text) + 2;
            _ = inside.printAt(.{ .row = 1, .column = after }, "load of", dash.fg(t.muted));
            _ = inside.printAt(.{ .row = 2, .column = after }, "8 cores", dash.fg(t.muted));
            inside = inside.sub(.{ .row = 4 }, .{ .rows = inside.rows - 4, .columns = inside.columns });
        }
        // The legend goes first when the panel is low.
        const foot: u16 = if (inside.rows >= cores_len + 3) 3 else 2;
        const body = inside.sub(.{}, .{ .rows = inside.rows -| foot, .columns = inside.columns });
        dash.coreMeters(body);
        // A tall panel has room for the history of the load.
        if (body.rows >= cores_len + 5) dash.loadHistory(body.sub(.{ .row = cores_len + 1 }, .{ .rows = body.rows - cores_len - 2, .columns = body.columns }));
        if (inside.rows >= foot) dash.memoryMeter(inside.sub(.{ .row = inside.rows - foot }, .{ .rows = foot, .columns = inside.columns }));
    }

    fn loadHistory(dash: *const Dashboard, area: Region) void {
        const t = dash.theme();
        const shown = @min(history_len, @as(usize, area.columns) * 2);
        draw.writeLineChart(area, &.{.{ .values = dash.load[history_len - shown ..], .style = dash.fg(t.series[2]) }}, .{ .min = 0, .max = 100, .unit = "%", .axis_style = dash.fg(t.line), .label_style = dash.fg(t.muted) });
    }

    fn coreMeters(dash: *const Dashboard, area: Region) void {
        const t = dash.theme();
        const two = area.rows < cores_len and area.columns >= 30;
        const width = if (two) (area.columns -| 2) / 2 else area.columns;
        const per_column: usize = if (two) cores_len / 2 else cores_len;
        for (dash.cores, 0..) |core, index| {
            if (index % per_column >= area.rows) continue;
            const column: u16 = @intCast(if (two) index / per_column * (width + 2) else 0);
            const line = area.sub(.{ .row = @intCast(index % per_column), .column = column }, .{ .rows = 1, .columns = width });
            var buffer: [8]u8 = undefined;
            const name = std.fmt.bufPrint(&buffer, "c{d}", .{index}) catch continue;
            line.print(name, dash.fg(t.muted));
            draw.writeMeter(line.sub(.{ .column = 3 }, .{ .rows = 1, .columns = width -| 8 }), core / 100, dash.meterStyle());
            const value = std.fmt.bufPrint(&buffer, "{d: >3.0}%", .{core}) catch continue;
            _ = line.printAt(.{ .column = width -| 4 }, value, dash.fg(dash.severity(core)));
        }
    }

    fn memoryMeter(dash: *const Dashboard, area: Region) void {
        const t = dash.theme();
        var used: f64 = 0;
        for (dash.services) |service| used += service.memory;
        var buffer: [48]u8 = undefined;
        const text = std.fmt.bufPrint(&buffer, "{d:.1}G of 32G", .{used / 1024}) catch return;
        var column = area.row(0).printAt(.{}, "memory ", dash.strong(t.text));
        _ = area.row(0).printAt(.{ .column = column }, text, dash.fg(t.muted));
        const app = used / 32768;
        draw.writeStackedMeter(area.row(1), &.{
            .{ .fraction = app, .style = dash.fg(t.series[0]) },
            .{ .fraction = 0.22, .style = dash.fg(t.series[1]) },
            .{ .fraction = 0.11, .style = dash.fg(t.series[2]) },
        }, .{ .empty_style = dash.fg(t.line) });
        column = 0;
        for ([_][]const u8{ "▪ app  ", "▪ cache  ", "▪ kernel" }, t.series[0..3]) |name, colour| {
            column = area.row(2).printAt(.{ .column = column }, name, dash.fg(colour));
        }
    }

    fn traffic(dash: *Dashboard, area: Region) void {
        const t = dash.theme();
        var buffer: [48]u8 = undefined;
        const summary = std.fmt.bufPrint(&buffer, "{d:.0}00 req/s", .{dash.requests[history_len - 1]}) catch "";
        const inside = dash.border(.traffic, area, summary);
        const shown = @min(history_len, @as(usize, inside.columns) * 2);
        draw.writeLineChart(inside, &.{
            .{ .name = "requests ×100", .values = dash.requests[history_len - shown ..], .style = dash.fg(t.series[0]) },
            .{ .name = "errors/min", .values = dash.errors[history_len - shown ..], .style = dash.fg(t.series[3]) },
        }, .{ .min = 0, .axis_style = dash.fg(t.line), .label_style = dash.fg(t.muted) });
    }

    fn cell(dash: *Dashboard, used: *usize, text: []const u8, style: ?Style, key: ?f64) void {
        dash.cell_store[used.*] = .{ .text = text, .style = style, .key = key };
        used.* += 1;
    }

    /// Makes the rows of both tables from the data, and orders them.
    fn buildRows(dash: *Dashboard) void {
        const t = dash.theme();
        dash.cells.used = 0;
        var used: usize = 0;
        for (dash.services, 0..) |service, index| {
            const first = used;
            const health = service.health();
            const colour, const mark = switch (health) {
                .up => .{ t.good, "● up" },
                .slow => .{ t.warn, "◐ slow" },
                .down => .{ t.bad, "○ down" },
            };
            dash.cell(&used, service.name, dash.strong(t.text), null);
            dash.cell(&used, mark, dash.fg(colour), @floatFromInt(@backingInt(health)));
            dash.cell(&used, service.group, dash.fg(t.muted), null);
            dash.cell(&used, dash.cells.print("{d:.0}%", .{service.cpu}), dash.fg(dash.severity(service.cpu)), service.cpu);
            dash.cell(&used, dash.cells.print("{d:.0}M", .{service.memory}), null, service.memory);
            dash.cell(&used, dash.cells.print("{d:.0}ms", .{service.latency}), dash.fg(if (service.latency > 180) t.warn else t.text), service.latency);
            dash.cell(&used, dash.trend(index), dash.fg(t.series[0]), service.latency);
            dash.rows[index] = .{ .cells = dash.cell_store[first..used], .id = index + 1 };
        }
        dash.buildFunctions(&used);
        dash.shown = dash.table.arrange(&dash.rows, dash.filter.text(), &dash.order).len;
        _ = dash.profile.arrange(&dash.function_rows, "", &dash.profile_order);
    }

    fn trend(dash: *Dashboard, index: usize) []const u8 {
        const levels = [_][]const u8{ "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" };
        const buffer = &dash.trend_text[index];
        for (dash.services[index].trend, 0..) |level, at| @memcpy(buffer[at * 3 ..][0..3], levels[level]);
        return buffer;
    }

    fn buildFunctions(dash: *Dashboard, used: *usize) void {
        const t = dash.theme();
        var most: f64 = 0;
        for (dash.functions) |function| most = @max(most, function.calls * function.p50);
        for (dash.functions, 0..) |function, index| {
            const first = used.*;
            const share = function.calls * function.p50 / most;
            const marks: usize = @intFromFloat(@round(share * 8));
            const buffer = &dash.share_text[index];
            for (0..marks) |at| @memcpy(buffer[at * 3 ..][0..3], "▪");
            dash.cell(used, function.name, dash.strong(t.text), null);
            dash.cell(used, dash.cells.print("{d:.1}k", .{function.calls / 1000}), dash.fg(t.muted), function.calls);
            dash.cell(used, dash.cells.print("{d:.1}", .{function.p50}), null, function.p50);
            dash.cell(used, dash.cells.print("{d:.1}", .{function.p99}), dash.fg(if (function.p99 > 30) t.warn else t.text), function.p99);
            dash.cell(used, buffer[0 .. marks * 3], dash.fg(if (share > 0.7) t.bad else t.series[2]), share);
            dash.function_rows[index] = .{ .cells = dash.cell_store[first..used.*], .id = index + 1 };
        }
    }

    fn tableStyle(dash: *const Dashboard, focused: bool) DataTable.DrawOptions {
        const t = dash.theme();
        var header = dash.strong(t.muted);
        header.background = .{ .rgb = t.band };
        var stripe = dash.fg(t.text);
        stripe.background = .{ .rgb = t.stripe };
        var chosen = dash.strong(t.text);
        chosen.background = .{ .rgb = if (focused) t.chosen else t.band };
        var chosen_sort = chosen;
        chosen_sort.background = .{ .rgb = Rgb.mix(if (focused) t.chosen else t.band, t.accent, 0.25) };
        return .{ .header_style = header, .style = dash.fg(t.text), .stripe_style = stripe, .selected_style = chosen, .selected_sort_style = chosen_sort, .line_style = dash.fg(t.line), .sort_style = dash.strong(t.accent), .focused = focused };
    }

    const service_columns = [_]DataTable.Column{
        .{ .title = "service", .width = .{ .min = 8 } },
        .{ .title = "state", .width = .{ .fixed = 7 } },
        .{ .title = "group", .width = .{ .fixed = 6 }, .hide_below = 78 },
        .{ .title = "cpu", .width = .{ .fixed = 5 }, .alignment = .right },
        .{ .title = "mem", .width = .{ .fixed = 6 }, .alignment = .right, .hide_below = 56 },
        .{ .title = "p99", .width = .{ .fixed = 6 }, .alignment = .right, .hide_below = 40 },
        .{ .title = "trend", .width = .{ .fixed = 12 }, .hide_below = 66 },
    };

    fn serviceTable(dash: *Dashboard, area: Region) void {
        const t = dash.theme();
        var buffer: [64]u8 = undefined;
        const query = dash.filter.text();
        const summary = std.fmt.bufPrint(&buffer, "{d} of {d}{s}{s}", .{ dash.shown, services_len, if (query.len > 0) " matching " else "", query }) catch "";
        var inside = dash.border(.services, area, if (dash.filtering) "" else summary);
        if (dash.filtering) {
            const line = inside.row(0);
            const column = line.printAt(.{}, "filter ❯ ", dash.strong(t.accent));
            dash.filter.draw(line.sub(.{ .column = column }, .{ .rows = 1, .columns = line.columns -| column }), .{ .style = dash.fg(t.text), .placeholder = "name, group or state" });
            inside = inside.sub(.{ .row = 1 }, .{ .rows = inside.rows -| 1, .columns = inside.columns });
        }
        dash.table.draw(inside, &service_columns, &dash.rows, dash.order[0..dash.shown], dash.tableStyle(dash.focused == .services));
    }

    const function_columns = [_]DataTable.Column{
        .{ .title = "function", .width = .{ .min = 11 } },
        .{ .title = "calls", .width = .{ .fixed = 6 }, .alignment = .right, .hide_below = 40 },
        .{ .title = "p50", .width = .{ .fixed = 5 }, .alignment = .right, .hide_below = 30 },
        .{ .title = "p99", .width = .{ .fixed = 6 }, .alignment = .right },
        .{ .title = "time", .width = .{ .fixed = 8 }, .hide_below = 52 },
    };

    fn profileTable(dash: *Dashboard, area: Region) void {
        const inside = dash.border(.profile, area, "milliseconds");
        dash.profile.draw(inside, &function_columns, &dash.function_rows, &dash.profile_order, dash.tableStyle(dash.focused == .profile));
    }

    /// Makes the tiles of the memory map: groups, and the services inside them.
    fn buildMap(dash: *Dashboard) void {
        const t = dash.theme();
        for (groups, 0..) |group, at| {
            var total: f64 = 0;
            var number: usize = 0;
            const base = Rgb.mix(t.series[at], t.back, 0.15);
            for (dash.services) |service| {
                if (!std.mem.eql(u8, service.group, group)) continue;
                const shade = Rgb.mix(base, t.back, ([_]f32{ 0.18, 0.32, 0.46 })[number % 3]);
                const size = std.fmt.bufPrint(&dash.child_detail[at][number], "{d:.0}M", .{service.memory}) catch "";
                dash.map_children[at][number] = .{ .label = service.name, .value = service.memory, .colour = shade, .detail = size };
                total += service.memory;
                number += 1;
            }
            const detail = std.fmt.bufPrint(&dash.map_detail[at], "{d:.1}G", .{total / 1024}) catch "";
            dash.map_items[at] = .{ .label = group, .value = total, .colour = base, .detail = detail, .children = dash.map_children[at][0..number] };
        }
    }

    fn memoryMap(dash: *Dashboard, area: Region) void {
        const inside = dash.border(.memory, area, "click a group");
        dash.buildMap();
        dash.map_area = inside;
        var selected: ?usize = null;
        for (groups, 0..) |group, at| {
            if (std.mem.eql(u8, group, dash.filter.text())) selected = at;
        }
        draw.writeTreemap(inside, &dash.map_items, .{ .selected = selected });
    }

    /// A live shell.
    fn drawTerminal(dash: *Dashboard, area: Region) void {
        const focused = dash.focused == .terminal;
        const pane = dash.pane orelse {
            const inside = dash.border(.terminal, area, "not running");
            _ = inside.printAt(.{}, "a shell runs here in a real terminal", dash.fg(dash.theme().muted));
            return;
        };
        const ended = pane.status() != null;
        const summary = if (ended) "Enter restarts" else if (focused) "ctrl-] leaves" else pane.title();
        const inside = dash.border(.terminal, area, summary);
        pane.draw(inside, .{ .focused = focused });
    }

    /// The event log.
    fn drawEvents(dash: *Dashboard, area: Region) void {
        const t = dash.theme();
        const inside = dash.border(.events, area, if (dash.log.follow) "following" else "scrolled");
        dash.log.draw(inside, .{ .status = false, .times = inside.columns >= 36, .text_style = dash.fg(t.text), .time_style = dash.fg(t.muted), .debug_style = dash.fg(t.muted), .info_style = dash.fg(t.accent), .warn_style = dash.strong(t.warn), .err_style = dash.strong(t.bad), .match_style = dash.strong(t.accent), .status_style = dash.fg(t.muted) });
    }

    fn popup(dash: *Dashboard, area: Region) void {
        const t = dash.theme();
        const box = area.centred(.{ .rows = bindings.len + 4, .columns = 46 });
        var back = dash.fg(t.text);
        back.background = .{ .rgb = t.band };
        box.fill(" ", back);
        var line = back;
        line.foreground = .{ .rgb = t.accent };
        var title = line;
        title.bold = true;
        draw.writeBox(box, &.{}, .{ .width = box.columns, .height = box.rows, .style = line, .title_style = title }) catch unreachable; // a region has no errors
        box.inset(1).fill(" ", back);
        _ = box.printAt(.{ .column = 2 }, " Keys ", title);
        for (bindings, 0..) |binding, at| {
            const row = box.row(@intCast(at + 2));
            _ = row.printAt(.{ .column = 3 }, binding.key, title);
            _ = row.printAt(.{ .column = 15 }, binding.label, back);
        }
    }

    /// Gives an event of the keyboard to the shell. Returns `true` if it took it.
    fn typed(dash: *Dashboard, event: Terminal.Event) bool {
        if (dash.focused != .terminal or dash.help) return false;
        switch (event) {
            .key => |key| if (key.is(leave)) {
                dash.cycle(false);
                return true;
            },
            .text => {},
            .mouse, .resize, .focus, .colour_scheme, .unknown, .wake => return false,
        }
        dash.toPane(event);
        return true;
    }

    /// Tells if the user asks for a new shell after the old one ended.
    fn wantsShell(dash: *const Dashboard, event: Terminal.Event) bool {
        const pane = dash.pane orelse return false;
        if (dash.focused != .terminal or event != .key) return false;
        return event.key.code == .enter and pane.status() != null;
    }

    fn toPane(dash: *Dashboard, event: Terminal.Event) void {
        const pane = dash.pane orelse return;
        const area = dash.areas[@backingInt(Panel.terminal)] orelse return;
        _ = pane.handle(area.inset(1), event) catch return; // the shell ended
    }

    /// Returns `false` to quit.
    fn handle(dash: *Dashboard, event: Terminal.Event) bool {
        if (dash.typed(event)) return true;
        switch (event) {
            .key => |key| return dash.keyPress(key),
            .mouse => |mouse| dash.mouseEvent(mouse),
            .resize, .focus, .colour_scheme, .text, .unknown, .wake => {},
        }
        return true;
    }

    fn keyPress(dash: *Dashboard, key: Key) bool {
        if (key.is(.ctrl('c'))) return false;
        if (dash.filtering) {
            if (key.code == .enter) dash.filtering = false;
            if (key.code == .escape) {
                dash.filtering = false;
                dash.filter.clear();
            }
            _ = dash.filter.handle(key);
            return true;
        }
        if (dash.help) {
            dash.help = false;
            return true;
        }
        if (dash.panelKey(key)) return true;
        switch (key.code) {
            .char => |char| return dash.command(char),
            .tab => dash.cycle(key.mods.shift),
            .enter => dash.zoomed = !dash.zoomed,
            .escape => {
                if (!dash.zoomed) dash.filter.clear();
                dash.zoomed = false;
            },
            .function, .backspace, .insert, .delete, .up, .down, .left, .right, .home, .end, .page_up, .page_down => {},
        }
        return true;
    }

    /// Gives the key to the panel that has the focus.
    fn panelKey(dash: *Dashboard, key: Key) bool {
        return switch (dash.focused) {
            .services => dash.table.handle(key, service_columns.len, &dash.rows, dash.order[0..dash.shown]),
            .profile => dash.profile.handle(key, function_columns.len, &dash.function_rows, &dash.profile_order),
            .events => dash.log.handle(.{ .key = key }),
            // `typed` has the keys of the terminal before each other handler.
            .terminal => false,
            .system, .traffic, .memory => false,
        };
    }

    fn command(dash: *Dashboard, char: u21) bool {
        switch (char) {
            'q' => return false,
            '1'...'7' => dash.focus(panels[char - '1']),
            't' => dash.theme_index = (dash.theme_index + 1) % themes.len,
            '?' => dash.help = true,
            ' ' => dash.paused = !dash.paused,
            'z' => dash.zoomed = !dash.zoomed,
            'x' => dash.hide(),
            '0' => {
                dash.hidden = .empty;
                dash.nodes = layout_default;
                dash.zoomed = false;
            },
            '/' => {
                dash.focus(.services);
                dash.filtering = true;
            },
            '<' => dash.resize(.columns, -3),
            '>' => dash.resize(.columns, 3),
            '-' => dash.resize(.rows, -1),
            '+', '=' => dash.resize(.rows, 1),
            else => {},
        }
        return true;
    }

    fn focus(dash: *Dashboard, panel_id: Panel) void {
        dash.hidden.remove(panel_id);
        dash.focused = panel_id;
    }

    fn cycle(dash: *Dashboard, back: bool) void {
        var index: usize = @backingInt(dash.focused);
        for (0..panels.len) |_| {
            index = (index + if (back) panels.len - 1 else 1) % panels.len;
            if (!dash.hidden.contains(panels[index])) break;
        }
        dash.focused = panels[index];
    }

    fn hide(dash: *Dashboard) void {
        if (dash.hidden.count() + 1 >= panels.len) return;
        dash.hidden.insert(dash.focused);
        dash.zoomed = false;
        dash.cycle(false);
    }

    /// Tells if a node holds the panel.
    fn holds(dash: *const Dashboard, index: u8, panel_id: Panel) bool {
        const node = dash.nodes[index];
        if (node.split == null) return node.panel == panel_id;
        return dash.holds(node.first, panel_id) or dash.holds(node.second, panel_id);
    }

    /// Makes the focused panel larger or smaller at its nearest border of one
    /// direction.
    fn resize(dash: *Dashboard, direction: Splitter.Direction, cells: i32) void {
        var found: ?u8 = null;
        var index: u8 = 0;
        for (0..dash.nodes.len) |_| {
            const node = dash.nodes[index];
            const split = node.split orelse break;
            const in_first = dash.holds(node.first, dash.focused);
            if (split.direction == direction and split.bounds != null) found = index;
            index = if (in_first) node.first else node.second;
        }
        const at = found orelse return;
        const node = &dash.nodes[at];
        const split = &node.split.?;
        const change = if (dash.holds(node.first, dash.focused)) cells else -cells;
        split.size = @intCast(std.math.clamp(@as(i32, split.first) + change, split.min, std.math.maxInt(u16)));
    }

    fn mouseEvent(dash: *Dashboard, mouse: Terminal.Mouse) void {
        if (dash.help) {
            if (mouse.action == .press) dash.help = false;
            return;
        }
        for (&dash.nodes) |*node| {
            if (node.split) |*split| {
                if (split.handle(mouse)) return;
            }
        }
        const panel_id = for (dash.areas, 0..) |area, at| {
            if (area != null and area.?.locate(mouse.position) != null) break panels[at];
        } else return;
        if (mouse.action == .press) dash.focused = panel_id;
        switch (panel_id) {
            .services => _ = dash.table.click(mouse, service_columns.len, &dash.rows, dash.order[0..dash.shown]),
            .profile => _ = dash.profile.click(mouse, function_columns.len, &dash.function_rows, &dash.profile_order),
            .events => _ = dash.log.handle(.{ .mouse = mouse }),
            .terminal => dash.toPane(.{ .mouse = mouse }),
            .memory => if (mouse.action == .press) dash.mapClick(mouse.position),
            .system, .traffic => {},
        }
    }

    /// Filters the services by the group of a clicked tile, or shows all again.
    fn mapClick(dash: *Dashboard, position: Terminal.Position) void {
        const area = dash.map_area orelse return;
        const inside = area.locate(position) orelse return;
        const at = draw.treemapAt(&dash.map_items, .{ .rows = area.rows, .columns = area.columns }, inside) orelse return;
        const same = std.mem.eql(u8, dash.filter.text(), groups[at]);
        dash.filter.clear();
        if (!same) dash.filter.insert(groups[at]);
    }

    /// Shows the border that the pointer can drag.
    fn highlight(dash: *Dashboard, area: Region, position: Terminal.Position) void {
        for (dash.nodes) |node| {
            const split = node.split orelse continue;
            if (split.pointer(position)) |shape| {
                area.screen.pointer = shape;
                return split.highlight(area, dash.strong(dash.theme().accent));
            }
        }
        area.screen.pointer = .default;
    }
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const dash = try arena.create(Dashboard);
    dash.* = .{};
    dash.setUp();
    if (args.len > 3 and std.mem.eql(u8, args[1], "--snapshot")) {
        const size: Terminal.Size = .{ .columns = try std.fmt.parseInt(u16, args[2], 10), .rows = try std.fmt.parseInt(u16, args[3], 10) };
        return snapshot(init, dash, size, if (args.len > 4) args[4] else "");
    }
    const session = Terminal.Session.start(init.io, init.gpa, .{
        .mouse = true,
        .hover = true,
        .wake = true,
        .extended_keys = false,
        .environ = init.environ_map,
    }) catch |err| switch (err) {
        error.NotATerminal => return std.log.err("the dashboard needs a terminal", .{}),
        else => |other| return other,
    };
    defer session.stop();
    defer if (dash.pane) |pane| pane.stop();
    try run(init, session, dash);
}

/// Starts a shell in the terminal panel. Without one, the panel says so.
fn startShell(init: std.process.Init, session: *Terminal.Session, dash: *Dashboard) void {
    const shell = init.environ_map.get("SHELL") orelse "/bin/sh";
    if (dash.pane) |old| old.stop();
    dash.pane = TerminalPane.start(init.io, init.gpa, .{ .argv = &.{shell}, .environ = init.environ_map, .session = session }) catch null;
}

fn run(init: std.process.Init, session: *Terminal.Session, dash: *Dashboard) !void {
    const io = init.io;
    startShell(init, session, dash);
    const step: Io.Duration = .fromMilliseconds(step_ms);
    var next_step = Io.Timestamp.now(io, .awake).addDuration(step);
    var pointer: Terminal.Position = .{};
    var is_open = true;
    while (is_open) {
        if (dash.pane) |pane| try pane.update();
        const area = try session.frame();
        dash.frame(area);
        if (!dash.help) dash.highlight(area, pointer);
        try session.render();

        const now = Io.Timestamp.now(io, .awake);
        const left = now.durationTo(next_step);
        if (left.nanoseconds <= 0) {
            if (!dash.paused) dash.advance();
            next_step = now.addDuration(step);
            continue;
        }
        var event = try session.next(left);
        for (0..events_max) |_| {
            const found = event orelse break;
            if (found == .mouse) pointer = found.mouse.position;
            if (dash.wantsShell(found)) startShell(init, session, dash);
            is_open = dash.handle(found);
            if (!is_open) break;
            event = try session.next(.fromNanoseconds(0));
        }
    }
}

/// Writes one frame with colours, after the keys of `keys`.
fn snapshot(init: std.process.Init, dash: *Dashboard, size: Terminal.Size, keys: []const u8) !void {
    var screen: Terminal.Screen = try .init(init.gpa, size);
    defer screen.deinit(init.gpa);
    dash.frame(screen.area());
    for (keys) |key| {
        _ = dash.handle(.{ .key = if (key == '\n') .{ .code = .enter } else .char(key) });
        dash.frame(screen.area());
    }
    var buffer: [4096]u8 = undefined;
    var file = Io.File.stdout().writerStreaming(init.io, &buffer);
    try screen.writeLines(.{ .writer = &file.interface, .mode = .escape_codes });
    try file.interface.flush();
}
