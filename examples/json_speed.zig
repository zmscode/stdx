//! Measures `stdx.json` against `std.json`, for the speed table of `json.md`.
//!
//! ```bash
//! zig build json-speed -Doptimize=ReleaseFast
//! ```

const std = @import("std");
const builtin = @import("builtin");
const json = @import("stdx").json;

const Config = struct {
    name: []const u8,
    port: u16,
    debug: bool,
    timeout: f64,
    tags: []const []const u8,
    owner: struct { name: []const u8, id: u64 },
};

const Record = struct { id: u64, name: []const u8, score: f64, active: bool };

const Event = struct {
    ph: []const u8,
    name: []const u8,
    ts: f64,
    pid: u64,
    tid: u64,
    args: ?struct { file: ?[]const u8 = null, line: ?u32 = null } = null,
};

/// A record of the other kinds of type.
const Shape = struct {
    form: union(enum) { none: void, radius: f64 },
    size: struct { u16, u16 },
    code: [4]u8,
    origin: @Vector(3, i16),
};

/// The number of times that each case runs. The shortest time counts.
const rounds = 7;

/// The number of records, numbers and strings in the large texts.
const record_count = 5_000;
const string_count = 500;
const event_count = 200_000;

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const out = &stdout.interface;
    if (builtin.mode == .debug) try out.writeAll("A Debug build: the times mean little.\n");

    const config: Config = .{
        .name = "lamp",
        .port = 8080,
        .debug = false,
        .timeout = 2.5,
        .tags = &.{ "a", "b", "c" },
        .owner = .{ .name = "sam", .id = 42 },
    };
    const records = try arena.alloc(Record, record_count);
    const numbers = try arena.alloc(f64, record_count);
    for (records, numbers, 0..) |*record, *number, index| {
        const name = try std.fmt.allocPrint(arena, "record {d}", .{index});
        record.* = .{ .id = index, .name = name, .score = @floatFromInt(index % 100), .active = true };
        number.* = @as(f64, @floatFromInt(index * 7919)) + @as(f64, @floatFromInt(index % 1000)) / 1000;
    }
    const plain = try repeat(arena, "the quick brown fox jumps over the lazy dog ", 8);
    const escaped = try repeat(arena, "the quick brown fox\njumps over\tthe lazy dog ", 8);
    const long: [string_count][]const u8 = @splat(plain);
    const long_escaped: [string_count][]const u8 = @splat(escaped);
    const short_escaped = [_][]const u8{ "a\nb", "c\nd", "e\nf", "g\nh" };
    const indented: std.json.Stringify.Options = .{ .whitespace = .indent_4 };

    try out.print("{s:<24}{s:>12}{s:>12}{s:>10}\n", .{ "text", "std.json", "parse", "faster" });
    var run: Run = .{ .io = init.io, .arena = arena, .out = out };
    try run.one("Small config", Config, try run.text(config, .{}), 100_000);
    try run.one("Indented config", Config, try run.text(config, indented), 100_000);
    try run.one("5000 records", []const Record, try run.text(records, .{}), 100);
    try run.one("Indented records", []const Record, try run.text(records, indented), 100);
    try run.one("5000 numbers", []const f64, try run.text(numbers, .{}), 200);
    try run.one("Exponent numbers", []const f64, try exponents(arena), 200);
    try run.one("Long strings", []const []const u8, try run.text(long, .{}), 200);
    try run.one("Long escaped strings", []const []const u8, try run.text(long_escaped, .{}), 100);
    try run.one("Short escaped strings", []const []const u8, try run.text(short_escaped, .{}), 100_000);
    const shapes = try arena.alloc(Shape, record_count);
    for (shapes, 0..) |*shape, index| {
        shape.* = .{
            .form = if (index % 2 == 1) .none else .{ .radius = 2.5 },
            .size = .{ 640, 480 },
            .code = "ab12".*,
            .origin = .{ 1, -2, 3 },
        };
    }
    try run.one("5000 shapes", []const Shape, try run.text(shapes, .{}), 100);
    const any = std.json.Value;
    try run.one("Records of any type", any, try run.text(records, .{}), 100);
    try documents(init, out);
    try out.flush();
}

/// `count` copies of `part`.
fn repeat(arena: std.mem.Allocator, part: []const u8, count: usize) ![]const u8 {
    var result: std.ArrayList(u8) = .empty;
    for (0..count) |_| try result.appendSlice(arena, part);

    return result.items;
}

