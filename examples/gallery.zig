//! Shows each terminal widget. Run it with `zig build gallery`.
//!
//! Click a tab, press PageUp or PageDown, or press the number of a page.
//! `zig build gallery -- --snapshot 1` writes one frame of a page and ends.

const std = @import("std");
const Io = std.Io;
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;
const draw = Terminal.draw;
const graph = Terminal.graph;
const Region = Terminal.Region;
const Style = Terminal.Style;
const Colour = Terminal.Colour;

/// A panic puts the terminal back first.
pub const panic = Terminal.panic;

const pages = [_][]const u8{ "1 Flowchart", "2 Spinners", "3 Charts", "4 Code", "5 Forms", "6 Live", "7 Basics", "8 Reports", "9 Text" };
const Page = enum { flow, spinners, charts, code, forms, live, basics, reports, text };

const step_ms = 80;
const events_max = 64;

fn rgb(r: u8, g: u8, b: u8) Colour {
    return .{ .rgb = .{ .r = r, .g = g, .b = b } };
}

fn fg(colour: Colour) Style {
    return .{ .foreground = colour };
}

const blue = rgb(95, 175, 255);
const green = rgb(135, 215, 135);
const pink = rgb(240, 150, 190);
const yellow = rgb(240, 200, 110);
const teal = rgb(110, 220, 210);
const violet = rgb(190, 150, 250);
const grey = rgb(110, 110, 125);

const muted = fg(grey);

// The flowchart page.

const calls_nodes = [_]graph.Node{
    .{ .label = "ratatui?\nno, stdx", .title = "source", .style = fg(blue) },
    .{ .label = "", .title = "requests/s", .style = fg(green), .width_min = 22, .height_min = 3 },
    .{ .label = "tokenise\nparse", .title = "parser", .style = fg(violet) },
    .{ .label = "valid?", .shape = .diamond, .style = fg(yellow) },
    .{ .label = "emit code", .title = "backend", .style = fg(teal) },
    .{ .label = "report\nthe error", .style = fg(pink) },
    .{ .label = "binary", .shape = .double, .style = fg(blue) },
};

const edges_max = 16;

const first_edges = [_]graph.Edge{
    .{ .from = 0, .to = 1, .style = muted },
    .{ .from = 0, .to = 2, .style = fg(blue), .animated = true },
    .{ .from = 2, .to = 3, .style = fg(violet), .animated = true },
    .{ .from = 3, .to = 4, .label = "yes", .style = fg(green) },
    .{ .from = 3, .to = 5, .label = "no", .style = fg(pink), .line = .dashed },
    .{ .from = 4, .to = 6, .style = fg(teal) },
    .{ .from = 5, .to = 2, .label = "retry", .style = muted, .line = .dotted },
};

const groups = [_]graph.Group{.{ .title = "compiler", .members = &.{ 2, 3 }, .style = fg(grey) }};

// The forms page.

const tree_nodes = [_]Terminal.TreeView.Node{
    .{ .name = "src", .depth = 0, .is_branch = true },
    .{ .name = "Io", .depth = 1, .is_branch = true },
    .{ .name = "reader.zig", .depth = 2, .detail = "3 kB", .mark = "M " },
    .{ .name = "Terminal", .depth = 2, .is_branch = true },
    .{ .name = "Screen.zig", .depth = 3, .detail = "12 kB" },
    .{ .name = "math", .depth = 1, .is_branch = true },
    .{ .name = "big.zig", .depth = 2, .detail = "8 kB" },
    .{ .name = "stdx.zig", .depth = 1, .detail = "2 kB" },
    .{ .name = "build.zig", .depth = 0, .detail = "4 kB" },
};

const old_code =
    \\const std = @import("std");
    \\
    \\/// Tells if a value is small.
    \\fn isSmall(value: u32) bool {
    \\    if (value < 10) {
    \\        return true;
    \\    }
    \\    return false;
    \\}
    \\
;

const new_code =
    \\const std = @import("std");
    \\
    \\/// Tells if a value is small.
    \\fn isSmall(value: u32) bool {
    \\    if (value <= 10) {
    \\        return true;
    \\    }
    \\    return false;
    \\}
    \\
;

const sample_json =
    \\{
    \\  "name": "stdx",
    \\  "version": "0.1.0",
    \\  "tui": true,
    \\  "only_std": true,
    \\  "paths": ["src", "examples"]
    \\}
;

const fruit = [_][]const u8{ "apple", "apricot", "banana", "cherry", "guava", "mango", "pear", "quince" };

const prose =
    \\A TextView wraps long text at words and scrolls it. It has a scrollbar, line numbers and a mark on one line.
    \\
    \\The arrows, the wheel and a drag of the scrollbar move it.
    \\Each widget draws into a region, so it can go in any panel.
    \\No widget here depends on more than the standard library.
    \\
;

