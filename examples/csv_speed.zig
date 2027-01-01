//! Measures `stdx.grammars.csv`, for the speed table of `benchmark.md`.
//!
//! ```bash
//! zig build csv-speed -Doptimize=ReleaseFast
//! ```

const std = @import("std");
const builtin = @import("builtin");
const stdx = @import("stdx");
const csv = stdx.grammars.csv;

/// The number of times that each case runs. The shortest time counts.
const rounds = 25;
/// The number of rows of each text.
const row_count = 100_000;
/// The buffer of the source in the case with a small buffer, in bytes.
const small_buffer_len = 64;

/// The rows of one text.
const Case = struct { label: []const u8, row: []const []const u8 };

/// The struct of the record cases.
const Sale = struct { item: []const u8, count: u32, price: f64, sold: bool };

const cases = [_]Case{
    .{ .label = "Short fields", .row = &.{ "a", "42", "x", "7", "ok", "1", "b", "9" } },
    .{ .label = "Long fields", .row = &.{
        "the quick brown fox jumps over the lazy dog and runs on to the next field",
        "a second long field with more words than a person reads in one look at it",
    } },
    .{ .label = "Quoted fields", .row = &.{ "red, large", "a \"b\" c", "two\nlines", "x,y,z" } },
    .{ .label = "One quoted field", .row = &.{ "a", "42", "x", "7", "ok", "1", "b", "red, large" } },
};

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    var buffer: [256]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buffer);
    const out = &stdout.interface;
    if (builtin.mode == .debug) try out.writeAll("A Debug build: the times mean little.\n");

    try out.print("{s:<32}{s:>12}{s:>12}{s:>10}\n", .{ "case", "bytes", "time", "MB/s" });
    for (cases) |case| {
        const text = try textOf(arena, case.row);
        try report(out, case.label, ", read", text.len, try timeRead(init.io, text, false));
        try report(out, case.label, ", write", text.len, try timeWrite(init.io, arena, case.row, text.len));
    }

    const short = try textOf(arena, cases[0].row);
    try report(out, "Small source buffer", ", read", short.len, try timeRead(init.io, short, true));

    var sales: std.ArrayList(u8) = .empty;
    try sales.appendSlice(arena, "item,count,price,sold\n");
    for (0..row_count) |index| {
        try sales.print(arena, "lamp {d},{d},{d}.5,true\n", .{ index, index % 1000, index % 90 });
    }
    try report(out, "Records", ", read", sales.items.len, try timeRecords(init.io, sales.items));
    try out.flush();
}

/// `row_count` rows, as the writer writes them.
fn textOf(arena: std.mem.Allocator, row: []const []const u8) ![]const u8 {
    var text: std.Io.Writer.Allocating = .init(arena);
    const writer: csv.Writer = .{ .out = &text.writer };
    for (0..row_count) |_| try writer.writeRow(row);

    return text.written();
}

/// Writes one line of the table.
fn report(out: *std.Io.Writer, label: []const u8, kind: []const u8, len: usize, ns: u64) !void {
    var name: [64]u8 = undefined;
    try out.print("{s:<32}{d:>12}{d:>9} us{d:>10}\n", .{
        try std.fmt.bufPrint(&name, "{s}{s}", .{ label, kind }),
        len,
        ns / 1000,
        len * 1000 / @max(ns, 1),
    });
    // Each row shows as soon as its case ends.
    try out.flush();
}

/// The shortest time to read each row of a text.
fn timeRead(io: std.Io, text: []const u8, is_small: bool) !u64 {
    var best: u64 = std.math.maxInt(u64);
    for (0..rounds) |_| {
        var fixed: std.Io.Reader = .fixed(text);
        var small_buffer: [small_buffer_len]u8 = undefined;
        var indirect: std.testing.ReaderIndirect = .init(&fixed, &small_buffer);
        const source = if (is_small) &indirect.interface else &fixed;
        var record: [4096]u8 = undefined;
        var fields: [16][]const u8 = undefined;
        var reader: csv.Reader = .init(source, .{ .record = &record, .fields = &fields }, .{});

        const start = std.Io.Clock.awake.now(io);
        while (try reader.next()) |row| std.mem.doNotOptimizeAway(row.ptr);
        best = @min(best, elapsed(io, start));
    }

    return best;
}

/// The shortest time to write `row_count` rows.
fn timeWrite(io: std.Io, arena: std.mem.Allocator, row: []const []const u8, len: usize) !u64 {
    const buffer = try arena.alloc(u8, len);
    var best: u64 = std.math.maxInt(u64);
    for (0..rounds) |_| {
        var out: std.Io.Writer = .fixed(buffer);
        const writer: csv.Writer = .{ .out = &out };

        const start = std.Io.Clock.awake.now(io);
        for (0..row_count) |_| try writer.writeRow(row);
        std.mem.doNotOptimizeAway(out.buffered().ptr);
        best = @min(best, elapsed(io, start));
    }

    return best;
}

/// The shortest time to read each row as a `Sale`.
fn timeRecords(io: std.Io, text: []const u8) !u64 {
    var best: u64 = std.math.maxInt(u64);
    for (0..rounds) |_| {
        var source: std.Io.Reader = .fixed(text);
        var record: [4096]u8 = undefined;
        var fields: [16][]const u8 = undefined;
        var reader: csv.Reader = .init(&source, .{ .record = &record, .fields = &fields }, .{});

        const start = std.Io.Clock.awake.now(io);
        var sales = try reader.records(Sale);
        while (try sales.next()) |sale| std.mem.doNotOptimizeAway(&sale);
        best = @min(best, elapsed(io, start));
    }

    return best;
}

fn elapsed(io: std.Io, start: std.Io.Timestamp) u64 {
    return @intCast(start.durationTo(std.Io.Clock.awake.now(io)).nanoseconds);
}
