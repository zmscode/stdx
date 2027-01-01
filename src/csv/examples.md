# Examples of stdx.csv

Each block is a complete test. `zig build test` compiles and runs it.

## Filter a table

Read each sale as a struct. Write the large sales.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Sale = struct { item: []const u8, count: u32, note: ?[]const u8 = null };

test "filter a table" {
    var input: std.Io.Reader = .fixed(
        \\item,count,note
        \\lamp,500,"red, large"
        \\desk,7,
        \\
    );
    var buffer: [256]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);

    // These two buffers set the limits for a row.
    var record: [4096]u8 = undefined;
    var fields: [16][]const u8 = undefined;
    var reader: stdx.csv.Reader = .init(&input, .{ .record = &record, .fields = &fields }, .{});

    var sales = try reader.records(Sale);
    const writer: stdx.csv.Writer = .{ .out = &out };
    try writer.writeHeader(Sale);
    while (try sales.next()) |sale| {
        if (sale.count > 100) try writer.writeRecord(sale);
    }

    try std.testing.expectEqualStrings("item,count,note\nlamp,500,\"red, large\"\n", out.buffered());
}
```

## Report wrong rows and continue

A person wrote the table. Each wrong value gets its line and column.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Item = struct { name: []const u8, count: u32 };

test "report wrong rows and continue" {
    var input: std.Io.Reader = .fixed("name;count\nlamp;many\ndesk;2\n");
    var record: [256]u8 = undefined;
    var fields: [8][]const u8 = undefined;
    var reader: stdx.csv.Reader = .init(
        &input,
        .{ .record = &record, .fields = &fields },
        .{ .delimiter = ';' },
    );

    var items = try reader.records(Item);
    var total: u32 = 0;
    var wrong_line: usize = 0;
    while (true) {
        const item = items.next() catch |err| switch (err) {
            error.InvalidValue => {
                try std.testing.expectEqualStrings("count", items.column);
                wrong_line = reader.line;
                continue;
            },
            else => return err,
        } orelse break;
        total += item.count;
    }
    try std.testing.expectEqual(2, wrong_line);
    try std.testing.expectEqual(2, total);
}
```

## Convert a tab file to a comma file

Rows as slices need no struct.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "convert a tab file to a comma file" {
    var input: std.Io.Reader = .fixed("a\tb, c\n1\t2\n");
    var record: [256]u8 = undefined;
    var fields: [8][]const u8 = undefined;
    var reader: stdx.csv.Reader = .init(
        &input,
        .{ .record = &record, .fields = &fields },
        .{ .delimiter = '\t' },
    );

    var buffer: [128]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);
    const writer: stdx.csv.Writer = .{ .out = &out, .line_end = .crlf };
    // Each row is valid until the next call.
    while (try reader.next()) |row| try writer.writeRow(row);

    try std.testing.expectEqualStrings("a,\"b, c\"\r\n1,2\r\n", out.buffered());
}
```