const Gallery = struct {
    page: Page = .flow,
    tick: u64 = 0,
    tabs: Terminal.Tabs = .{},

    edges: [edges_max]graph.Edge = undefined,
    edge_count: usize = 0,
    places: [calls_nodes.len]graph.Place = undefined,
    view: graph.View = .{},

    code: Terminal.CodeBlock = .{},
    json: Terminal.CodeBlock = .{},
    matches: [16]u32 = undefined,
    filter: Terminal.Filter = undefined,
    query: Terminal.TextField = undefined,
    query_buffer: [32]u8 = undefined,
    pin: Terminal.CodeField = undefined,
    pin_digits: [6]u8 = undefined,
    text_view: Terminal.TextView = .{},
    table: Terminal.ListState = .{},
    dialog: ?Terminal.Dialog = null,
    menu: ?Terminal.Menu = null,
    diff_view: Terminal.DiffView = .{},
    lines: []Terminal.diff.Line = &.{},

    name: Terminal.TextField = undefined,
    wrap_lines: Terminal.Toggle = .{ .is_on = true },
    volume: Terminal.Slider = .{ .value = 40 },
    retries: Terminal.NumberStepper = .{ .value = 3, .min = 0, .max = 10 },
    mode: Terminal.Select = .{ .items = &.{ "Debug", "ReleaseSafe", "ReleaseFast" }, .selected = 0 },
    fields: [5]Terminal.Form.Field = undefined,
    form: Terminal.Form = undefined,
    tree: Terminal.TreeView = undefined,
    open: [tree_nodes.len]bool = @splat(true),
    tree_focused: bool = false,

    toasts: Terminal.Toasts = undefined,
    toast_slots: [4]Terminal.Toasts.Slot = undefined,
    log: Terminal.LogView = undefined,
    log_lines: [200]Terminal.LogView.Line = undefined,
    progress: Terminal.Progress = undefined,
    jobs: [16]Terminal.Progress.Node = undefined,
    compile: Terminal.Progress.Task = undefined,
    link: Terminal.Progress.Task = undefined,
    rates: [60]u64 = @splat(0),

    selection: Terminal.Selection = .{},
    /// `true` when the next frame reads the selected text.
    is_copying: bool = false,
    copied: [16 * 1024]u8 = undefined,
    copied_len: usize = 0,

    list: Terminal.ListState = .{},
    choices: Terminal.Choices = .{ .kind = .many, .chosen = &.{} },
    checked: [3]bool = .{ true, false, false },
    name_buffer: [64]u8 = undefined,

    /// Sets the parts that point into the gallery itself.
    fn setUp(gallery: *Gallery, gpa: std.mem.Allocator) !void {
        @memcpy(gallery.edges[0..first_edges.len], &first_edges);
        gallery.edge_count = first_edges.len;
        try graph.layout(gallery.calls(), &gallery.places, .{ .rank_gap = 4, .node_gap = 11 });
        gallery.lines = try Terminal.diff.compute(gpa, old_code, new_code);

        gallery.filter = .{ .matches = &gallery.matches };
        gallery.query = .init(&gallery.query_buffer);
        gallery.query.insert("ar");
        gallery.filter.update(&fruit, gallery.query.text());
        gallery.pin = .{ .buffer = &gallery.pin_digits };
        gallery.pin.insert("4271");
        gallery.name = .init(&gallery.name_buffer);
        gallery.fields = .{
            .{ .label = "Name", .control = .{ .text = .{ .field = &gallery.name, .placeholder = "your name" } }, .check = .required },
            .{ .label = "Wrap lines", .control = .{ .toggle = &gallery.wrap_lines } },
            .{ .label = "Volume", .control = .{ .slider = &gallery.volume } },
            .{ .label = "Retries", .control = .{ .number = &gallery.retries } },
            .{ .label = "Mode", .control = .{ .select = &gallery.mode } },
        };
        gallery.form = .{ .fields = &gallery.fields };
        gallery.tree = .{ .expanded = &gallery.open };
        gallery.choices = .{ .kind = .many, .chosen = &gallery.checked };

        gallery.toasts = .{ .slots = &gallery.toast_slots };
        gallery.log = .{ .lines = &gallery.log_lines };
        gallery.progress = .{ .nodes = &gallery.jobs };
        const build = gallery.progress.add("build", .{ .total = 3 });
        gallery.compile = build.add("compile", .{ .total = 240, .unit = "files" });
        const docs = build.add("docs", .{ .total = 10, .state = .done });
        docs.set(10);
        gallery.link = build.add("link", .{ .total = 100, .state = .waiting });
        gallery.log.push(.info, "12:04:31", "server started on port 8080");
        gallery.log.push(.debug, "12:04:32", "cache warmed, 1204 entries");
        gallery.log.push(.warn, "12:04:40", "a request took 812 ms");
        gallery.log.push(.err, "12:04:41", "connection refused\n  at db.zig:42");
        for (0..gallery.rates.len) |_| gallery.advance(0);
    }

    /// Shows the first toasts again, because a toast ends after some seconds.
    fn welcome(gallery: *Gallery) void {
        gallery.toasts.clear();
        _ = gallery.toasts.push(gallery.tick * step_ms, .success, "214 tests passed", .{ .title = "Build", .duration_ms = 6000 });
        _ = gallery.toasts.push(gallery.tick * step_ms, .warn, "disk is 91% full", .{ .duration_ms = 8000 });
    }

    fn calls(gallery: *const Gallery) graph.Graph {
        return .{ .nodes = &calls_nodes, .edges = gallery.edges[0..gallery.edge_count], .groups = &groups };
    }

    /// Moves each animation by one step.
    fn advance(gallery: *Gallery, now_ms: u64) void {
        gallery.tick += 1;
        const time: f64 = @floatFromInt(gallery.tick % 10_000);
        const wave: u64 = @intFromFloat(22 + 14 * @sin(time / 6) + 6 * @sin(time / 2.3));
        std.mem.copyForwards(u64, gallery.rates[0 .. gallery.rates.len - 1], gallery.rates[1..]);
        gallery.rates[gallery.rates.len - 1] = 16 + wave;
        const done = gallery.tick % 300;
        gallery.compile.set(@min(done, 240));
        gallery.compile.setState(if (done >= 240) .done else .running);
        gallery.link.set(done -| 240);
        gallery.link.setState(if (done >= 240) .running else .waiting);
        gallery.toasts.update(now_ms);
    }

    /// Puts the text that the last frame read on the clipboard.
    fn copy(gallery: *Gallery, session: *Terminal.Session) !void {
        if (gallery.copied_len == 0) return;
        try session.copyToClipboard(gallery.copied[0..gallery.copied_len]);
        gallery.copied_len = 0;
        _ = gallery.toasts.push(gallery.tick * step_ms, .success, "sent to the clipboard", .{ .title = "Copied", .duration_ms = 2000 });
    }

    // Drawing.

    fn frame(gallery: *Gallery, area: Region) !void {
        area.clear();
        gallery.selection.reset();
        gallery.tabs.draw(area.row(0), &pages, .{ .gap = 3, .selected_style = .{ .bold = true, .foreground = blue, .underline = true }, .style = muted });
        const body = area.sub(.{ .row = 2 }, .{ .rows = area.rows -| 3, .columns = area.columns });
        const foot = area.row(area.rows -| 1);
        switch (gallery.page) {
            .flow => gallery.flowPage(body),
            .spinners => gallery.spinnerPage(body),
            .charts => gallery.chartPage(body),
            .code => gallery.codePage(body),
            .forms => gallery.formPage(body),
            .live => try gallery.livePage(body),
            .basics => try gallery.basicsPage(body),
            .reports => try gallery.reportPage(body),
            .text => try gallery.textPage(body),
        }
        gallery.selection.draw(area.screen);
        if (gallery.is_copying) {
            gallery.is_copying = false;
            gallery.copied_len = gallery.selection.read(area.screen, &gallery.copied).len;
        }
        gallery.toasts.draw(body, gallery.tick * step_ms, .{ .corner = .bottom_right });
        foot.print(switch (gallery.page) {
            .flow => "arrows/Tab select · Esc or a click on the background deselects · drag to move or pan · drag a lower ● to connect · q quit",
            .spinners, .charts => "PageUp/PageDown or 1-9 change the page · q quit",
            .code => "drag over text to copy it · arrows/wheel scroll · n/p next change · f fold · q quit",
            .forms => "Tab move · Space/arrows change · F2 moves to the tree · PageUp/PageDown page · Ctrl-C quit",
            .live => "drag over the log to copy it · t toast · e error line · arrows scroll · q quit",
            .basics => "arrows select · Space toggles · q quit",
            .reports => "drag over the numbers to copy them · arrows select a row · q quit",
            .text => "drag over text to copy · type to filter · F3 dialog · F4 menu · PageUp/PageDown page · Ctrl-C quit",
        }, muted);
    }

    fn flowPage(gallery: *Gallery, body: Region) void {
        const parts = body.splitColumns([_]Terminal.Length{ .fill, .{ .fixed = 28 } });
        const canvas = parts[0];
        gallery.view.draw(canvas, gallery.calls(), &gallery.places, .{ .grid = true, .tick = gallery.tick });
        if (graph.inner(canvas, gallery.places[1], gallery.view.offset)) |inside| {
            const chart = inside.sub(.{ .column = 1 }, .{ .rows = inside.rows, .columns = inside.columns -| 2 });
            draw.writeLineChart(chart, &.{.{ .values = &ratesAsFloats(gallery.rates), .style = fg(green) }}, .{ .axes = false });
        }
        const side = draw.panel(parts[1], .{ .title = "Call graph" });
        const help = [_][]const u8{ "Titles, groups, widgets", "and animated edges.", "", "Map:" };
        for (help, 0..) |line, at| side.row(@intCast(at)).print(line, muted);
        gallery.view.drawMap(side.sub(.{ .row = 5 }, .{ .rows = 10, .columns = side.columns }), &gallery.places);
        if (gallery.view.selected) |index| {
            side.row(17).print("Selected:", muted);
            const node = calls_nodes[index];
            side.row(18).print(if (node.title.len > 0) node.title else node.label, .{ .bold = true, .foreground = blue });
        }
    }

    fn spinnerPage(gallery: *Gallery, body: Region) void {
        const rows = body.splitRows([_]Terminal.Length{ .{ .fixed = 12 }, .{ .fixed = 9 }, .fill });
        const top = rows[0].splitColumns([_]Terminal.Length{ .fill, .fill, .fill });
        gallery.squares(draw.panel(top[0], .{ .title = "Square" }));
        gallery.circles(draw.panel(top[1], .{ .title = "Circle" }));
        gallery.linear(draw.panel(top[2], .{ .title = "Linear" }));
        gallery.bars(draw.panel(rows[1], .{ .title = "Bar: bounce, loop, squeeze, radiate" }));
        gallery.flux(draw.panel(rows[2], .{ .title = "Flux: one cell frames, and waves" }));
    }

    fn squares(gallery: *Gallery, area: Region) void {
        const colours = [_]Colour{ teal, green, pink };
        var column: u16 = 1;
        for ([_]u16{ 2, 3, 4 }, colours) |size, colour| {
            const ring: draw.Ring = .{ .style = fg(colour), .arc_percent = 55, .centre = size > 2, .track_style = muted };
            ring.draw(area.sub(.{ .row = 1, .column = column }, draw.Ring.squareSize(size)), gallery.tick);
            var other = ring;
            other.direction = .anticlockwise;
            other.centre = false;
            other.track = true;
            other.thickness = 1;
            other.track_style = fg(rgb(60, 60, 75));
            other.draw(area.sub(.{ .row = 6, .column = column }, draw.Ring.squareSize(size)), gallery.tick);
            column += size * 2 + 3;
        }
    }

    fn circles(gallery: *Gallery, area: Region) void {
        const colours = [_]Colour{ blue, violet, yellow };
        var column: u16 = 0;
        for ([_]u16{ 3, 5, 8 }, colours, 0..) |size, colour, at| {
            const ring: draw.Ring = .{ .shape = .circle, .style = fg(colour), .thickness = 1, .track = true, .track_style = fg(rgb(60, 60, 75)), .direction = if (at == 1) .anticlockwise else .clockwise };
            ring.draw(area.sub(.{ .row = 1, .column = column }, draw.Ring.squareSize(size)), gallery.tick);
            column += size * 2 + 2;
        }
    }

    fn linear(gallery: *Gallery, area: Region) void {
        const Glyphs = draw.LinearSpinner.Glyphs;
        const sets = [_]struct { []const u8, Glyphs, Colour }{
            .{ "dots", .dots, blue },      .{ "squares", .squares, teal },   .{ "diamonds", .diamonds, pink },
            .{ "slants", .blocks, green }, .{ "braille", .braille, yellow }, .{ "arrows", .arrows, violet },
        };
        for (sets, 0..) |set, at| {
            const row: u16 = @intCast(at);
            const spinner: draw.LinearSpinner = .{ .glyphs = set[1], .style = fg(set[2]), .window = 2, .track_style = muted };
            spinner.draw(area.sub(.{ .row = row }, .{ .rows = 1, .columns = 7 }), gallery.tick / 2);
            var back = spinner;
            back.motion = .bounce;
            back.window = 1;
            back.draw(area.sub(.{ .row = row, .column = 10 }, .{ .rows = 1, .columns = 7 }), gallery.tick / 2);
            area.sub(.{ .row = row, .column = 20 }, .{ .rows = 1, .columns = 10 }).print(set[0], fg(set[2]));
        }
    }

    fn bars(gallery: *Gallery, area: Region) void {
        const Glyphs = draw.BarSpinner.Glyphs;
        const sets = [_]Glyphs{ .block, .shade, .braille, .dots, .diamonds, .squares, .stars, .hearts, .arrows, .circles, .sparks, .crosses, .slants, .thick };
        const colours = [_]Colour{ green, teal, blue, yellow, pink, violet };
        const tiles = draw.grid(7, 2, area);
        for (sets, 0..) |glyphs, at| {
            const line = tiles[at / 2][at % 2];
            const motion: draw.BarSpinner.Motion = @fromBackingInt(@intCast(at % 4));
            const bar: draw.BarSpinner = .{ .glyphs = glyphs, .motion = motion, .style = fg(colours[at % colours.len]), .track_style = fg(rgb(70, 70, 88)) };
            bar.draw(line.sub(.{}, .{ .rows = 1, .columns = line.columns -| 10 }), gallery.tick / 2);
            line.sub(.{ .column = line.columns -| 9 }, .{ .rows = 1, .columns = 9 }).print(@tagName(motion), muted);
        }
    }

    fn flux(gallery: *Gallery, area: Region) void {
        const S = draw.spinners;
        const sets = [_]struct { []const u8, draw.Spinner }{
            .{ "braille", S.braille }, .{ "dots", S.dots },         .{ "orbit", S.orbit },         .{ "snake", S.snake },
            .{ "line", S.line },       .{ "blocks", S.blocks },     .{ "arcs", S.arcs },           .{ "corners", S.corners },
            .{ "clock", S.clock },     .{ "moon", S.moon },         .{ "triangles", S.triangles }, .{ "pulse", S.pulse },
            .{ "bounce", S.bounce },   .{ "halves", S.halves },     .{ "squares", S.squares },     .{ "dice", S.dice },
            .{ "bar", S.bar },         .{ "fill", S.circle_fill },  .{ "piston", S.piston },       .{ "star", S.star },
            .{ "pair", S.pair },       .{ "diamonds", S.diamonds }, .{ "arrows", S.arrows },       .{ "grow", S.grow },
        };
        const colours = [_]Colour{ green, teal, blue, yellow, pink, violet };
        const tiles = draw.grid(4, 6, area);
        for (sets, 0..) |set, at| {
            const cell = tiles[at / 6][at % 6];
            const colour = fg(colours[at % colours.len]);
            cell.print(set[1].frame(gallery.tick), colour);
            const rest = cell.sub(.{ .column = 2 }, .{ .rows = cell.rows, .columns = cell.columns -| 2 });
            rest.print(set[0], muted);
            if (rest.rows > 1) draw.writeWave(rest.row(1), set[1], gallery.tick, 8, colour) catch unreachable;
        }
    }

    fn chartPage(gallery: *Gallery, body: Region) void {
        const tiles = draw.grid(2, 2, body);
        const rates = ratesAsFloats(gallery.rates);
        var slow: [rates.len]f64 = undefined;
        for (&slow, rates, 0..) |*value, rate, at| value.* = rate / 2 + @as(f64, @floatFromInt(at % 3));
        draw.writeLineChart(draw.panel(tiles[0][0], .{ .title = "Line" }), &.{
            .{ .name = "build", .values = &rates, .style = fg(teal) },
            .{ .name = "test", .values = &slow, .style = fg(pink) },
        }, .{ .unit = " ms", .x_labels = &.{ "then", "now" } });
        draw.writeLineChart(draw.panel(tiles[0][1], .{ .title = "Scatter" }), &.{.{ .values = &slow, .style = fg(yellow) }}, .{ .kind = .scatter });
        draw.writeColumnChart(draw.panel(tiles[1][0], .{ .title = "Columns" }), &.{.{ .values = &.{ 12, 30, 22, 41, 9, 27 }, .style = fg(blue) }}, .{ .labels = &.{ "mon", "tue", "wed", "thu", "fri", "sat" }, .highlight = 3 });
        draw.writeColumnChart(draw.panel(tiles[1][1], .{ .title = "Grouped" }), &.{
            .{ .name = "old", .values = &.{ 12, 18, 25, 16 }, .style = fg(violet) },
            .{ .name = "new", .values = &.{ 9, 11, 14, 8 }, .style = fg(green) },
        }, .{ .labels = &.{ "lex", "parse", "sema", "emit" }, .show_values = false });
    }

    fn codePage(gallery: *Gallery, body: Region) void {
        const halves = body.splitColumns([_]Terminal.Length{ .fill, .fill });
        gallery.code.draw(halves[0], new_code, .{ .title = "small.zig", .highlighted = .{ .first = 5, .last = 5 } });
        const stacked = halves[1].splitRows([_]Terminal.Length{ .{ .fixed = 16 }, .fill });
        gallery.json.draw(stacked[1], sample_json, .{ .title = "package.json", .language = .json });
        const right = draw.panel(stacked[0], .{ .title = "Diff" });
        gallery.diff_view.draw(right, gallery.lines, .{ .language = .zig, .title = "small.zig" });
        for ([_]?Region.Rect{ gallery.code.text_place, gallery.json.text_place, gallery.diff_view.text_place }) |place| {
            if (place) |text| gallery.selection.allow(text);
        }
    }

    fn formPage(gallery: *Gallery, body: Region) void {
        const halves = body.splitColumns([_]Terminal.Length{ .fill, .fill });
        const right = draw.panel(halves[1], .{ .title = if (gallery.tree_focused) "Tree (focused)" else "Tree" });
        gallery.tree.draw(right, &tree_nodes, .{});
        const left = draw.panel(halves[0], .{ .title = "Form" });
        gallery.form.draw(left, .{ .gap = 1 });
    }

    fn livePage(gallery: *Gallery, body: Region) !void {
        const rows = body.splitRows([_]Terminal.Length{ .{ .fixed = 9 }, .fill });
        const tiles = rows[0].splitColumns([_]Terminal.Length{ .fill, .fill, .fill });
        var buffer: [16]u8 = undefined;
        const now = gallery.rates[gallery.rates.len - 1];
        const value = std.fmt.bufPrint(&buffer, "{d}", .{now}) catch unreachable;
        draw.writeStat(draw.panel(tiles[0], .{ .title = "Traffic" }), .{ .label = "requests/s", .value = value, .change = 0.08, .history = &gallery.rates });
        const gauges = draw.panel(tiles[1], .{ .title = "Machine" });
        draw.writeGauge(gauges.row(0), @as(f64, @floatFromInt(now)) / 70, .{ .label = "cpu " });
        draw.writeGauge(gauges.row(2), 0.62, .{ .label = "mem " });
        draw.writeGauge(gauges.row(4), 0.93, .{ .label = "disk" });
        _ = gallery.progress.draw(draw.panel(tiles[2], .{ .title = "Jobs" }), gallery.tick, .{});
        const log = draw.panel(rows[1], .{ .title = "Log" });
        gallery.log.draw(log, .{});
        gallery.selection.allow(log.sub(.{}, .{ .rows = log.rows -| 1, .columns = log.columns }).rect());
    }

    fn basicsPage(gallery: *Gallery, body: Region) !void {
        const tiles = draw.grid(2, 3, body);
        const list = draw.panel(tiles[0][0], .{ .title = "List" });
        draw.writeList(list, &.{ "alpha", "bravo", "charlie", "delta", "echo", "foxtrot" }, &gallery.list, .{});
        const choices = draw.panel(tiles[0][1], .{ .title = "Choices" });
        gallery.choices.draw(choices, &.{ .{ .label = "linux" }, .{ .label = "macos" }, .{ .label = "windows" } }, .{});
        const bars_area = draw.panel(tiles[0][2], .{ .title = "Bars" });
        try draw.writeBars(bars_area, &.{
            .{ .label = "sort", .value = 66, .text = "66%", .style = fg(pink) },
            .{ .label = "hash", .value = 21, .text = "21%", .style = fg(teal) },
            .{ .label = "read", .value = 13, .text = "13%", .style = fg(blue) },
        }, .{ .width = bars_area.columns });
        const progress = draw.panel(tiles[1][0], .{ .title = "Progress and sparkline" });
        const part = @as(f64, @floatFromInt(gallery.tick % 101)) / 100;
        try draw.writeProgressBar(progress.row(0), part, .{ .percent = true, .style = fg(green) });
        try draw.writeProgressBar(progress.row(2), part, .{ .fill = .line, .style = fg(blue) });
        try draw.writeSparkline(progress.row(4), &gallery.rates, .{ .style = fg(yellow) });
        const boxes = draw.panel(tiles[1][1], .{ .title = "Rules and gradient" });
        try draw.writeRule(boxes.row(0), boxes.columns, .{ .title = "light", .style = muted });
        try draw.writeRule(boxes.row(2), boxes.columns, .{ .title = "heavy", .line = .heavy, .style = fg(violet) });
        try draw.writeGradient(boxes.row(4), "a gradient across the text", .{ .stops = &.{ .{ .r = 95, .g = 175, .b = 255 }, .{ .r = 240, .g = 150, .b = 190 } } }, .{});
        const text = draw.panel(tiles[1][2], .{ .title = "Boxes" });
        try draw.writeBox(text, &.{ "rounded", "with a title" }, .{ .title = "box", .width = text.columns, .style = fg(teal) });
    }

    fn reportPage(gallery: *Gallery, body: Region) !void {
        const tiles = draw.grid(2, 3, body);
        const samples = [_]f64{ 11, 12, 12, 13, 13, 13, 14, 14, 14, 14, 15, 15, 16, 18, 21, 12, 13, 14 };
        var counts: [8]u64 = undefined;
        const histogram = draw.panel(tiles[0][0], .{ .title = "Histogram" });
        try draw.writeHistogram(histogram, draw.bin(&samples, &counts, .{}), .{ .width = histogram.columns, .bar_style = fg(blue) });
        const range = draw.panel(tiles[0][1], .{ .title = "Range" });
        const options: draw.RangeOptions = .{ .width = range.columns, .from = 0, .to = 100, .box_style = fg(teal) };
        try draw.writeRange(range.row(0), .{ .min = 8, .low = 20, .middle = 31, .high = 44, .max = 70 }, options);
        try draw.writeRange(range.row(2), .{ .min = 30, .low = 45, .middle = 60, .high = 71, .max = 96 }, options);
        try draw.writeAxis(range.row(4), options);
        try changes(draw.panel(tiles[0][2], .{ .title = "Since the last run" }));
        const columns = draw.panel(tiles[1][0], .{ .title = "Columns and fields" });
        const layout: draw.Columns = .{ .widths = &.{ 14, 8, 8 }, .alignments = &.{ .left, .right, .right } };
        try layout.header(columns.row(0), &.{ "span", "self%", "self" });
        try layout.row(columns.row(1), &.{ .{ .text = "sort" }, .{ .text = "66.6" }, .{ .text = "404 ms" } });
        try layout.row(columns.row(2), &.{ .{ .text = "hash" }, .{ .text = "21.0" }, .{ .text = "127 ms" } });
        try draw.writeFields(columns.sub(.{ .row = 4 }, .{ .rows = columns.rows -| 4, .columns = columns.columns }), &.{
            .{ .name = "target", .value = "aarch64-macos" },
            .{ .name = "mode", .value = "ReleaseFast" },
        }, .{});
        const table = draw.panel(tiles[1][1], .{ .title = "Table" });
        draw.writeTable(table, &.{ &.{ "Screen.zig", "12 kB" }, &.{ "Region.zig", "9 kB" }, &.{ "cell.zig", "3 kB" } }, &gallery.table, .{ .widths = &.{ .fill, .{ .fixed = 8 } }, .header = &.{ "file", "size" } });
        gallery.selection.allow(columns.rect());
        gallery.selection.allow(table.rect());
        try treeGuides(draw.panel(tiles[1][2], .{ .title = "Tree guides" }));
    }

    /// A diverging bar with a name and a number on each row.
    fn changes(area: Region) !void {
        const rows = [_]struct { []const u8, f64 }{
            .{ "parse", -0.42 }, .{ "format", -0.13 }, .{ "lex", 0.05 }, .{ "link", 0.27 }, .{ "emit", 0.8 },
        };
        const width = area.columns -| 16;
        for (rows, 0..) |change, at| {
            const line = area.row(@intCast(at * 2));
            const look = fg(if (change[1] < 0) green else pink);
            line.print(change[0], muted);
            const bar = line.sub(.{ .column = 8 }, .{ .rows = 1, .columns = width });
            try draw.writeDivergingBar(bar, change[1], .{ .width = width, .max = 0.5, .left_style = look, .right_style = look });
            var buffer: [8]u8 = undefined;
            const percent: i32 = @intFromFloat(@round(change[1] * 100));
            const sign = if (percent > 0) "+" else "";
            const value = std.fmt.bufPrint(&buffer, "{s}{d}%", .{ sign, percent }) catch unreachable;
            line.sub(.{ .column = area.columns -| 6 }, .{ .rows = 1, .columns = 6 }).print(value, look);
        }
        area.row(11).print("green is faster, pink is slower", muted);
    }

    fn treeGuides(area: Region) !void {
        const names = [_]struct { u16, bool, []const u8 }{
            .{ 0, true, "main" }, .{ 1, false, "parse" }, .{ 2, true, "tokenise" }, .{ 1, true, "emit" }, .{ 2, true, "write" },
        };
        var tree: draw.Tree = .{ .style = muted };
        for (names, 0..) |node, at| {
            const line = area.row(@intCast(at));
            try tree.guide(line, node[0], node[1]);
            line.sub(.{ .column = node[0] * 3 }, .{ .rows = 1, .columns = line.columns -| node[0] * 3 }).print(node[2], .{});
        }
    }

    fn textPage(gallery: *Gallery, body: Region) !void {
        const tiles = draw.grid(2, 2, body);
        gallery.text_view.draw(draw.panel(tiles[0][0], .{ .title = "TextView" }), prose, .{ .line_numbers = muted });
        if (gallery.text_view.text_place) |place| gallery.selection.allow(place);
        const filter = draw.panel(tiles[0][1], .{ .title = "Filter" });
        gallery.filter.draw(filter, &fruit, gallery.query.text(), .{});
        const field = draw.panel(tiles[1][0], .{ .title = "TextField and CodeField" });
        gallery.query.draw(field.row(0), .{ .placeholder = "filter the fruit" });
        gallery.pin.draw(field.sub(.{ .row = 2 }, .{ .rows = field.rows -| 2, .columns = field.columns }), .{ .group = 3 });
        const keys = draw.panel(tiles[1][1], .{ .title = "Popups" });
        keys.row(0).print("F3 opens a Dialog.", .{});
        keys.row(1).print("F4 opens a Menu.", .{});
        if (gallery.menu) |*menu| try menu.draw(body, .{ .items = &.{ "Open", "Rename", "Delete" } });
        if (gallery.dialog) |*dialog| try dialog.draw(body, .{ .title = "Quit", .message = "Close the gallery?", .buttons = &.{ "Yes", "No" } });
    }

    fn textEvent(gallery: *Gallery, event: Terminal.Event) void {
        if (gallery.dialog) |*dialog| {
            switch (dialog.handle(event)) {
                .chosen, .cancelled => gallery.dialog = null,
                .used, .ignored => {},
            }

            return;
        }
        if (gallery.menu) |*menu| {
            switch (menu.handle(event)) {
                .chosen, .cancelled => gallery.menu = null,
                .used, .ignored => {},
            }

            return;
        }
        if (gallery.text_view.handle(event) and event == .mouse) return;
        if (event == .text) {
            gallery.query.insert(event.text);
            gallery.filter.update(&fruit, gallery.query.text());
        }
        if (event != .key) return;
        if (event.key.is(.function(3))) {
            gallery.dialog = .{};
        } else if (event.key.is(.function(4))) {
            gallery.menu = .{ .at = .{ .row = 20, .column = 70 } };
        } else if (!gallery.filter.list.handle(event.key, gallery.filter.count) and gallery.query.handle(event.key)) {
            gallery.filter.update(&fruit, gallery.query.text());
        }
    }

    // Events.

    /// Returns `false` to end the program.
    fn handle(gallery: *Gallery, event: Terminal.Event) bool {
        switch (gallery.selection.handle(event)) {
            .ignored => {},
            .changed => return true,
            .selected => {
                gallery.is_copying = true;

                return true;
            },
        }
        // Only the mouse goes to the tabs. The arrows belong to the page.
        if (event == .mouse and gallery.tabs.handle(event)) {
            return gallery.show(@min(gallery.tabs.selected, pages.len - 1));
        }
        if (event == .key) {
            const key = event.key;
            if (key.is(.ctrl('c'))) return false;
            if (key.is(.page_down)) return gallery.show((@backingInt(gallery.page) + 1) % pages.len);
            if (key.is(.page_up)) return gallery.show((@backingInt(gallery.page) + pages.len - 1) % pages.len);
            if (gallery.page != .forms and gallery.page != .text) {
                const deselects = gallery.page == .flow and gallery.view.selected != null;
                if (key.is(.char('q')) or (key.is(.escape) and !deselects)) return false;
                for (0..pages.len) |at| {
                    if (key.is(.char(@intCast('1' + at)))) return gallery.show(at);
                }
            }
        }
        gallery.pageEvent(event);

        return true;
    }

    fn show(gallery: *Gallery, index: usize) bool {
        gallery.page = @fromBackingInt(@intCast(index));
        gallery.tabs.selected = index;
        if (gallery.page == .live) gallery.welcome();

        return true;
    }

    fn pageEvent(gallery: *Gallery, event: Terminal.Event) void {
        switch (gallery.page) {
            .flow => {
                if (gallery.view.handle(event, gallery.calls(), &gallery.places) != .connected) return;
                if (gallery.edge_count == edges_max) return;
                const ends = gallery.view.connection;
                gallery.edges[gallery.edge_count] = .{ .from = ends[0], .to = ends[1], .style = fg(yellow), .animated = true };
                gallery.edge_count += 1;
            },
            .code => {
                if (event == .key) _ = gallery.diff_view.handle(event);
                _ = gallery.code.handle(event);
            },
            .forms => gallery.formEvent(event),
            .live => gallery.liveEvent(event),
            .basics => if (event == .key) {
                if (!gallery.list.handle(event.key, 6)) _ = gallery.choices.handle(event.key, &.{ .{ .label = "linux" }, .{ .label = "macos" }, .{ .label = "windows" } });
            },
            .text => gallery.textEvent(event),
            .spinners, .charts, .reports => {},
        }
    }

    fn formEvent(gallery: *Gallery, event: Terminal.Event) void {
        if (event == .key and event.key.is(.function(2))) {
            gallery.tree_focused = !gallery.tree_focused;

            return;
        }
        if (gallery.tree_focused and event == .key) {
            _ = gallery.tree.handle(event, &tree_nodes);

            return;
        }
        switch (gallery.form.handle(event)) {
            .submitted => _ = gallery.toasts.push(gallery.tick * step_ms, .success, "the form is fine", .{ .title = "Submitted" }),
            .ignored => _ = gallery.tree.handle(event, &tree_nodes),
            .used, .changed, .cancelled => {},
        }
    }

    fn liveEvent(gallery: *Gallery, event: Terminal.Event) void {
        if (gallery.toasts.handle(event)) return;
        if (event == .key) {
            const now = gallery.tick * step_ms;
            if (event.key.is(.char('t'))) {
                _ = gallery.toasts.push(now, .info, "a new message arrived", .{ .title = "Note" });

                return;
            }
            if (event.key.is(.char('e'))) {
                gallery.log.push(.err, "12:05:00", "something failed");
                _ = gallery.toasts.push(now, .err, "something failed", .{});

                return;
            }
        }
        _ = gallery.log.handle(event);
    }
};

