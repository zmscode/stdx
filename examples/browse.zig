//! A file browser that only reads, built with the parts of `stdx.Io.Terminal`. Run
//! it with `zig build browse`, or `zig build browse -- <folder>`.

const std = @import("std");
const stdx = @import("stdx");
const Io = std.Io;
const Terminal = stdx.Io.Terminal;

/// A panic puts the terminal back first.
pub const panic = Terminal.panic;
const draw = Terminal.draw;

/// The most bytes of a file that the preview reads.
const preview_max = 256 * 1024;

const Entry = struct {
    name: []const u8,
    is_dir: bool,

    fn before(_: void, a: Entry, b: Entry) bool {
        if (a.is_dir != b.is_dir) return a.is_dir;

        return std.ascii.lessThanIgnoreCase(a.name, b.name);
    }
};

const Focused = Terminal.Focus(enum { files, preview, filter });

const Part = enum { files, tabs, preview };

/// What the menu of a right click can do.
const Action = enum {
    open,
    up,
    edit,
    wrap,

    fn label(action: Action, app: *const App) []const u8 {
        return switch (action) {
            .open => "Open",
            .up => "Up a folder",
            .edit => "Edit",
            .wrap => if (app.is_wrapped) "Do not wrap lines" else "Wrap lines",
        };
    }
};

const App = struct {
    io: Io,
    /// Holds the names of one folder.
    arena: std.heap.ArenaAllocator,
    path_buffer: [std.fs.max_path_bytes]u8 = undefined,
    path_len: usize = 0,
    entries: []Entry = &.{},
    /// The entries that match the filter, and their names.
    matches: []usize = &.{},
    names: [][]const u8 = &.{},
    count: usize = 0,

    list: Terminal.ListState = .{},
    filter: Terminal.TextField,
    view: Terminal.TextView = .{},
    /// `false` shows long lines as they are, with a sideways scroll.
    is_wrapped: bool = true,
    tabs: Terminal.Tabs = .{},
    focus: Focused = .{},
    split: Terminal.Splitter = .{ .percent = 32, .min = 16, .rest_min = 30 },
    theme: Terminal.Theme = .dark,
    /// `true` when the user gave the colours, so the terminal does not change them.
    is_own_theme: bool = false,
    /// Open while the program asks to quit.
    dialog: ?Terminal.Dialog = null,
    /// Open after a right click.
    menu: ?Terminal.Menu = null,
    actions: []const Action = &.{},
    /// The title of the window has the name of this folder.
    title_hash: u64 = 0,
    /// What the terminal can do, for the Info tab.
    terminal_info: []const u8 = "",
    /// Set to give the terminal to the editor before the next frame.
    wants_editor: bool = false,
    /// Set to ask for the clipboard before the next frame.
    wants_paste: bool = false,
    hits: Terminal.Hits(Part) = .{},
    pointer_at: ?Terminal.Position = null,

    /// The entry that `preview` shows.
    shown: ?usize = null,
    preview: []const u8 = "",
    info: []const u8 = "",
    preview_buffer: []u8,
    info_buffer: [std.fs.max_path_bytes + 512]u8 = undefined,

    fn path(app: *const App) []const u8 {
        return app.path_buffer[0..app.path_len];
    }
};

pub fn main(init: std.process.Init) !void {
    var filter_buffer: [64]u8 = undefined;
    var app: App = .{
        .io = init.io,
        .arena = .init(init.gpa),
        .filter = .init(&filter_buffer),
        .preview_buffer = try init.arena.allocator().alloc(u8, preview_max),
    };
    defer app.arena.deinit();

    var args = try init.minimal.args.iterateAllocator(init.arena.allocator());
    _ = args.skip();
    const start = args.next() orelse ".";
    if (args.next()) |text| {
        app.theme = ownTheme(text, args.next(), args.next()) catch return;
        app.is_own_theme = true;
    }
    app.path_len = try Io.Dir.cwd().realPathFile(init.io, start, &app.path_buffer);
    try open(&app);

    const options: Terminal.Session.Options = .{
        .hover = true,
        .colour_scheme = true,
        .environ = init.environ_map,
    };
    const session = Terminal.Session.start(init.io, init.gpa, options) catch |err| switch (err) {
        error.NotATerminal => return std.log.err("the browser needs a terminal", .{}),
        else => |other| return other,
    };
    defer session.stop();

    const editor = try editorCommand(init.arena.allocator(), init.environ_map);
    app.terminal_info = try describeTerminal(init.arena.allocator(), &session.capabilities);
    var is_open = true;
    while (is_open) {
        try retitle(&app, session);
        if (app.wants_editor) try edit(&app, session, editor);
        if (app.wants_paste) {
            app.wants_paste = false;
            try session.requestClipboard();
        }
        load(&app);
        try view(&app, try session.frame());
        try session.render();
        // Take all events that wait before the next frame, so that a quick
        // wheel or drag does not run behind.
        var event = try session.next(null);
        for (0..events_max) |_| {
            is_open = try update(&app, event orelse break);
            if (!is_open or app.wants_editor) break;
            event = try session.next(.fromNanoseconds(0));
        }
    }
}

