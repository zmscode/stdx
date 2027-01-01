//! Turns each `zig` block of each `examples.md` into a file, so that
//! `zig build test` compiles the examples of the documentation. Each block is a
//! program with a `pub fn main`.
//!
//! `build.zig` runs it with the source directory and an output directory. It
//! writes one file for each block, and `root.zig`, which imports them all.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

const bytes_max = 1024 * 1024;

pub fn main(init: std.process.Init) !void {
    const gpa = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(gpa);
    if (arguments.len != 3) return error.WrongArguments;

    var source = try Io.Dir.cwd().openDir(init.io, arguments[1], .{ .iterate = true });
    defer source.close(init.io);
    var output = try Io.Dir.cwd().createDirPathOpen(init.io, arguments[2], .{});
    defer output.close(init.io);

    var root: std.ArrayList(u8) = .empty;
    try root.appendSlice(gpa, "test {\n");
    var walker = try source.walk(gpa);
    defer walker.deinit();
    // lint:allow unbounded_loops: the walker ends at the last file.
    while (try walker.next(init.io)) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.eql(u8, entry.basename, "examples.md")) continue;
        const text = try source.readFileAlloc(init.io, entry.path, gpa, .limited(bytes_max));
        try writeBlocks(gpa, init.io, output, &root, entry.path, text);
    }
    try root.appendSlice(gpa, "}\n");
    try output.writeFile(init.io, .{ .sub_path = "root.zig", .data = root.items });
}

/// Writes each `zig` block of one file, and adds its import to `root`.
fn writeBlocks(
    /// Holds the names and the imports.
    gpa: Allocator,
    /// Writes the files.
    io: Io,
    /// The directory of the test files.
    output: Io.Dir,
    /// The text of `root.zig`.
    root: *std.ArrayList(u8),
    /// The path of the Markdown file, from the source directory.
    path: []const u8,
    /// The text of the Markdown file.
    text: []const u8,
) !void {
    var parts = std.mem.splitSequence(u8, text, "\n```zig\n");
    _ = parts.first();
    var number: usize = 1;
    // lint:allow unbounded_loops: the text has a fixed number of blocks.
    while (parts.next()) |part| : (number += 1) {
        const end = std.mem.find(u8, part, "\n```") orelse return error.OpenCodeBlock;
        // The name of a file does not have the `docs` directory of its module.
        const module = std.fs.path.dirname(std.fs.path.dirname(path) orelse "") orelse "";
        const name = try std.fmt.allocPrint(gpa, "{s}{s}{s}.{d}.zig", .{
            module,
            if (module.len == 0) "" else "/",
            std.fs.path.basename(path),
            number,
        });
        std.mem.replaceScalar(u8, name, '/', '.');
        std.mem.replaceScalar(u8, name, '\\', '.');
        const code = part[0 .. end + 1];
        if (std.mem.find(u8, code, "pub fn main(") == null) return error.ExampleWithoutMain;
        try output.writeFile(io, .{ .sub_path = name, .data = code });
        // The address of `main` makes the compiler check its body.
        try root.print(gpa, "    _ = &@import(\"{s}\").main;\n", .{name});
    }
}
