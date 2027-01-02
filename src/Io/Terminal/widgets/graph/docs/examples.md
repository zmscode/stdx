# Examples of stdx.Io.Terminal.graph

Each block is a complete program. `zig build test` compiles it.

## Print a flowchart

The program describes the steps, and `write` lays them out and prints them. The
output has no codes that move the cursor, thus it also works in a pipe.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;
const graph = Terminal.graph;

const steps: graph.Graph = .{
    .nodes = &.{
        .{ .label = "read", .shape = .double },
        .{ .label = "valid?", .shape = .diamond },
        .{ .label = "write" },
        .{ .label = "report" },
    },
    .edges = &.{
        .{ .from = 0, .to = 1 },
        .{ .from = 1, .to = 2, .label = "yes" },
        .{ .from = 1, .to = 3, .label = "no", .line = .dashed },
    },
};

pub fn main(init: std.process.Init) !void {
    var buffer: [1024]u8 = undefined;
    const file: std.Io.File = .stdout();
    var out = file.writerStreaming(init.io, &buffer);
    const terminal: std.Io.Terminal = .{
        .writer = &out.interface,
        .mode = try Terminal.detectMode(init.io, file),
    };

    try graph.write(init.gpa, terminal, steps, .{});
    try out.interface.flush();
}
```

## Draw one frame of a view

An interactive program keeps the places and a `View`. This program draws one
frame, then gives the view the keys that a user can press.

```zig
const std = @import("std");
const stdx = @import("stdx");
const Terminal = stdx.Io.Terminal;
const graph = Terminal.graph;

const calls: graph.Graph = .{
    .nodes = &.{ .{ .label = "main" }, .{ .label = "parse" }, .{ .label = "print" } },
    .edges = &.{ .{ .from = 0, .to = 1 }, .{ .from = 0, .to = 2 } },
};

pub fn main(init: std.process.Init) !void {
    // The layout gives each node a place. The program keeps the places.
    var places: [calls.nodes.len]graph.Place = undefined;
    try graph.layout(calls, &places, .{});

    var screen: Terminal.Screen = try .init(init.gpa, .{ .rows = 20, .columns = 60 });
    defer screen.deinit(init.gpa);

    // The first draw puts the graph in the middle.
    var view: graph.View = .{ .has_controls = true };
    view.draw(screen.area(), calls, &places, .{});
    // Tab selects the first node, and Enter activates it.
    _ = view.handle(.{ .key = .{ .code = .tab } }, calls, &places);
    const action = view.handle(.{ .key = .{ .code = .enter } }, calls, &places);
    view.draw(screen.area(), calls, &places, .{});

    var buffer: [1024]u8 = undefined;
    var out = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    try screen.writeText(&out.interface);
    if (action == .activated) {
        try out.interface.print("open {s}\n", .{calls.nodes[view.selected.?].label});
    }
    try out.interface.flush();
}
```