fn ratesAsFloats(rates: [60]u64) [60]f64 {
    var values: [60]f64 = undefined;
    for (&values, rates) |*value, rate| value.* = @floatFromInt(rate);

    return values;
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const gallery = try arena.create(Gallery);
    gallery.* = .{};
    try gallery.setUp(arena);
    if (args.len > 2 and std.mem.eql(u8, args[1], "--snapshot")) {
        return snapshot(init, gallery, try std.fmt.parseInt(usize, args[2], 10));
    }

    const session = Terminal.Session.start(init.io, init.gpa, .{
        .mouse = true,
        .environ = init.environ_map,
    }) catch |err| switch (err) {
        error.NotATerminal => return std.log.err("the gallery needs a terminal", .{}),
        else => |other| return other,
    };
    defer session.stop();

    const step: Io.Duration = .fromMilliseconds(step_ms);
    var next_step = Io.Timestamp.now(init.io, .awake).addDuration(step);
    var is_open = true;
    while (is_open) {
        try gallery.frame((try session.frame()));
        try session.render();
        try gallery.copy(session);

        const now = Io.Timestamp.now(init.io, .awake);
        const left = now.durationTo(next_step);
        if (left.nanoseconds <= 0) {
            gallery.advance(gallery.tick * step_ms);
            next_step = now.addDuration(step);
            continue;
        }
        var event = try session.next(left);
        for (0..events_max) |_| {
            is_open = gallery.handle(event orelse break);
            if (!is_open) break;
            event = try session.next(.fromNanoseconds(0));
        }
    }
}

/// Writes one frame of a page, with colours.
fn snapshot(init: std.process.Init, gallery: *Gallery, page: usize) !void {
    _ = gallery.show(std.math.clamp(page, 1, pages.len) - 1);
    var screen: Terminal.Screen = try .init(init.gpa, .{ .rows = 40, .columns = 130 });
    defer screen.deinit(init.gpa);
    try gallery.frame(screen.area());
    var buffer: [4096]u8 = undefined;
    var file = Io.File.stdout().writerStreaming(init.io, &buffer);
    try screen.writeLines(.{ .writer = &file.interface, .mode = .escape_codes });
    try file.interface.flush();
}