const events_max = 64;

/// The program of `VISUAL` or `EDITOR` with its arguments, and room for a path.
fn editorCommand(arena: std.mem.Allocator, environ: *const std.process.Environ.Map) ![][]const u8 {
    const value = environ.get("VISUAL") orelse environ.get("EDITOR") orelse "vi";
    var argv: std.ArrayList([]const u8) = .empty;
    var words = std.mem.tokenizeScalar(u8, value, ' ');
    while (words.next()) |word| try argv.append(arena, word);
    if (argv.items.len == 0) try argv.append(arena, "vi");
    try argv.append(arena, "");

    return argv.items;
}

/// Puts the folder in the title of the window, when it changed.
fn retitle(app: *App, session: *Terminal.Session) !void {
    const hash = std.hash.Wyhash.hash(0, app.path());
    if (hash == app.title_hash) return;
    app.title_hash = hash;
    var buffer: [Terminal.Session.title_len_max]u8 = undefined;
    const name = std.fs.path.basename(app.path());
    try session.setTitle(std.fmt.bufPrint(&buffer, "browse: {s}", .{name}) catch "browse");
}

fn describeTerminal(arena: std.mem.Allocator, can: *const Terminal.Capabilities) ![]const u8 {
    return std.fmt.allocPrint(arena,
        \\Terminal: {s}
        \\Colours: {t}
        \\Curly underlines: {s}
        \\Notifications: {t}
    , .{
        if (can.name().len > 0) can.name() else if (can.answered) "no name" else "no answer",
        can.colour_depth,
        if (can.styled_underlines) "yes" else "no",
        can.notifications,
    });
}

/// Runs the editor on the selected file, and reads the file again.
fn edit(app: *App, session: *Terminal.Session, argv: [][]const u8) !void {
    app.wants_editor = false;
    const entry = app.entries[selected(app) orelse return];
    if (entry.is_dir) return;
    const path = try std.fs.path.join(app.arena.child_allocator, &.{ app.path(), entry.name });
    defer app.arena.child_allocator.free(path);
    argv[argv.len - 1] = path;
    _ = session.runProgram(argv) catch |err| switch (err) {
        error.FileNotFound => {
            app.preview = "The editor was not found. Set VISUAL or EDITOR.";
            return;
        },
        else => |other| return other,
    };
    app.shown = null;
}

/// Makes a theme from three colours, and refuses one that is hard to read.
fn ownTheme(text: []const u8, background: ?[]const u8, accent: ?[]const u8) !Terminal.Theme {
    const palette = Terminal.Theme.Palette.parse(.{
        .text = text,
        .background = background orelse "",
        .accent = accent orelse "",
    }) catch |err| {
        std.log.err("give three colours, such as '#e0e0e0' '#101418' '#ff8800'", .{});
        return err;
    };
    const theme: Terminal.Theme = .fromPalette(palette);
    if (theme.check(4.5)) |problem| {
        std.log.err("'{s}' is hard to read: contrast {d:.1}, and 4.5 is necessary", .{ problem.part, problem.contrast });
        return error.LowContrast;
    }

    return theme;
}

