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
const panel_fill = rgb(30, 32, 42);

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

const group_title = "compiler";
const group_members = [_]u16{ 2, 3 };
const chart_node = 1;

const flow_keys = [_][2][]const u8{
    .{ "wheel + -", "zoom" },
    .{ "f  0", "fit, 100%" },
    .{ "drag", "pan or move" },
    .{ "ctrl+drag", "box select" },
    .{ "ctrl+click", "add to it" },
    .{ "m", "box mode" },
    .{ "ctrl+a  esc", "all, none" },
    .{ "drag ● ▼", "connect" },
    .{ "drag ◢", "resize" },
    .{ "del", "remove" },
    .{ "i", "view only" },
    .{ "c  r", "centre/reset" },
};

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
    \\/// A cache with a fixed size.
    \\pub const Cache = struct {
    \\    items: [64]u32 = undefined,
    \\    len: usize = 0,
    \\
    \\    /// Adds a value. The oldest value leaves.
    \\    pub fn put(cache: *Cache, value: u32) void {
    \\        if (cache.len < 64) {
    \\            cache.items[cache.len] = value;
    \\            cache.len += 1;
    \\        }
    \\    }
    \\
    \\    pub fn has(cache: Cache, value: u32) bool {
    \\        for (cache.items) |item| {
    \\            if (item == value) return true;
    \\        }
    \\        return false;
    \\    }
    \\};
;

const new_code =
    \\const std = @import("std");
    \\
    \\/// A cache with a fixed size.
    \\pub const Cache = struct {
    \\    items: [128]u32 = undefined,
    \\    len: usize = 0,
    \\    next: usize = 0,
    \\
    \\    /// Adds a value. The oldest value leaves.
    \\    pub fn put(cache: *Cache, value: u32) void {
    \\        cache.items[cache.next] = value;
    \\        cache.next = (cache.next + 1) % cache.items.len;
    \\        cache.len = @min(cache.len + 1, cache.items.len);
    \\    }
    \\
    \\    pub fn has(cache: Cache, value: u32) bool {
    \\        for (cache.items[0..cache.len]) |item| {
    \\            if (item == value) return true;
    \\        }
    \\        return false;
    \\    }
    \\};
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

const targets = [_]Terminal.Choices.Item{ .{ .label = "linux" }, .{ .label = "macos" }, .{ .label = "windows" } };

const link_target = "https://github.com/zmscode/stdx";

