# Examples of stdx.testing

Each block is a complete test. `zig build test` compiles and runs it.

## Check an encoder on random inputs

A run-length encoder must give back the same bytes. `check` makes a failed
input short.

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

The output of a command must not change by accident. This test makes its own
file in a temporary directory.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "compare output with a snapshot file" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "help.txt", .data = "usage: tool <file>\n" });

    // The code under test makes this text.
    const output = "usage: tool <file>\n";
    try stdx.testing.expectFile(io, tmp.dir, "help.txt", output);
}
```

## Find a use of freed memory

A test runs a list with a guard. A pointer into a list that grew would then stop
the program.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "run a list with a guard" {
    // GuardAllocator works on macOS and Linux only.
    const os = @import("builtin").os.tag;
    if (os != .linux and os != .macos) return error.SkipZigTest;

    var guard: stdx.testing.GuardAllocator = try .init(.{ .allocation_count_max = 100 });
    defer std.testing.expectEqual(.ok, guard.deinit()) catch @panic("leak");
    const gpa = guard.allocator();

    var names: std.ArrayList([]const u8) = .empty;
    defer names.deinit(gpa);
    for (0..20) |_| try names.append(gpa, "worker");

    try std.testing.expectEqual(20, names.items.len);
    try std.testing.expectEqual(1, guard.liveCount());
}
```

## Give real text to a fuzz test

`corpus` adds the length that `Smith.slice` reads, so no byte is lost.

```zig
const std = @import("std");
const stdx = @import("stdx");

fn parseLine(_: void, smith: *std.testing.Smith) !void {
    var buffer: [64]u8 = undefined;
    const text = buffer[0..smith.slice(&buffer)];
    var parts = std.mem.splitScalar(u8, text, '=');
    try std.testing.expect(parts.first().len <= text.len);
}

test "parse a line" {
    try std.testing.fuzz({}, parseLine, .{ .corpus = stdx.testing.corpus(&.{ "a=1", "b=" }) });
}
```