/// Reads the folder at `app.path`.
fn open(app: *App) !void {
    var dir = try Io.Dir.cwd().openDir(app.io, app.path(), .{ .iterate = true });
    defer dir.close(app.io);
    // The new folder goes into its own arena. On an error the old one stays.
    var next: std.heap.ArenaAllocator = .init(app.arena.child_allocator);
    errdefer next.deinit();
    const arena = next.allocator();

    var entries: std.ArrayList(Entry) = .empty;
    if (std.fs.path.dirname(app.path()) != null) try entries.append(arena, .{ .name = "..", .is_dir = true });
    const parents = entries.items.len;
    var iterator = dir.iterate();
    while (try iterator.next(app.io)) |entry| {
        const name = try arena.dupe(u8, entry.name);
        try entries.append(arena, .{ .name = name, .is_dir = entry.kind == .directory });
    }
    std.mem.sort(Entry, entries.items[parents..], {}, Entry.before);

    const matches = try arena.alloc(usize, entries.items.len);
    const names = try arena.alloc([]const u8, entries.items.len);
    for (entries.items, names) |entry, *name| {
        name.* = if (entry.is_dir) try std.fmt.allocPrint(arena, "{s}/", .{entry.name}) else entry.name;
    }
    app.arena.deinit();
    app.arena = next;
    app.entries = entries.items;
    app.matches = matches;
    app.names = names;
    app.filter.clear();
    app.list = .{};
    app.shown = null;
    match(app);
}

/// Finds the entries that hold the text of the filter. The names move with them.
fn match(app: *App) void {
    app.count = 0;
    for (app.entries, 0..) |entry, index| {
        if (std.ascii.findIgnoreCase(entry.name, app.filter.text()) == null) continue;
        app.matches[app.count] = index;
        app.count += 1;
    }
}

fn selected(app: *const App) ?usize {
    return if (app.list.selected < app.count) app.matches[app.list.selected] else null;
}

/// Reads the selected entry, when it is not the one on the screen.
fn load(app: *App) void {
    const index = selected(app) orelse {
        app.preview = "Nothing matches the filter.";
        app.info = "";
        app.shown = null;
        return;
    };
    if (app.shown == index) return;
    app.shown = index;
    app.view = .{};
    read(app, app.entries[index]) catch |err| {
        app.preview = @errorName(err);
        app.info = "";
    };
}

fn read(app: *App, entry: Entry) !void {
    var dir = try Io.Dir.cwd().openDir(app.io, app.path(), .{});
    defer dir.close(app.io);
    const stat = try dir.statFile(app.io, entry.name, .{});
    app.info = try std.fmt.bufPrint(&app.info_buffer, "Name: {s}\nKind: {t}\nSize: {d} bytes\nFolder: {s}\n\n{s}", .{
        entry.name, stat.kind, stat.size, app.path(), app.terminal_info,
    });
    if (stat.kind != .file) {
        app.preview = if (entry.is_dir) "A folder. Press Enter to open it." else "Not a usual file.";
        return;
    }

    var file = try dir.openFile(app.io, entry.name, .{});
    defer file.close(app.io);
    const count = try file.readPositionalAll(app.io, app.preview_buffer, 0);
    const bytes = app.preview_buffer[0..count];
    if (std.mem.findScalar(u8, bytes, 0) != null) {
        app.preview = "A binary file.";
        return;
    }
    app.preview = bytes;
}

/// Opens the selected folder, or gives the preview the focus.
fn enter(app: *App) !void {
    const entry = app.entries[selected(app) orelse return];
    if (!entry.is_dir) {
        app.focus.current = .preview;
        return;
    }
    if (std.mem.eql(u8, entry.name, "..")) return up(app);
    const joined = try std.fs.path.join(app.arena.child_allocator, &.{ app.path(), entry.name });
    defer app.arena.child_allocator.free(joined);
    try change(app, joined);
}

fn up(app: *App) !void {
    const parent = std.fs.path.dirname(app.path()) orelse return;
    try change(app, parent);
}

/// Goes to another folder. When it cannot be read, the program stays.
fn change(app: *App, target: []const u8) !void {
    if (target.len > app.path_buffer.len) return;
    var old: [std.fs.max_path_bytes]u8 = undefined;
    const old_len = app.path_len;
    @memcpy(old[0..old_len], app.path());
    @memmove(app.path_buffer[0..target.len], target);
    app.path_len = target.len;
    open(app) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            @memcpy(app.path_buffer[0..old_len], old[0..old_len]);
            app.path_len = old_len;
            app.preview = "This folder cannot be read.";
        },
    };
}

