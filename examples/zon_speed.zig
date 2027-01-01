//! Measures `stdx.zon.parse` against `std.zon`, for the speed table of `zon.md`.
//!
//! ```bash
//! zig build zon-speed -Doptimize=ReleaseFast
//! ```

const std = @import("std");
const builtin = @import("builtin");
const zon = @import("stdx").zon;

const Config = struct {
    name: []const u8,
    port: u16,
    debug: bool,
    timeout: f64,
    tags: []const []const u8,
    owner: struct { name: []const u8, id: u64 },
};

const Record = struct { id: u64, name: []const u8, score: f64, active: bool };

/// A record of the other kinds of type.
const Shape = struct {
    colour: enum { red, green, blue },
    form: union(enum) { none, radius: f64 },
    parent: ?u32,
    size: struct { u16, u16 },
    origin: [3]i16,
};

/// The number of times that each case runs. The shortest time counts.
const rounds = 7;

/// The number of records in the large text.
const record_count = 5_000;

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
    for (records, 0..) |*record, index| {
        const name = try std.fmt.allocPrint(arena, "record {d}", .{index});
        record.* = .{ .id = index, .name = name, .score = @floatFromInt(index % 100), .active = true };
    }

    const shapes = try arena.alloc(Shape, record_count);
    for (shapes, 0..) |*shape, index| {
        const odd = index % 2 == 1;
        shape.* = .{
            .colour = if (odd) .red else .blue,
            .form = if (odd) .none else .{ .radius = 2.5 },
            .parent = if (odd) null else @intCast(index),
            .size = .{ 640, 480 },
            .origin = .{ 1, -2, 3 },
        };
    }

    try out.print("{s:<16}{s:>12}{s:>12}{s:>10}\n", .{ "text", "std.zon", "parse", "faster" });
    try one(init.io, arena, out, "Small config", Config, config, 100_000);
    try one(init.io, arena, out, "5000 records", []const Record, records, 100);
    try one(init.io, arena, out, "5000 shapes", []const Shape, shapes, 100);
    try out.flush();
}

/// Prints the times of both parsers for the text of one value.
fn one(
    io: std.Io,
    arena: std.mem.Allocator,
    out: *std.Io.Writer,
    label: []const u8,
    comptime T: type,
    value: T,
    times: usize,
) !void {
    const source = try arena.dupeSentinel(u8, try zon.stringifyAlloc(arena, value), 0);
    const std_ns = try time(io, .std, T, source, times);
    const ns = try time(io, .stdx, T, source, times);
    try out.print("{s:<16}{d:>9} ns{d:>9} ns{d:>9.1}x\n", .{
        label,
        std_ns / times,
        ns / times,
        @as(f64, @floatFromInt(std_ns)) / @as(f64, @floatFromInt(ns)),
    });
}

/// The shortest time of `times` parses. Both parsers copy the text into an arena.
fn time(
    io: std.Io,
    comptime parser: enum { std, stdx },
    comptime T: type,
    source: [:0]const u8,
    times: usize,
) !u64 {
    const gpa = std.heap.smp_allocator;
    var best: u64 = std.math.maxInt(u64);
    for (0..rounds) |_| {
        const start = std.Io.Clock.awake.now(io);
        for (0..times) |_| {
            switch (parser) {
                .std => {
                    var arena: std.heap.ArenaAllocator = .init(gpa);
                    defer arena.deinit();
                    const text = try arena.allocator().dupeSentinel(u8, source, 0);
                    var diagnostics: std.zon.parse.Diagnostics = undefined;
                    const value = try std.zon.parse.fromSlice(T, .{
                        .gpa = gpa,
                        .arena = arena.allocator(),
                        .source = text,
                        .diagnostics = &diagnostics,
                    });
                    std.mem.doNotOptimizeAway(&value);
                },
                .stdx => {
                    const parsed = try zon.parse(T, gpa, source, .{});
                    defer parsed.deinit();
                    std.mem.doNotOptimizeAway(&parsed.value);
                },
            }
        }
        const elapsed = start.durationTo(std.Io.Clock.awake.now(io)).nanoseconds;
        best = @min(best, @as(u64, @intCast(elapsed)));
    }

    return best;
}
