# Examples of stdx.mem

Each block is a complete test. `zig build test` compiles and runs it.

## Report the end of a failed job

A build tool keeps its running jobs. It then reports the end of a failed log.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Job = struct { name: []const u8 };
const Jobs = stdx.mem.SlotMap(Job);

test "report the end of a failed job" {
    // The caller gives the memory, so the map never allocates.
    var slots: [8]Jobs.Slot = undefined;
    var jobs: Jobs = .init(&slots);
    const compile = try jobs.add(.{ .name = "compile" });

    // The job ends. The old handle finds nothing after this.
    const ended = jobs.remove(compile).?;
    try std.testing.expectEqualStrings("compile", ended.name);
    try std.testing.expectEqual(null, jobs.get(compile));

    // Show only the last two lines of its output.
    const output = "build main.zig\nlink\nerror: no main\n";
    try std.testing.expectEqualStrings("link\nerror: no main\n", stdx.mem.tailLines(output, 2));

    // A size prints with the largest unit that loses no byte.
    const limit: stdx.mem.ByteSize = .kib(64);
    var buffer: [16]u8 = undefined;
    const text = try std.fmt.bufPrint(&buffer, "{f}", .{limit});
    try std.testing.expectEqualStrings("64KiB", text);
}
```

## Find a name in a config file

A tool reads a file line by line. It tells the line that sets a name.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "find a name in a config file" {
    const config = "# settings\r\nwidth = 80\r\nid = 7\r\n";

    var iterator = stdx.mem.lines(config);
    const found = while (iterator.next()) |line| {
        // "width" holds "id", but not as a whole word.
        if (stdx.mem.findWord(line.text, "id", std.ascii.isAlphanumeric) != null) break line;
    } else return error.NameNotFound;

    try std.testing.expectEqual(3, found.number);
    try std.testing.expectEqualStrings("id = 7", found.text);
}
```

## Pack records into a page

A store writes records into a page. It then saves only the part with data.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "pack records into a page" {
    var page: [512]u8 = undefined;
    stdx.mem.set(u8, &page, 0);

    const records: []const []const u8 = &.{ "one;", "two;", "three;" };
    var end: usize = 0;
    for (stdx.mem.head(records, 2)) |record| {
        stdx.mem.copy(u8, page[end..], record);
        end += record.len;
    }

    // Make space for a header. The two ranges overlap, so use `move`.
    stdx.mem.move(u8, page[2..], page[0..end]);
    stdx.mem.copy(u8, &page, "v1");

    const used = if (stdx.mem.findLastNonZero(&page)) |last| page[0 .. last + 1] else page[0..0];
    try std.testing.expectEqualStrings("v1one;two;", used);
}
```
