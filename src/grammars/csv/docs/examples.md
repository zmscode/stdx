# Examples of stdx.grammars.csv

Each block is a complete program. `zig build test` compiles it.

## Filter a table

Read each sale as a struct. Write the large sales.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Sale = struct { item: []const u8, count: u32, note: ?[]const u8 = null };

const example =
    \\item,count,note
    \\lamp,500,"red, large"
    \\desk,7,
    \\
;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    const text = if (arguments.len > 1)
        try std.Io.Dir.cwd().readFileAlloc(init.io, arguments[1], arena, .limited(16 * 1024 * 1024))
    else
        example;
    var input: std.Io.Reader = .fixed(text);
    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const out = &stdout.interface;

    // These two buffers set the limits for a row.
    var record: [4096]u8 = undefined;
    var fields: [16][]const u8 = undefined;
    var reader: stdx.grammars.csv.Reader = .init(&input, .{ .record = &record, .fields = &fields }, .{});

    var sales = try reader.records(Sale);
    const writer: stdx.grammars.csv.Writer = .{ .out = out };
    try writer.writeHeader(Sale);
    while (try sales.next()) |sale| {
        if (sale.count > 100) try writer.writeRecord(sale);
    }
    try out.flush();
}
```

## Report wrong rows and continue

A person wrote the table. Each wrong value gets its line and column.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Item = struct { name: []const u8, count: u32 };

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    const text = if (arguments.len > 1)
        try std.Io.Dir.cwd().readFileAlloc(init.io, arguments[1], arena, .limited(16 * 1024 * 1024))
    else
        "name;count\nlamp;many\ndesk;2\n";
    var input: std.Io.Reader = .fixed(text);

    var record: [4096]u8 = undefined;
    var fields: [16][]const u8 = undefined;
    var reader: stdx.grammars.csv.Reader = .init(
        &input,
        .{ .record = &record, .fields = &fields },
        .{ .delimiter = ';' },
    );

    var items = try reader.records(Item);
    var total: u64 = 0;
    while (true) {
        const item = items.next() catch |err| switch (err) {
            error.InvalidValue => {
                std.debug.print("line {d}: wrong value in {s}\n", .{ reader.line, items.column });
                continue;
            },
            else => return err,
        } orelse break;
        total += item.count;
    }
    std.debug.print("total {d}\n", .{total});
}
```

## Convert a tab file to a comma file

Rows as slices need no struct.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    const text = if (arguments.len > 1)
        try std.Io.Dir.cwd().readFileAlloc(init.io, arguments[1], arena, .limited(16 * 1024 * 1024))
    else
        "a\tb, c\n1\t2\n";
    var input: std.Io.Reader = .fixed(text);
    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const out = &stdout.interface;

    var record: [4096]u8 = undefined;
    var fields: [64][]const u8 = undefined;
    var reader: stdx.grammars.csv.Reader = .init(
        &input,
        .{ .record = &record, .fields = &fields },
        .{ .delimiter = '\t' },
    );

    const writer: stdx.grammars.csv.Writer = .{ .out = out, .line_end = .crlf };
    // Each row is valid until the next call.
    while (try reader.next()) |row| try writer.writeRow(row);
    try out.flush();
}
```

## Sum one column

`columns` keeps one array for each field, so a sum reads only the numbers.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Sale = struct { item: []const u8, price: u32 };

pub fn main(init: std.process.Init) !void {
    var input: std.Io.Reader = .fixed("item,price\napple,3\npear,4\n");
    var record: [1024]u8 = undefined;
    var fields: [16][]const u8 = undefined;
    var reader: stdx.grammars.csv.Reader = .init(&input, .{ .record = &record, .fields = &fields }, .{});

    var table = try reader.columns(Sale, init.gpa, init.arena.allocator(), .{});
    defer table.deinit(init.gpa);

    var total: u64 = 0;
    for (table.items(.price)) |price| total += price;

    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const writer: stdx.grammars.csv.Writer = .{ .out = &stdout.interface };
    try writer.writeColumns(Sale, table);
    try stdout.interface.print("total {d}\n", .{total}); // total 7
    try stdout.interface.flush();
}
```