/// Changes the state for an event. Returns `false` to end the program.
fn update(app: *App, event: Terminal.Event) !bool {
    if (event == .colour_scheme and !app.is_own_theme) app.theme = .of(event.colour_scheme);
    if (event == .mouse) app.pointer_at = event.mouse.position;
    if (event == .key and event.key.is(.ctrl('c'))) return false;
    // A menu or the dialog is on top, so it comes first.
    if (app.menu) |*menu| {
        switch (menu.handle(event)) {
            .chosen => |item| {
                app.menu = null;
                try act(app, app.actions[item]);
            },
            .cancelled => app.menu = null,
            .used, .ignored => {},
        }
        return true;
    }
    if (app.dialog) |*dialog| {
        switch (dialog.handle(event)) {
            .chosen => |button| if (button == 0) return false else {
                app.dialog = null;
            },
            .cancelled => app.dialog = null,
            .used, .ignored => {},
        }
        return true;
    }
    // The text of the clipboard comes later, and goes to the filter as a paste.
    if (event == .key and event.key.is(.ctrl('v'))) {
        app.focus.current = .filter;
        app.wants_paste = true;
        return true;
    }
    if (app.focus.handle(event)) return true;
    switch (event) {
        .key => |key| try onKey(app, key),
        .mouse => |mouse| try onMouse(app, mouse),
        .text => |text| if (app.focus.is(.filter)) {
            app.filter.insert(text);
            match(app);
        },
        .resize, .focus, .colour_scheme, .unknown, .wake => {},
    }

    return true;
}

fn onKey(app: *App, key: Terminal.Key) !void {
    if (key.is(.escape)) {
        app.dialog = .{ .selected = 1 };
        return;
    }
    switch (app.focus.current) {
        .filter => {
            if (key.is(.enter)) app.focus.current = .files;
            if (app.filter.handle(key)) {
                app.list.select(0, app.count);
                match(app);
                app.shown = null;
            }
        },
        .files => {
            if (app.list.handle(key, app.count)) return;
            if (key.is(.enter)) return enter(app);
            if (key.is(.backspace)) return up(app);
            if (key.is(.char('/'))) app.focus.current = .filter;
            if (key.is(.char('e'))) app.wants_editor = true;
            if (key.is(.char('q'))) app.dialog = .{ .selected = 1 };
        },
        .preview => onPreviewKey(app, key),
    }
}

fn onPreviewKey(app: *App, key: Terminal.Key) void {
    if (key.is(.char('w'))) app.is_wrapped = !app.is_wrapped;
    if (key.is(.char('q'))) app.dialog = .{ .selected = 1 };
    // Without a wrap, Left and Right move sideways, and not to the other tab.
    if (!app.is_wrapped and app.view.handle(.{ .key = key })) return;
    if (app.tabs.handle(.{ .key = key })) {
        app.view = .{};
    } else _ = app.view.handle(.{ .key = key });
}

fn onMouse(app: *App, mouse: Terminal.Mouse) !void {
    const is_right = mouse.action == .press and mouse.button == .right;
    if (!is_right and app.split.handle(mouse)) return;
    const hit = app.hits.route(mouse) orelse return;
    if (is_right) return openMenu(app, mouse, hit);
    const event: Terminal.Event = .{ .mouse = mouse };
    switch (hit.id) {
        .files => try onFiles(app, mouse, hit.cell orelse return),
        .tabs => if (app.tabs.handle(event)) {
            app.view = .{};
            app.focus.current = .preview;
        },
        .preview => {
            if (mouse.action == .press) app.focus.current = .preview;
            _ = app.view.handle(event);
        },
    }
}

fn openMenu(app: *App, mouse: Terminal.Mouse, hit: Terminal.Hits(Part).Hit) void {
    switch (hit.id) {
        .files => {
            const cell = hit.cell orelse return;
            const index = app.list.at(cell.row, app.count) orelse return;
            app.focus.current = .files;
            app.list.select(index, app.count);
            app.actions = if (app.entries[app.matches[index]].is_dir) &.{ .open, .up } else &.{ .edit, .up };
        },
        .preview => app.actions = &.{ .wrap, .edit },
        .tabs => return,
    }
    app.menu = .{ .at = mouse.position };
}

fn act(app: *App, action: Action) !void {
    switch (action) {
        .open => try enter(app),
        .up => try up(app),
        .edit => app.wants_editor = true,
        .wrap => app.is_wrapped = !app.is_wrapped,
    }
}