const Gallery = struct {
    page: Page = .flow,
    tick: u64 = 0,
    tabs: Terminal.Tabs = .{},

    edges: [edges_max]graph.Edge = undefined,
    edge_count: usize = 0,
    nodes: [calls_nodes.len]graph.Node = calls_nodes,
    node_count: usize = calls_nodes.len,
    places: [calls_nodes.len]graph.Place = undefined,
    members: [group_members.len]u16 = group_members,
    groups: [1]graph.Group = undefined,
    /// The node with the line chart, until the user removes it.
    chart: ?u16 = chart_node,
    view: graph.View = .{ .has_controls = true, .minimap = .{ .rows = 6, .columns = 20 } },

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
    /// Where the last frame put the link, and if the user clicked it.
    link_place: ?Region.Rect = null,
    is_link_wanted: bool = false,
    is_over_link: bool = false,
    copied: [16 * 1024]u8 = undefined,
    copied_len: usize = 0,

    list: Terminal.ListState = .{},
    choices: Terminal.Choices = .{ .kind = .many, .chosen = &.{} },
    checked: [3]bool = .{ true, true, false },
    picked: [3]bool = .{ false, true, false },
    /// `true` to copy text as soon as the mouse selects it.
    copy_on_select: bool = false,
    name_buffer: [64]u8 = undefined,

    /// Sets the parts that point into the gallery itself.
    fn setUp(gallery: *Gallery, gpa: std.mem.Allocator) !void {
        try gallery.resetGraph();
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

    fn resetGraph(gallery: *Gallery) !void {
        @memcpy(gallery.edges[0..first_edges.len], &first_edges);
        gallery.edge_count = first_edges.len;
        gallery.nodes = calls_nodes;
        gallery.node_count = calls_nodes.len;
        gallery.members = group_members;
        gallery.groups = .{.{ .title = group_title, .members = &gallery.members, .style = fg(grey) }};
        gallery.chart = chart_node;
        gallery.view.deselect();
        try graph.layout(gallery.calls(), &gallery.places, .{ .rank_gap = 4, .node_gap = 11 });
    }

    fn calls(gallery: *const Gallery) graph.Graph {
        return .{ .nodes = gallery.nodes[0..gallery.node_count], .edges = gallery.edges[0..gallery.edge_count], .groups = &gallery.groups };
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
        // A drag that stays at the border of the canvas keeps the view moving.
        if (gallery.page == .flow) _ = gallery.view.step(gallery.calls(), gallery.places[0..gallery.node_count]);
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
        // A terminal that cannot change the shape of the pointer keeps its own.
        area.screen.pointer = if (gallery.is_over_link and gallery.page == .text) .pointer else .default;
        if (gallery.is_copying) {
            gallery.is_copying = false;
            gallery.copied_len = gallery.selection.read(area.screen, &gallery.copied).len;
        }
        gallery.toasts.draw(body, gallery.tick * step_ms, .{ .corner = .bottom_right });
        foot.print(switch (gallery.page) {
            .flow => "wheel zooms · drag moves or pans · ctrl+drag selects · drag ● to connect · del removes · Esc deselects · q quit",
            .spinners, .charts => "PageUp/PageDown or 1-9 change the page · q quit",
            .code => "drag to select · y copies · o copies on select · n/p next change · f fold · q quit",
            .forms => "Tab move · Space/arrows change · Ctrl+T moves to the tree · PageUp/PageDown page · Ctrl-C quit",
            .live => "drag to select · y copies · t toast · e error line · arrows scroll · q quit",
            .basics => "arrows select · Space toggles · q quit",
            .reports => "drag to select · y copies · arrows select a row · q quit",
            .text => "type to filter · Ctrl+F dialog · Ctrl+G menu · drag and Ctrl+Y copy · PageUp/PageDown page · Ctrl-C quit",
        }, muted);
    }

    fn flowPage(gallery: *Gallery, body: Region) void {
        const parts = body.splitColumns([_]Terminal.Length{ .fill, .{ .fixed = 28 } });
        const canvas = parts[0];
        const places = gallery.places[0..gallery.node_count];
        gallery.view.draw(canvas, gallery.calls(), places, .{ .grid = true, .tick = gallery.tick });
        if (gallery.chart) |at| gallery.flowChart(canvas, places[at]);
        gallery.flowLegend(draw.panel(parts[1], .{ .title = "Call graph" }));
    }

    /// A line chart in a node.
    fn flowChart(gallery: *Gallery, canvas: Region, place: graph.Place) void {
        const inside = gallery.view.inner(canvas, place) orelse return;
        const chart = inside.sub(.{ .column = 1 }, .{ .rows = inside.rows, .columns = inside.columns -| 2 });
        draw.writeLineChart(chart, &.{.{ .values = &ratesAsFloats(gallery.rates), .style = fg(green) }}, .{ .axes = false });
    }

    fn flowLegend(gallery: *Gallery, side: Region) void {
        for (flow_keys, 0..) |key, at| {
            const line = side.row(@intCast(at));
            line.print(key[0], .{ .bold = true, .foreground = blue });
            line.sub(.{ .column = 12 }, .{ .rows = 1, .columns = line.columns -| 12 }).print(key[1], muted);
        }
        const status = side.row(flow_keys.len + 1);
        status.print(if (gallery.view.is_locked) "view only" else "editing", fg(if (gallery.view.is_locked) yellow else green));
        var buffer: [48]u8 = undefined;
        const count = gallery.view.chosen.count();
        const index = gallery.view.selected orelse {
            if (gallery.view.selected_edge != null) side.row(flow_keys.len + 2).print("1 edge selected", muted);

            return;
        };
        if (index >= gallery.node_count) return;
        const node = gallery.nodes[index];
        const name = if (node.title.len > 0) node.title else node.label;
        const text = if (count > 1) std.fmt.bufPrint(&buffer, "{d} nodes selected", .{count}) catch name else name;
        side.row(flow_keys.len + 2).print(text, .{ .bold = true, .foreground = blue });
    }

    fn flowEvent(gallery: *Gallery, event: Terminal.Event) void {
        if (event == .key and event.key.is(.char('r'))) {
            // The graph of the program is within the limits of `layout`.
            gallery.resetGraph() catch unreachable;
            gallery.view.fit();

            return;
        }
        const places = gallery.places[0..gallery.node_count];
        switch (gallery.view.handle(event, gallery.calls(), places)) {
            .connected => gallery.connect(),
            .reconnected => {
                const edge = &gallery.edges[gallery.view.reconnected];
                edge.from, edge.to = gallery.view.connection;
            },
            .delete => gallery.removeSelected(),
            .ignored, .changed, .activated => {},
        }
    }

    fn connect(gallery: *Gallery) void {
        if (gallery.edge_count == edges_max) return;
        const ends = gallery.view.connection;
        gallery.edges[gallery.edge_count] = .{ .from = ends[0], .to = ends[1], .style = fg(yellow), .animated = true };
        gallery.edge_count += 1;
    }

    fn removeSelected(gallery: *Gallery) void {
        const left = gallery.view.remove(gallery.nodes[0..gallery.node_count], gallery.places[0..gallery.node_count], gallery.edges[0..gallery.edge_count]);
        gallery.node_count = left.node_count;
        gallery.edge_count = left.edge_count;
        if (gallery.chart) |old| gallery.chart = left.new_index[old];
        var count: usize = 0;
        for (gallery.groups[0].members) |old| {
            gallery.members[count] = left.new_index[old] orelse continue;
            count += 1;
        }
        gallery.groups[0].members = gallery.members[0..count];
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
        const tiles = draw.grid(2, 3, body);
        const rates = ratesAsFloats(gallery.rates);
        var slow: [rates.len]f64 = undefined;
        for (&slow, rates, 0..) |*value, rate, at| value.* = rate / 2 + @as(f64, @floatFromInt(at % 3));
        const limit: [rates.len]f64 = @splat(45);
        draw.writeLineChart(draw.panel(tiles[0][0], .{ .title = "Live lines" }), &.{
            .{ .name = "build", .values = &rates, .style = fg(teal) },
            .{ .name = "test", .values = &slow, .style = fg(pink) },
        }, .{ .unit = " ms", .x_labels = &.{ "then", "now" } });
        draw.writeLineChart(draw.panel(tiles[0][1], .{ .title = "Budget and cursor" }), &.{
            .{ .name = "p99", .values = &rates, .style = fg(violet) },
            .{ .name = "budget", .values = &limit, .style = fg(yellow), .pattern = .dashed },
        }, .{ .min = 0, .max = 70, .cursor = @intCast(gallery.tick % 30) });
        scatter(draw.panel(tiles[0][2], .{ .title = "Scatter" }));
        draw.writeColumnChart(draw.panel(tiles[1][0], .{ .title = "Columns, one marked" }), &.{.{ .values = &.{ 12, 30, 22, 41, 9, 27 }, .style = fg(blue) }}, .{ .labels = &.{ "mon", "tue", "wed", "thu", "fri", "sat" }, .highlight = 3, .highlight_style = fg(yellow) });
        draw.writeColumnChart(draw.panel(tiles[1][1], .{ .title = "Grouped series" }), &.{
            .{ .name = "debug", .values = &.{ 12, 18, 25, 16 }, .style = fg(violet) },
            .{ .name = "safe", .values = &.{ 9, 11, 14, 8 }, .style = fg(teal) },
            .{ .name = "fast", .values = &.{ 5, 7, 9, 4 }, .style = fg(green) },
        }, .{ .labels = &.{ "lex", "parse", "sema", "emit" }, .show_values = false, .unit = "ms" });
        gallery.sparks(draw.panel(tiles[1][2], .{ .title = "Sparklines and bars" }));
    }

    /// Two clouds of points with their own `x` values.
    fn scatter(area: Region) void {
        var x: [2][40]f64 = undefined;
        var y: [2][40]f64 = undefined;
        for (0..40) |at| {
            const turn: f64 = @floatFromInt(at);
            x[0][at] = 30 + 18 * @sin(turn * 2.4) + turn / 4;
            y[0][at] = 30 + 14 * @cos(turn * 1.7);
            x[1][at] = 70 + 16 * @cos(turn * 2.9);
            y[1][at] = 60 + 18 * @sin(turn * 1.3);
        }
        draw.writeLineChart(area, &.{
            .{ .name = "cold", .x = &x[0], .values = &y[0], .style = fg(blue) },
            .{ .name = "warm", .x = &x[1], .values = &y[1], .style = fg(pink) },
        }, .{ .kind = .scatter, .min = 0, .max = 90, .x_min = 0, .x_max = 100 });
    }

    fn sparks(gallery: *const Gallery, area: Region) void {
        const names = [_][]const u8{ "cpu", "net", "disk" };
        const colours = [_]Colour{ green, blue, yellow };
        for (names, colours, 0..) |name, colour, at| {
            const line = area.row(@intCast(at * 2));
            line.print(name, muted);
            const values = gallery.rates[at * 9 ..][0..36];
            draw.writeSparkline(line.sub(.{ .column = 6 }, .{ .rows = 1, .columns = line.columns -| 6 }), values, .{ .style = fg(colour) }) catch unreachable;
        }
        const rest = area.sub(.{ .row = 7 }, .{ .rows = area.rows -| 7, .columns = area.columns });
        draw.writeBars(rest, &.{
            .{ .label = "zig", .value = 71, .text = "71%", .style = fg(yellow) },
            .{ .label = "fish", .value = 18, .text = "18%", .style = fg(teal) },
            .{ .label = "web", .value = 11, .text = "11%", .style = fg(violet) },
        }, .{ .width = rest.columns }) catch unreachable;
    }

    fn codePage(gallery: *Gallery, body: Region) void {
        const halves = body.splitColumns([_]Terminal.Length{ .{ .percent = 45 }, .fill });
        const left = halves[0].splitRows([_]Terminal.Length{ .fill, .{ .fixed = 10 } });
        gallery.code.draw(left[0], new_code, .{ .title = "cache.zig", .highlighted = .{ .first = 11, .last = 13 } });
        gallery.json.draw(left[1], sample_json, .{ .title = "package.json", .language = .json });
        const right = draw.panel(halves[1], .{ .title = "Diff" });
        gallery.diff_view.draw(right, gallery.lines, .{ .language = .zig, .title = "cache.zig" });
        for ([_]?Region.Rect{ gallery.code.text_place, gallery.json.text_place, gallery.diff_view.text_place }) |place| {
            if (place) |text| gallery.selection.allow(text);
        }
    }

    fn formPage(gallery: *Gallery, body: Region) void {
        const halves = body.splitColumns([_]Terminal.Length{ .fill, .fill });
        const right = halves[1].splitRows([_]Terminal.Length{ .fill, .{ .fixed = 12 } });
        const tree = draw.panel(right[0], .{ .title = if (gallery.tree_focused) "Tree (focused)" else "Tree" });
        gallery.tree.draw(tree, &tree_nodes, .{});
        variants(draw.panel(right[1], .{ .title = "Other looks" }));
        const left = draw.panel(halves[0], .{ .title = "Form" });
        gallery.form.draw(left, .{ .gap = 1 });
    }

    /// The marks that the controls can have.
    fn variants(area: Region) void {
        var on: Terminal.Toggle = .{ .is_on = true };
        var off: Terminal.Toggle = .{};
        const marks = [_]struct { []const u8, Terminal.Toggle.Marks }{ .{ "block", .{} }, .{ "pill", .pill }, .{ "ascii", .ascii } };
        for (marks, 0..) |set, at| {
            const line = area.row(@intCast(at * 2));
            line.print(set[0], muted);
            on.draw(line.sub(.{ .column = 8 }, .{ .rows = 1, .columns = 12 }), .{ .marks = set[1] });
            off.draw(line.sub(.{ .column = 22 }, .{ .rows = 1, .columns = 12 }), .{ .marks = set[1] });
        }
        area.row(6).print("trees   ▼ ▶    ⌄ ›    ⊟ ⊞", .{});
        area.row(8).print("menus", muted);
        var select: Terminal.Select = .{ .items = &.{"Debug"}, .selected = 0 };
        select.draw(area.sub(.{ .row = 8, .column = 8 }, .{ .rows = 1, .columns = 12 }), .{});
        select.draw(area.sub(.{ .row = 8, .column = 22 }, .{ .rows = 1, .columns = 14 }), .{ .marks = .{ .right = " ⇕ " } });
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
        const rows = body.splitRows([_]Terminal.Length{ .{ .fixed = 3 }, .{ .fixed = 13 }, .fill });
        try banner(rows[0], gallery.tick);
        const top = rows[1].splitColumns([_]Terminal.Length{ .fill, .fill, .fill });
        gallery.buttonsPanel(draw.panel(top[0], .{ .title = "Buttons and choices" }));
        try gallery.progressPanel(draw.panel(top[1], .{ .title = "Progress" }));
        const list = draw.panel(top[2], .{ .title = "List" });
        draw.writeList(list, &.{ "● parser", "● checker", "● codegen", "○ linker", "○ docs", "○ release" }, &gallery.list, .{});
        const bottom = rows[2].splitColumns([_]Terminal.Length{ .fill, .fill, .fill });
        try boxes(draw.panel(bottom[0], .{ .title = "Boxes" }));
        badges(draw.panel(bottom[1], .{ .title = "Badges" }));
        swatches(draw.panel(bottom[2], .{ .title = "24-bit colour, two pixels in a cell" }), gallery.tick);
    }

    fn banner(area: Region, tick: u64) !void {
        const text = "✦  s t d x   ·   t e r m i n a l   w i d g e t s  ✦";
        const width: u16 = @intCast(draw.textWidth(text));
        const line = area.sub(.{ .row = 1, .column = (area.columns -| width) / 2 }, .{ .rows = 1, .columns = width });
        const stops = [_]Terminal.Rgb{ .{ .r = 95, .g = 175, .b = 255 }, .{ .r = 190, .g = 150, .b = 250 }, .{ .r = 240, .g = 150, .b = 190 }, .{ .r = 240, .g = 200, .b = 110 } };
        const turn = tick / 12 % stops.len;
        try draw.writeGradient(line, text, .{ .stops = &.{ stops[turn], stops[(turn + 1) % stops.len], stops[(turn + 2) % stops.len] } }, .{ .bold = true });
    }

    fn buttonsPanel(gallery: *Gallery, area: Region) void {
        var button: Terminal.Button = .{};
        button.draw(area.row(0), "Build", .{ .focused = true });
        button.draw(area.sub(.{ .column = 12 }, .{ .rows = 1, .columns = 10 }), "Test", .{});
        button.draw(area.sub(.{ .column = 22 }, .{ .rows = 1, .columns = 10 }), "Ship", .{ .disabled = true });
        const list = area.sub(.{ .row = 2 }, .{ .rows = 3, .columns = area.columns });
        gallery.choices.draw(list, &targets, .{});
        var radio: Terminal.Choices = .{ .kind = .one, .chosen = &gallery.picked };
        radio.draw(area.sub(.{ .row = 6 }, .{ .rows = 3, .columns = area.columns }), &.{ .{ .label = "small" }, .{ .label = "fast" }, .{ .label = "safe" } }, .{});
    }

    fn progressPanel(gallery: *const Gallery, area: Region) !void {
        const part = @as(f64, @floatFromInt(gallery.tick % 101)) / 100;
        try draw.writeProgressBar(area.row(0), part, .{ .percent = true, .gradient = .{ .stops = &.{ .{ .r = 95, .g = 175, .b = 255 }, .{ .r = 135, .g = 215, .b = 135 } } } });
        try draw.writeProgressBar(area.row(2), part, .{ .fill = .line, .style = fg(pink), .percent = true });
        try draw.writeProgressBar(area.row(4), part, .{ .fill = .shades, .style = fg(violet), .percent = true });
        try draw.writeProgressBar(area.row(6), part, .{ .fill = .{ .full = "▰", .empty = "▱" }, .style = fg(yellow), .percent = true });
        try draw.writeProgressBar(area.row(8), part, .{ .fill = .ascii, .percent = true });
        draw.writeGauge(area.row(10), part, .{ .label = "disk" });
    }

    fn boxes(area: Region) !void {
        const tiles = draw.grid(3, 2, area);
        const sets = [_]struct { []const u8, draw.Line, Colour }{
            .{ "light", .light, blue },   .{ "rounded", .rounded, teal },  .{ "heavy", .heavy, violet },
            .{ "double", .double, pink }, .{ "dashed", .rounded, yellow }, .{ "ascii", .ascii, grey },
        };
        for (sets, 0..) |set, at| {
            try draw.writeBox(tiles[at / 2][at % 2], &.{set[0]}, .{ .width = tiles[at / 2][at % 2].columns, .height = tiles[at / 2][at % 2].rows, .line = set[1], .style = fg(set[2]) });
        }
    }

    fn badges(area: Region) void {
        const sets = [_]struct { []const u8, Colour, []const u8 }{
            .{ " PASS ", green, "848 tests" },   .{ " WARN ", yellow, "2 slow tests" },
            .{ " FAIL ", pink, "link step" },    .{ " INFO ", blue, "cache is warm" },
            .{ " SKIP ", grey, "windows only" }, .{ " NEW  ", violet, "Selection widget" },
        };
        for (sets, 0..) |set, at| {
            const line = area.row(@intCast(at * 2));
            line.print(set[0], .{ .bold = true, .foreground = rgb(20, 20, 28), .background = set[1] });
            line.sub(.{ .column = 8 }, .{ .rows = 1, .columns = line.columns -| 8 }).print(set[2], .{});
        }
    }

    /// A field of colour. The upper half block has two colours in one cell.
    fn swatches(area: Region, tick: u64) void {
        for (0..area.rows) |row| {
            for (0..area.columns) |column| {
                const red: u8 = @intCast(column * 255 / @max(area.columns, 1));
                const down: u8 = @intCast(row * 255 / @max(area.rows, 1));
                const blue_part: u8 = @intCast((tick * 3 + column) % 256);
                const cell = area.sub(.{ .row = @intCast(row), .column = @intCast(column) }, .{ .rows = 1, .columns = 1 });
                cell.print("▀", .{ .foreground = rgb(red, down, 255 - blue_part / 2), .background = rgb(red, down +| 20, 200 - blue_part / 2) });
            }
        }
    }

    fn reportPage(gallery: *Gallery, body: Region) !void {
        const rows = body.splitRows([_]Terminal.Length{ .{ .fixed = 16 }, .fill });
        const top = rows[0].splitColumns([_]Terminal.Length{ .fill, .{ .percent = 38 } });
        try histogram(draw.panel(top[0], .{ .title = "Request time, ms" }));
        try changes(draw.panel(top[1], .{ .title = "Since the last run" }));
        const bottom = rows[1].splitColumns([_]Terminal.Length{ .fill, .fill });
        const profile_area = draw.panel(bottom[0], .{ .title = "Profile" });
        try profile(profile_area);
        const table = draw.panel(bottom[1], .{ .title = "Files" });
        draw.writeTable(table, &.{
            &.{ "Screen.zig", "12.4 kB", "2 min", "changed" }, &.{ "Region.zig", "9.1 kB", "1 h", "" },
            &.{ "cell.zig", "3.0 kB", "3 d", "" },             &.{ "render.zig", "7.7 kB", "3 d", "new" },
            &.{ "glyph.zig", "5.2 kB", "6 d", "" },
        }, &gallery.table, .{
            .widths = &.{ .fill, .{ .fixed = 9 }, .{ .fixed = 7 }, .{ .fixed = 9 } },
            .header = &.{ "file", "size", "age", "state" },
            .header_style = .{ .bold = true, .foreground = blue },
            .gap = 3,
            .lines = .light,
            .stripe_style = .{ .background = panel_fill },
        });
        gallery.selection.allow(profile_area.rect());
        gallery.selection.allow(table.rect());
    }

    fn histogram(area: Region) !void {
        var samples: [600]f64 = undefined;
        var random: std.Random.DefaultPrng = .init(7);
        for (&samples) |*sample| sample.* = @max(4, 20 + random.random().floatNorm(f64) * 5);
        var counts: [16]u64 = undefined;
        try draw.writeHistogram(area, draw.bin(&samples, &counts, .{}), .{ .width = area.columns, .height = area.rows -| 2, .bar_style = fg(blue), .text_style = muted });
    }

    /// A profiler table: each cell has its own colour, and a bar shows the share.
    fn profile(area: Region) !void {
        const layout: draw.Columns = .{ .widths = &.{ 14, 7, 8, 18 }, .alignments = &.{ .left, .right, .right, .left } };
        try layout.header(area.row(0), &.{ "function", "calls", "self", "share" });
        const spans = [_]struct { []const u8, []const u8, []const u8, []const u8, Colour }{
            .{ "sort", "60", "404 ms", "████████████▌", pink },
            .{ "hash", "8 120", "127 ms", "████▏", yellow },
            .{ "parse", "1", "98 ms", "███▏", yellow },
            .{ "read", "12", "44 ms", "█▍", green },
            .{ "render", "240", "31 ms", "█", green },
            .{ "flush", "240", "6 ms", "▎", green },
        };
        for (spans, 2..) |span, row| {
            try layout.row(area.row(@intCast(row)), &.{
                .{ .text = span[0], .style = .{ .bold = true } }, .{ .text = span[1], .style = muted },
                .{ .text = span[2], .style = fg(span[4]) },       .{ .text = span[3], .style = fg(span[4]) },
            });
        }
        area.row(1).fill("─", muted);
    }

    /// A diverging bar with a name and a number on each row.
    fn changes(area: Region) !void {
        const rows = [_]struct { []const u8, f64 }{
            .{ "parse", -0.42 }, .{ "format", -0.13 }, .{ "lex", 0.05 }, .{ "link", 0.27 }, .{ "emit", 0.8 },
        };
        const width = area.columns -| 16;
        for (rows, 0..) |change, at| {
            const line = area.row(@intCast(at * 2 + 1));
            const look = fg(if (change[1] < 0) green else pink);
            line.print(change[0], muted);
            const bar = line.sub(.{ .column = 8 }, .{ .rows = 1, .columns = width });
            // The largest change fills a side, so no bar goes past its end.
            try draw.writeDivergingBar(bar, change[1], .{ .width = width, .max = 0.8, .left_style = look, .right_style = look });
            var buffer: [8]u8 = undefined;
            const percent: i32 = @intFromFloat(@round(change[1] * 100));
            const sign = if (percent > 0) "+" else "";
            const value = std.fmt.bufPrint(&buffer, "{s}{d}%", .{ sign, percent }) catch unreachable;
            line.sub(.{ .column = area.columns -| 6 }, .{ .rows = 1, .columns = 6 }).print(value, look);
        }
        area.row(12).print("green is faster, pink is slower", muted);
    }

    fn textPage(gallery: *Gallery, body: Region) !void {
        const rows = body.splitRows([_]Terminal.Length{ .{ .fixed = 15 }, .fill });
        const top = rows[0].splitColumns([_]Terminal.Length{ .fill, .fill, .fill });
        const styled = draw.panel(top[0], .{ .title = "Styles" });
        styles(styled);
        try colourPanel(draw.panel(top[1], .{ .title = "Colours and gradients" }));
        const words = draw.panel(top[2], .{ .title = "Unicode and links" });
        gallery.link_place = unicode(words);
        const bottom = rows[1].splitColumns([_]Terminal.Length{ .fill, .fill, .fill });
        gallery.text_view.draw(draw.panel(bottom[0], .{ .title = "TextView" }), prose, .{ .line_numbers = muted });
        const filter = draw.panel(bottom[1], .{ .title = "Filter: type to search" });
        gallery.filter.draw(filter, &fruit, gallery.query.text(), .{});
        const field = draw.panel(bottom[2], .{ .title = "CodeField" });
        gallery.pin.draw(field, .{ .group = 3 });
        field.row(4).print("Ctrl+F opens a dialog.", muted);
        field.row(5).print("Ctrl+G opens a menu.", muted);
        for ([_]Region{ styled, words }) |part| gallery.selection.allow(part.rect());
        if (gallery.text_view.text_place) |place| gallery.selection.allow(place);
        if (gallery.menu) |*menu| try menu.draw(body, .{ .items = &.{ "Open", "Rename", "Delete" } });
        if (gallery.dialog) |*dialog| try dialog.draw(body, .{ .title = "Quit", .message = "Close the gallery?", .buttons = &.{ "Yes", "No" } });
    }

    fn styles(area: Region) void {
        const sets = [_]struct { []const u8, Style }{
            .{ "bold", .{ .bold = true } },
            .{ "dim", .{ .dim = true } },
            .{ "italic", .{ .italic = true } },
            .{ "strikethrough", .{ .strikethrough = true } },
            .{ "underline", .{ .underline = true } },
            .{ "double underline", .{ .underline = true, .underline_style = .double } },
            .{ "curly, in red", .{ .underline = true, .underline_style = .curly, .underline_colour = pink } },
            .{ "dotted, in blue", .{ .underline = true, .underline_style = .dotted, .underline_colour = blue } },
            .{ "dashed, in green", .{ .underline = true, .underline_style = .dashed, .underline_colour = green } },
            .{ " highlighted ", .{ .bold = true, .foreground = rgb(20, 20, 28), .background = yellow } },
            .{ "bold italic teal", .{ .bold = true, .italic = true, .foreground = teal } },
        };
        for (sets, 0..) |set, at| area.row(@intCast(at)).print(set[0], set[1]);
    }

    fn colourPanel(area: Region) !void {
        const basic = [_]Colour{ .{ .basic = .red }, .{ .basic = .green }, .{ .basic = .yellow }, .{ .basic = .blue }, .{ .basic = .magenta }, .{ .basic = .cyan }, .{ .basic = .white }, .{ .basic = .bright_black } };
        for (basic, 0..) |colour, index| {
            const chip = area.sub(.{ .column = @intCast(index * 4) }, .{ .rows = 2, .columns = 3 });
            chip.fill(" ", .{ .background = colour });
        }
        const words = "gradients run across any text you like";
        try draw.writeGradient(area.row(3), words, .{ .stops = &.{ .{ .r = 95, .g = 175, .b = 255 }, .{ .r = 240, .g = 150, .b = 190 } } }, .{});
        try draw.writeGradient(area.row(5), words, .{ .stops = &.{ .{ .r = 135, .g = 215, .b = 135 }, .{ .r = 240, .g = 200, .b = 110 } } }, .{ .bold = true });
        try draw.writeGradient(area.row(7), "████████████████████████████████████████", .{ .stops = &.{ .{ .r = 240, .g = 90, .b = 110 }, .{ .r = 240, .g = 200, .b = 110 }, .{ .r = 135, .g = 215, .b = 135 }, .{ .r = 95, .g = 175, .b = 255 }, .{ .r = 190, .g = 150, .b = 250 } } }, .{});
        try draw.writeRule(area.row(9), area.columns, .{ .title = "a titled rule", .style = muted });
    }

    /// Draws the samples, and returns where the link is.
    fn unicode(area: Region) Region.Rect {
        area.row(0).print("wide:    世界 こんにちは 한글", .{});
        area.row(2).print("emoji:   🚀 ✨ 🐙 ✅", .{});
        area.row(4).print("marks:   é ñ ü å ø", .{});
        area.row(6).print("maths:   ∑ ∫ √ ≤ ≠ → ∞", .{});
        area.row(8).print("braille: ⣀⣤⣶⣿⣷⣆⡀", fg(teal));
        const link = area.sub(.{ .row = 10 }, .{ .rows = 1, .columns = 14 });
        link.print("stdx on GitHub", .{ .foreground = blue, .underline = true, .link = link_target });
        area.row(11).print("(a link that you can click)", muted);

        return link.rect();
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
        if (isCommand(event.key, 'f')) {
            gallery.dialog = .{};
        } else if (isCommand(event.key, 'g')) {
            gallery.menu = .{ .at = .{ .row = 20, .column = 70 } };
        } else if (!gallery.filter.list.handle(event.key, gallery.filter.count) and gallery.query.handle(event.key)) {
            gallery.filter.update(&fruit, gallery.query.text());
        }
    }

    // Events.

    /// Returns `false` to end the program.
    fn handle(gallery: *Gallery, event: Terminal.Event) bool {
        if (event == .mouse) gallery.is_over_link = gallery.isOverLink(event.mouse.position);
        if (gallery.clicksLink(event)) return true;
        switch (gallery.selection.handle(event)) {
            .ignored => {},
            .changed => return true,
            .selected => {
                gallery.is_copying = gallery.copy_on_select;

                return true;
            },
        }
        if (event == .key and gallery.copyKey(event.key)) return true;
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
                const deselects = gallery.page == .flow and gallery.view.hasSelection();
                if (key.is(.char('q')) or (key.is(.escape) and !deselects)) return false;
                for (0..pages.len) |at| {
                    if (key.is(.char(@intCast('1' + at)))) return gallery.show(at);
                }
            }
        }
        gallery.pageEvent(event);

        return true;
    }

    /// A program that reads the mouse gets the clicks, so the terminal does not
    /// open a link itself. The gallery opens it.
    fn clicksLink(gallery: *Gallery, event: Terminal.Event) bool {
        if (gallery.page != .text or event != .mouse) return false;
        if (gallery.dialog != null or gallery.menu != null) return false;
        const mouse = event.mouse;
        if (mouse.action != .press or mouse.button != .left) return false;
        if (!gallery.isOverLink(mouse.position)) return false;
        gallery.is_link_wanted = true;

        return true;
    }

    fn isOverLink(gallery: *const Gallery, at: Terminal.Position) bool {
        const place = gallery.link_place orelse return false;

        return place.contains(.{ .x = at.column, .y = at.row });
    }

    /// Opens the clicked link in the browser.
    fn openLink(gallery: *Gallery, io: Io) void {
        if (!gallery.is_link_wanted) return;
        gallery.is_link_wanted = false;
        const level: Terminal.Toasts.Level = if (stdx.os.openWithDefaultApp(io, link_target)) .success else |_| .err;
        const text = if (level == .success) "opened in the browser" else "the browser did not open";
        _ = gallery.toasts.push(gallery.tick * step_ms, level, text, .{ .duration_ms = 2500 });
    }

    /// Handles the keys that copy the selection. Returns `true` for one of them.
    fn copyKey(gallery: *Gallery, key: Terminal.Key) bool {
        const types = gallery.page == .forms or gallery.page == .text;
        if (!types and key.is(.char('o'))) {
            gallery.copy_on_select = !gallery.copy_on_select;
            const text = if (gallery.copy_on_select) "text copies when you select it" else "press y to copy";
            _ = gallery.toasts.push(gallery.tick * step_ms, .info, text, .{ .duration_ms = 2500 });

            return true;
        }
        const wants = isCommand(key, 'y') or (!types and key.is(.char('y')));
        if (!wants or !gallery.selection.is_selected) return false;
        gallery.is_copying = true;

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
            .flow => gallery.flowEvent(event),
            .code => {
                if (event == .key) _ = gallery.diff_view.handle(event);
                _ = gallery.code.handle(event);
            },
            .forms => gallery.formEvent(event),
            .live => gallery.liveEvent(event),
            .basics => if (event == .key) {
                if (!gallery.list.handle(event.key, 6)) _ = gallery.choices.handle(event.key, &targets);
            },
            .text => gallery.textEvent(event),
            .spinners, .charts, .reports => {},
        }
    }

    fn formEvent(gallery: *Gallery, event: Terminal.Event) void {
        if (event == .key and isCommand(event.key, 't')) {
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

/// Tells if a key is Ctrl or Cmd with a letter. Most terminals keep Cmd for
/// themselves, so Ctrl is the one to show.
fn isCommand(key: Terminal.Key, letter: u8) bool {
    if (key.is(.ctrl(letter))) return true;

    return key.mods.super and key.code == .char and key.code.char == letter;
}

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
        .hover = true,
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
        gallery.openLink(init.io);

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
