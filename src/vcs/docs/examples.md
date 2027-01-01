# Examples of stdx.vcs

Each block is a complete program. `zig build test` compiles it.

## Get the files of an older commit

List the commits, find the parent and copy its files. Give the repository, and a
new directory for the files. Without a directory, the program only lists.

```zig
const std = @import("std");
const stdx = @import("stdx");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const arguments = try init.minimal.args.toSlice(arena);
    const path = if (arguments.len > 1) arguments[1] else ".";
    var buffer: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &buffer);
    const out = &stdout.interface;

    const repository = try stdx.vcs.Repository.open(arena, init.io, path);
    for (try repository.log(arena, init.io, 5)) |commit| {
        try out.print("{s} {s}\n", .{ commit.change_id orelse commit.short_id, commit.subject });
    }

    if (arguments.len > 2) {
        const old = try repository.resolve(arena, init.io, switch (repository.kind) {
            .git => "HEAD~1",
            .jj => "@--",
        });
        try repository.copyFiles(arena, init.io, old.id, arguments[2]);
        try out.print("files of \"{s}\" are in {s}\n", .{ old.subject, arguments[2] });
    }
    try out.flush();
}
```
