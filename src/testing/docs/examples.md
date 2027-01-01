# Examples of stdx.testing

Each block is a complete program. `zig build test` compiles it.

## Check an encoder on random inputs

A run-length encoder must give back the same bytes. `check` makes a failed
input short. `check` runs only in a test, so this program also has one.

```zig
const std = @import("std");
const stdx = @import("stdx");

/// Writes each run of equal bytes as a count and the byte.
fn encode(text: []const u8, out: []u8) []const u8 {
    var len: usize = 0;
    var i: usize = 0;
    while (i < text.len) {
        var count: u8 = 1;
        while (i + count < text.len and text[i + count] == text[i] and count < 255) count += 1;
        out[len] = count;
        out[len + 1] = text[i];
        len += 2;
        i += count;
    }
    return out[0..len];
}

fn decode(pairs: []const u8, out: []u8) []const u8 {
    var len: usize = 0;
    var i: usize = 0;
    while (i < pairs.len) : (i += 2) {
        @memset(out[len..][0..pairs[i]], pairs[i + 1]);
        len += pairs[i];
    }
    return out[0..len];
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    const text = if (arguments.len > 1) arguments[1] else "aaaabccc";

    // Each byte needs at most one pair.
    const encoded = encode(text, try arena.alloc(u8, 2 * text.len));
    const decoded = decode(encoded, try arena.alloc(u8, text.len));
    std.debug.print("{d} bytes as {d} bytes: {s}\n", .{ text.len, encoded.len, decoded });
}

fn roundTrip(_: void, gen: *stdx.testing.Gen) !void {
    // A short list is easier to read after a failure.
    var buffer: [32]u8 = undefined;
    const text = gen.slice(u8, &buffer);

    var encoded: [64]u8 = undefined;
    var decoded: [32]u8 = undefined;
    try std.testing.expectEqualSlices(u8, text, decode(encode(text, &encoded), &decoded));
}

test "round trip" {
    try stdx.testing.check({}, roundTrip, .{ .runs = 200 });
}
```

## Compare output with a snapshot file

The output of a command must not change by accident. The test compares it with
the file `help.txt`, which it makes in a temporary directory. `expectFile` runs
only in a test.

```zig
const std = @import("std");
const stdx = @import("stdx");

const help = "usage: tool <file>\n";

pub fn main(init: std.process.Init) !void {
    var out = std.Io.File.stdout().writerStreaming(init.io, &.{});
    try out.interface.writeAll(help);
}

test "the help text does not change" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "help.txt", .data = "usage: tool <file>\n" });

    try stdx.testing.expectFile(io, tmp.dir, "help.txt", help);
}
```

## Find a use of freed memory

A program runs a list with a guard. A pointer into a list that grew would then
stop the program.

```zig
const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");

pub fn main() !void {
    // GuardAllocator works on macOS and Linux only.
    if (comptime builtin.os.tag != .linux and builtin.os.tag != .macos) {
        std.debug.print("GuardAllocator needs macOS or Linux\n", .{});
    } else {
        var guard: stdx.testing.GuardAllocator = try .init(.{ .allocation_count_max = 100 });
        defer if (guard.deinit() != .ok) @panic("leak");
        const gpa = guard.allocator();

        var names: std.ArrayList([]const u8) = .empty;
        defer names.deinit(gpa);
        for (0..20) |_| try names.append(gpa, "worker");

        std.debug.print("{d} names, {d} live allocation\n", .{ names.items.len, guard.liveCount() });
    }
}
```

## Give real text to a fuzz test

`corpus` adds the length that `Smith.slice` reads, so no byte is lost. A fuzz
test is a `test` block, so this program has one too.

```zig
const std = @import("std");
const stdx = @import("stdx");

/// The key of a `key=value` line.
fn parseKey(line: []const u8) []const u8 {
    var parts = std.mem.splitScalar(u8, line, '=');
    return parts.first();
}

pub fn main(init: std.process.Init) !void {
    const arguments = try init.minimal.args.toSlice(init.arena.allocator());
    const line = if (arguments.len > 1) arguments[1] else "width=80";
    std.debug.print("key: {s}\n", .{parseKey(line)});
}

fn fuzzParseKey(_: void, smith: *std.testing.Smith) !void {
    var buffer: [64]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    try std.testing.expect(parseKey(text).len <= text.len);
}

test "parse a key" {
    try std.testing.fuzz({}, fuzzParseKey, .{ .corpus = stdx.testing.corpus(&.{ "a=1", "b=" }) });
}
```
