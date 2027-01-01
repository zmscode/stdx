# Examples of stdx.grammars

Each block is a complete program. `zig build test` compiles it.

## Copy a table with a different delimiter

Read rows with tabs, and write them with commas.

```zig
const std = @import("std");
const stdx = @import("stdx");

const csv = stdx.grammars.csv;

pub fn main(init: std.process.Init) !void {
    var input: std.Io.Reader = .fixed("name\tnote\nlamp\tred, large\n");
    var record: [4096]u8 = undefined;
    var fields: [16][]const u8 = undefined;
    var reader: csv.Reader = .init(
        &input,
        .{ .record = &record, .fields = &fields },
        .{ .delimiter = '\t' },
    );

    var buffer: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const writer: csv.Writer = .{ .out = &stdout.interface };
    while (try reader.next()) |row| try writer.writeRow(row);
    try stdout.interface.flush();
}
```