fn onFiles(app: *App, mouse: Terminal.Mouse, cell: Terminal.Position) !void {
    switch (mouse.action) {
        .scroll_up => app.list.select(app.list.selected -| 1, app.count),
        .scroll_down => app.list.select(app.list.selected + 1, app.count),
        .press => {
            app.focus.current = .files;
            const index = app.list.at(cell.row, app.count) orelse return;
            // A second click on a folder opens it.
            if (index == app.list.selected and app.entries[app.matches[index]].is_dir) return enter(app);
            app.list.select(index, app.count);
        },
        .release, .drag, .move => {},
    }
}

/// Draws one frame.
fn view(app: *App, area: Terminal.Region) !void {
    const header, const body, const footer = area.splitRows(.{ .{ .fixed = 1 }, .fill, .{ .fixed = 1 } });
    app.hits.clear();
    area.fill(" ", app.theme.text);
    header.print(app.path(), app.theme.header);
    const left, const right = app.split.areas(body);
    try drawFiles(app, left);
    try drawPreview(app, right);
    footer.print("tab move   enter open   backspace up   / filter   e edit   w wrap   right click menu   esc quit", app.theme.muted);
    if (app.menu) |*menu| {
        var labels: [@typeInfo(Action).@"enum".field_names.len][]const u8 = undefined;
        for (app.actions, labels[0..app.actions.len]) |action, *label| label.* = action.label(app);
        return menu.draw(area, app.theme.menu(labels[0..app.actions.len]));
    }
    if (app.dialog) |*dialog| {
        return dialog.draw(area, app.theme.dialog("Quit", "Close the browser?", &.{ "Quit", "Stay" }));
    }
    point(app, area);
}

fn drawFiles(app: *App, area: Terminal.Region) !void {
    const is_focused = app.focus.is(.files) or app.focus.is(.filter);
    try app.theme.box(area, "Files", is_focused);
    const filter, const list = area.inset(1).splitRows(.{ .{ .fixed = 2 }, .fill });
    app.filter.draw(filter, .{ .style = app.theme.text, .placeholder = "/ to filter", .focused = app.focus.is(.filter) and app.dialog == null });

    var rows = draw.listRows(list, app.count, &app.list, app.theme.list());
    while (rows.next()) |row| {
        // The name is a link to the file, which the terminal opens on a click.
        var buffer: [1024]u8 = undefined;
        var style = row.style;
        style.link = linkOf(&buffer, app.path(), app.entries[app.matches[row.index]].name);
        _ = row.line.printAt(.{ .column = 1 }, app.names[app.matches[row.index]], style);
    }
    app.hits.add(.files, list);
}

/// The `file:` URI of an entry, or `""` when it does not fit.
fn linkOf(buffer: []u8, folder: []const u8, name: []const u8) []const u8 {
    var path: [std.fs.max_path_bytes]u8 = undefined;
    const joined = std.fmt.bufPrint(&path, "{s}/{s}", .{ folder, name }) catch return "";
    var out: Io.Writer = .fixed(buffer);
    Terminal.writeFileUri(&out, joined) catch return "";

    return out.buffered();
}

fn drawPreview(app: *App, area: Terminal.Region) !void {
    try app.theme.box(area, "", app.focus.is(.preview));
    const titles, _, const text = area.inset(1).splitRows(.{ .{ .fixed = 1 }, .{ .fixed = 1 }, .fill });
    app.tabs.draw(titles, &.{ "Preview", "Info" }, app.theme.tabs());
    var options = app.theme.textView();
    options.wrap = app.is_wrapped;
    if (app.tabs.selected == 0) options.line_numbers = app.theme.muted;
    app.view.draw(text, if (app.tabs.selected == 0) app.preview else app.info, options);
    app.hits.add(.preview, area);
    app.hits.add(.tabs, titles);
}

/// Gives the pointer a shape for the thing below it.
fn point(app: *const App, area: Terminal.Region) void {
    const at = app.pointer_at orelse return;
    if (app.split.pointer(at)) |shape| {
        area.screen.pointer = shape;
        app.split.highlight(area, app.theme.border_focused);
        return;
    }
    const hit = app.hits.at(at) orelse return;
    if (hit.id == .files or hit.id == .tabs) area.screen.pointer = .pointer;
}
