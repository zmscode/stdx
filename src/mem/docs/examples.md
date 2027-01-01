# Examples of stdx.mem

Each block is a complete program. `zig build test` compiles it.

## Report the end of a failed job

A build tool keeps its running jobs. It then reports the end of a failed log.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Job = struct { name: []const u8 };
const Jobs = stdx.mem.SlotMap(Job);

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    // Give the log of the job as the first argument.
    const output = if (arguments.len > 1) arguments[1] else "build main.zig\nlink\nerror: no main\n";

    // The caller gives the memory, so the map never allocates.
    var slots: [8]Jobs.Slot = undefined;
    var jobs: Jobs = .init(&slots);
    const compile = try jobs.add(.{ .name = "compile" });

    // The job ends. The old handle finds nothing after this.
    const ended = jobs.remove(compile).?;
    std.debug.assert(jobs.get(compile) == null);

    // A size prints with the largest unit that loses no byte.
    const limit: stdx.mem.ByteSize = .kib(64);
    std.debug.print("{s} failed (log limit {f})\n", .{ ended.name, limit });
    // Show only the last two lines of its output.
    std.debug.print("{s}", .{stdx.mem.tailLines(output, 2)});
}
```

## Find a name in a config file

A tool reads a file line by line. It tells the line that sets a name.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    // The first argument is the path of a config file.
    const config = if (arguments.len > 1)
        try std.Io.Dir.cwd().readFileAlloc(init.io, arguments[1], arena, .limited(1024 * 1024))
    else
        "# settings\r\nwidth = 80\r\nid = 7\r\n";

    var iterator = stdx.mem.lines(config);
    while (iterator.next()) |line| {
        // "width" holds "id", but not as a whole word.
        if (stdx.mem.findWord(line.text, "id", std.ascii.isAlphanumeric) == null) continue;
        std.debug.print("line {d}: {s}\n", .{ line.number, line.text });
        return;
    }
    std.debug.print("no line sets id\n", .{});
}
```

## Pack records into a page

A store writes records into a page. It then saves only the part with data.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main() !void {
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
    std.debug.print("save {d} of {d} bytes: {s}\n", .{ used.len, page.len, used });
}
```