/// Numbers with an exponent, such as `1234e-3`.
fn exponents(arena: std.mem.Allocator) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.append(arena, '[');
    for (0..record_count) |index| {
        const comma = if (index == 0) "" else ",";
        try text.print(arena, "{s}{d}e-{d}", .{ comma, index * 7919 + 1, index % 20 });
    }
    try text.append(arena, ']');

    return text.items;
}

const Run = struct {
    io: std.Io,
    arena: std.mem.Allocator,
    out: *std.Io.Writer,

    fn text(run: *Run, value: anytype, options: std.json.Stringify.Options) ![]const u8 {
        return std.json.Stringify.valueAlloc(run.arena, value, options);
    }

    fn one(run: *Run, label: []const u8, comptime T: type, source: []const u8, times: usize) !void {
        const std_ns = try run.time(.std, T, source, times);
        const ns = try run.time(.stdx, T, source, times);
        try run.out.print("{s:<24}{d:>9} us{d:>9} us{d:>9.1}x\n", .{
            label,
            std_ns / 1000,
            ns / 1000,
            @as(f64, @floatFromInt(std_ns)) / @as(f64, @floatFromInt(ns)),
        });
        // Each row shows as soon as its case ends.
        try run.out.flush();
    }

    fn time(run: *Run, comptime parser: enum { std, stdx }, comptime T: type, source: []const u8, times: usize) !u64 {
        var scratch: std.heap.ArenaAllocator = .init(std.heap.smp_allocator);
        defer scratch.deinit();
        var best: u64 = std.math.maxInt(u64);
        for (0..rounds) |_| {
            const start = std.Io.Clock.awake.now(run.io);
            for (0..times) |_| {
                _ = scratch.reset(.retain_capacity);
                const value = switch (parser) {
                    .std => try std.json.parseFromSliceLeaky(T, scratch.allocator(), source, .{}),
                    .stdx => try json.parse(T, scratch.allocator(), source, .{ .dialect = .json }),
                };
                std.mem.doNotOptimizeAway(&value);
            }
            best = @min(best, elapsed(run.io, start));
        }

        return best;
    }
};

fn elapsed(io: std.Io, start: std.Io.Timestamp) u64 {
    return @intCast(start.durationTo(std.Io.Clock.awake.now(io)).nanoseconds);
}

/// Many small documents, each parsed alone.
fn documents(init: std.process.Init, out: *std.Io.Writer) !void {
    const arena = init.arena.allocator();
    const lines = try arena.alloc([]const u8, event_count);
    var prng: std.Random.DefaultPrng = .init(1);
    const random = prng.random();
    const names = [_][]const u8{ "batch", "parse", "render", "io_read", "compact_level" };
    for (lines, 0..) |*line, index| {
        line.* = try std.fmt.allocPrint(arena, "{{\"ph\":\"{s}\",\"name\":\"{s}\",\"ts\":{d}.{d:0>3}," ++
            "\"pid\":1,\"tid\":{d},\"args\":{{\"file\":\"trace.zig\",\"line\":{d}}}}}", .{
            if (index % 2 == 0) "B" else "E",
            names[random.uintLessThan(usize, names.len)],
            index / 24,
            random.uintLessThan(u32, 1000),
            9_000_000 + random.uintLessThan(u32, 999_999),
            random.uintLessThan(u32, 500),
        });
    }

    try out.print("\n{d} documents of one line each:\n", .{event_count});
    inline for (.{ "std.json", "parse", "parseBorrowed" }) |parser| {
        var scratch: std.heap.ArenaAllocator = .init(std.heap.smp_allocator);
        defer scratch.deinit();
        var best: u64 = std.math.maxInt(u64);
        for (0..rounds) |_| {
            const start = std.Io.Clock.awake.now(init.io);
            for (lines) |line| {
                _ = scratch.reset(.retain_capacity);
                const a = scratch.allocator();
                const options: json.ParseOptions = .{ .dialect = .json };
                const value = if (comptime std.mem.eql(u8, parser, "std.json"))
                    try std.json.parseFromSliceLeaky(Event, a, line, .{})
                else if (comptime std.mem.eql(u8, parser, "parse"))
                    try json.parse(Event, a, line, options)
                else
                    try json.parseBorrowed(Event, a, line, options);
                std.mem.doNotOptimizeAway(&value);
            }
            best = @min(best, elapsed(init.io, start));
        }
        try out.print("{s:<24}{d:>9} ms\n", .{ parser, best / 1_000_000 });
    }
}
