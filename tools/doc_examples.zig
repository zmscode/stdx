//! Turns the `zig` blocks of the documentation into files, so that
//! `zig build test` compiles them.
//!
//! - A block of an `examples.md` is a program with a `pub fn main`.
//! - A block of a `///` or `//!` comment is a fragment. It becomes the body of a
//!   function. A name that the fragment does not declare comes from, in order:
//!   1. A `// docs:context <declaration>` line of the source file.
//!   2. A public declaration of the source file.
//!   3. A value of a public type of the file, such as `cursor` for `Cursor`.
//!   4. The usual names, such as `gpa`, `io` and `writer`.
//!
//! `build.zig` runs it with the source directory, an output directory and the
//! `examples` directory. It writes a copy of the sources, one `.doc.zig` file beside each source that has
//! a block, one file for each program, and `doc_root.zig`, which imports them all.

const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Ast = std.zig.Ast;

const bytes_max = 4 * 1024 * 1024;
const fence = "```";

/// The names that many fragments use.
const usual_context = [_][]const u8{
    "var gpa: std.mem.Allocator = undefined;",
    "var allocator: std.mem.Allocator = undefined;",
    "var arena: std.mem.Allocator = undefined;",
    "var io: std.Io = undefined;",
    "var writer: *std.Io.Writer = undefined;",
    "var reader: *std.Io.Reader = undefined;",
    "var terminal: std.Io.Terminal = undefined;",
};

/// The declarations that can give a fragment its names, by name.
const Context = std.StringArrayHashMapUnmanaged([]const u8);

/// The set of the identifiers of a piece of code.
const Names = std.StringArrayHashMapUnmanaged(void);

pub fn main(init: std.process.Init) !void {
    const gpa = init.arena.allocator();
    const io = init.io;
    const arguments = try init.minimal.args.toSlice(gpa);
    if (arguments.len != 4) return error.WrongArguments;

    var source = try Io.Dir.cwd().openDir(io, arguments[1], .{ .iterate = true });
    defer source.close(io);
    var output = try Io.Dir.cwd().createDirPathOpen(io, arguments[2], .{});
    defer output.close(io);

    var root: std.ArrayList(u8) = .empty;
    try root.appendSlice(gpa, "test {\n");
    var walker = try source.walk(gpa);
    defer walker.deinit();
    // lint:allow unbounded_loops: the walker ends at the last file.
    while (try walker.next(io)) |entry| {
        if (entry.kind != .file) continue;
        const path = try gpa.dupe(u8, entry.path);
        std.mem.replaceScalar(u8, path, '\\', '/');
        const text = try source.readFileAlloc(io, path, gpa, .limited(bytes_max));
        if (std.fs.path.dirname(path)) |directory| try output.createDirPath(io, directory);
        try output.writeFile(io, .{ .sub_path = path, .data = text });

        if (std.mem.eql(u8, entry.basename, "examples.md")) {
            try writePrograms(gpa, io, output, &root, path, text);
        } else if (std.mem.endsWith(u8, path, ".zig")) {
            try writeFragments(gpa, io, output, &root, path, text);
        }
    }
    try writeDemos(gpa, io, output, &root, arguments[3]);
    try root.appendSlice(gpa, "}\n");
    try output.writeFile(io, .{ .sub_path = "doc_root.zig", .data = root.items });

    // The sources and the examples must be one module, so that a type is the same.
    const library = try source.readFileAlloc(io, "stdx.zig", gpa, .limited(bytes_max));
    const joined = try std.mem.concat(gpa, u8, &.{ library, "\ntest {\n    _ = @import(\"doc_root.zig\");\n}\n" });
    try output.writeFile(io, .{ .sub_path = "stdx.zig", .data = joined });
}

/// Copies the programs of `examples/`, and writes the examples of their comments.
fn writeDemos(
    gpa: Allocator,
    io: Io,
    output: Io.Dir,
    root: *std.ArrayList(u8),
    /// The path of the directory of the programs.
    demos_path: []const u8,
) !void {
    var demos = try Io.Dir.cwd().openDir(io, demos_path, .{ .iterate = true });
    defer demos.close(io);
    try output.createDirPath(io, "demos");
    var entries = demos.iterate();
    // lint:allow unbounded_loops: the directory has a last file.
    while (try entries.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, ".zig")) continue;
        const path = try std.fmt.allocPrint(gpa, "demos/{s}", .{entry.name});
        const text = try demos.readFileAlloc(io, entry.name, gpa, .limited(bytes_max));
        try output.writeFile(io, .{ .sub_path = path, .data = text });
        try writeFragments(gpa, io, output, root, path, text);
    }
}

/// Writes each `zig` block of one Markdown file, and adds its import to `root`.
fn writePrograms(
    /// Holds the names and the imports.
    gpa: Allocator,
    /// Writes the files.
    io: Io,
    /// The directory of the test files.
    output: Io.Dir,
    /// The text of `doc_root.zig`.
    root: *std.ArrayList(u8),
    /// The path of the Markdown file, from the source directory.
    path: []const u8,
    /// The text of the Markdown file.
    text: []const u8,
) !void {
    var parts = std.mem.splitSequence(u8, text, "\n" ++ fence ++ "zig\n");
    _ = parts.first();
    var number: usize = 1;
    // lint:allow unbounded_loops: the text has a fixed number of blocks.
    while (parts.next()) |part| : (number += 1) {
        const end = std.mem.find(u8, part, "\n" ++ fence) orelse return error.OpenCodeBlock;
        // The name of a file does not have the `docs` directory of its module.
        const module = std.fs.path.dirname(std.fs.path.dirname(path) orelse "") orelse "";
        const name = try std.fmt.allocPrint(gpa, "{s}{s}{s}.{d}.zig", .{
            module,
            if (module.len == 0) "" else "/",
            std.fs.path.basename(path),
            number,
        });
        std.mem.replaceScalar(u8, name, '/', '.');
        const code = part[0 .. end + 1];
        if (std.mem.find(u8, code, "pub fn main(") == null) return error.ExampleWithoutMain;
        try output.writeFile(io, .{ .sub_path = name, .data = code });
        // The address of `main` makes the compiler check its body.
        try root.print(gpa, "    _ = &@import(\"{s}\").main;\n", .{name});
    }
}

/// Writes the `.doc.zig` file of one source, if its comments have a `zig` block.
fn writeFragments(
    gpa: Allocator,
    io: Io,
    output: Io.Dir,
    root: *std.ArrayList(u8),
    path: []const u8,
    text: []const u8,
) !void {
    var blocks: std.ArrayList(Block) = .empty;
    var context: Context = .empty;
    for (usual_context) |line| try putDeclaration(gpa, &context, line);
    try putPublic(gpa, &context, std.fs.path.basename(path), text);

    var lines = std.mem.splitScalar(u8, text, '\n');
    var number: usize = 0;
    var block: ?Block = null;
    // lint:allow unbounded_loops: the text has a fixed number of lines.
    while (lines.next()) |line| {
        number += 1;
        const trimmed = std.mem.trimStart(u8, line, " ");
        if (std.mem.cutPrefix(u8, trimmed, "// docs:context ")) |declaration| {
            try putDeclaration(gpa, &context, declaration);
            continue;
        }
        const comment = std.mem.cutPrefix(u8, trimmed, "///") orelse
            std.mem.cutPrefix(u8, trimmed, "//!") orelse {
            if (block != null) return error.OpenCodeBlock;
            continue;
        };
        const content = std.mem.cutPrefix(u8, comment, " ") orelse comment;
        if (block) |*open| {
            if (std.mem.startsWith(u8, std.mem.trimStart(u8, content, " "), fence)) {
                try blocks.append(gpa, open.*);
                block = null;
            } else {
                try open.code.print(gpa, "{s}\n", .{content});
            }
        } else if (std.mem.eql(u8, std.mem.trim(u8, content, " "), fence ++ "zig")) {
            block = .{ .line = number };
        }
    }
    if (blocks.items.len == 0) return;

    var file: std.ArrayList(u8) = .empty;
    try file.print(gpa, "//! The examples of the comments of `{s}`.\n\n", .{path});
    try file.appendSlice(gpa, "const std = @import(\"std\");\nconst stdx = @import(\"stdx\");\n");
    for (blocks.items) |each| try writeFunction(gpa, &file, &context, each);
    try file.appendSlice(gpa, "\ntest {\n");
    for (blocks.items) |each| try file.print(gpa, "    _ = &line_{d};\n", .{each.line});
    try file.appendSlice(gpa, "}\n");

    const name = try std.mem.concat(gpa, u8, &.{ path[0 .. path.len - ".zig".len], ".doc.zig" });
    try output.writeFile(io, .{ .sub_path = name, .data = file.items });
    try root.print(gpa, "    _ = @import(\"{s}\");\n", .{name});
}

/// One `zig` block of a comment.
const Block = struct {
    /// The line of the opening fence, from 1.
    line: usize,
    code: std.ArrayList(u8) = .empty,
};

/// Writes the function that holds one fragment. Its name has the line of the block.
fn writeFunction(gpa: Allocator, file: *std.ArrayList(u8), context: *const Context, block: Block) !void {
    const code = block.code.items;
    var declared: Names = .empty;
    var used: Names = .empty;
    try scan(gpa, code, &declared, &used);

    var needed: std.ArrayList([]const u8) = .empty;
    var seen: Names = .empty;
    for (used.keys()) |name| try need(gpa, context, &declared, &seen, &needed, name);

    // A fragment such as `pub const flags = .{};` is a member of a type.
    const as_statements = try std.fmt.allocPrintSentinel(gpa, "fn f() void {{\n{s}\n}}\n", .{code}, 0);
    const statements = try Ast.parse(gpa, as_statements, .{ .mode = .zig });
    const is_members = statements.errors.len > 0;

    try file.print(gpa, "\nfn line_{d}() anyerror!void {{\n", .{block.line});
    for (needed.items) |declaration| {
        try file.print(gpa, "    {s}\n", .{declaration});
        try file.print(gpa, "    _ = &{s};\n", .{declaredName(declaration).?});
    }
    if (is_members) {
        try file.print(gpa, "    const Members = struct {{\n{s}\n    }};\n", .{code});
        for (declared.keys()) |name| {
            try file.print(gpa, "    if (@hasDecl(Members, \"{s}\")) _ = &@field(Members, \"{s}\");\n", .{ name, name });
        }
        try file.appendSlice(gpa, if (declared.count() == 0) "    _ = Members;\n}\n" else "}\n");

        return;
    }
    // The loop lets a fragment use `break` and `continue`.
    try file.appendSlice(gpa, "    var doc_turns: usize = 1;\n    while (doc_turns > 0) : (doc_turns -= 1) {\n");
    try file.appendSlice(gpa, code);
    // Uses each local of the top level, so that the compiler accepts it.
    const wrapped = try Ast.parse(gpa, as_statements, .{ .mode = .zig });
    var buffer: [2]Ast.Node.Index = undefined;
    const body = wrapped.nodeData(wrapped.rootDecls()[0]).node_and_node[1];
    for (wrapped.blockStatements(&buffer, body).?) |statement| {
        const declaration = wrapped.fullVarDecl(statement) orelse continue;
        try file.print(gpa, "        _ = &{s};\n", .{wrapped.tokenSlice(declaration.ast.mut_token + 1)});
    }
    try file.appendSlice(gpa, "    }\n}\n");
}

/// Adds the declaration of `name` to `needed`, after the declarations that it uses.
fn need(
    gpa: Allocator,
    context: *const Context,
    declared: *const Names,
    seen: *Names,
    needed: *std.ArrayList([]const u8),
    name: []const u8,
) !void {
    if (declared.contains(name) or seen.contains(name)) return;
    const declaration = context.get(name) orelse return;
    try seen.put(gpa, name, {});

    var own: Names = .empty;
    var used: Names = .empty;
    try scan(gpa, declaration, &own, &used);
    for (used.keys()) |other| try need(gpa, context, declared, seen, needed, other);
    try needed.append(gpa, declaration);
}

/// Finds the names that `code` declares, and the names that it uses.
fn scan(gpa: Allocator, code: []const u8, declared: *Names, used: *Names) !void {
    var tokenizer: std.zig.Tokenizer = .init(try gpa.dupeSentinel(u8, code, 0));
    var previous: std.zig.Token.Tag = .semicolon;
    var is_capture = false;
    // lint:allow unbounded_loops: the code has a last token.
    while (true) {
        const token = tokenizer.next();
        if (token.tag == .eof) return;
        if (token.tag == .pipe) {
            const opens = previous == .r_paren or previous == .keyword_else or
                previous == .keyword_catch or previous == .keyword_errdefer;
            is_capture = !is_capture and opens;
        }
        if (token.tag == .identifier) {
            const name = try gpa.dupe(u8, code[token.loc.start..token.loc.end]);
            // In `[]const draw.Series`, `draw` follows `const` but is not declared.
            var ahead = tokenizer;
            const follows_keyword = previous == .keyword_const or previous == .keyword_var or
                previous == .keyword_fn;
            const declares = is_capture or (follows_keyword and ahead.next().tag != .period);
            if (declares) {
                try declared.put(gpa, name, {});
            } else if (previous != .period) {
                try used.put(gpa, name, {});
            }
        }
        previous = token.tag;
    }
}

/// The name that a `const` or `var` declaration gives. Null when it is neither.
fn declaredName(declaration: []const u8) ?[]const u8 {
    var words = std.mem.tokenizeAny(u8, declaration, " :=");
    const keyword = words.next() orelse return null;
    if (!std.mem.eql(u8, keyword, "const") and !std.mem.eql(u8, keyword, "var")) return null;

    return words.next();
}

/// Adds a declaration, which replaces an earlier one with the same name.
fn putDeclaration(gpa: Allocator, context: *Context, declaration: []const u8) !void {
    const name = declaredName(declaration) orelse return error.ContextWithoutName;
    try context.put(gpa, name, declaration);
}

/// Adds the public declarations of the source file, and a value of each public type.
fn putPublic(gpa: Allocator, context: *Context, basename: []const u8, text: []const u8) !void {
    const tree = try Ast.parse(gpa, try gpa.dupeSentinel(u8, text, 0), .{ .mode = .zig });
    const stem = basename[0 .. basename.len - ".zig".len];
    // A file that is one type has fields at the top level.
    if (std.ascii.isUpper(stem[0])) {
        try putType(gpa, context, stem, try std.fmt.allocPrint(gpa, "@import(\"{s}\")", .{basename}));
    }
    for (tree.rootDecls()) |member| {
        var buffer: [1]Ast.Node.Index = undefined;
        var container_buffer: [2]Ast.Node.Index = undefined;
        var name: []const u8 = undefined;
        var is_type = false;
        if (tree.fullVarDecl(member)) |declaration| {
            if (declaration.visib_token == null) continue;
            name = tree.tokenSlice(declaration.ast.mut_token + 1);
            if (declaration.ast.init_node.unwrap()) |node| {
                is_type = tree.fullContainerDecl(&container_buffer, node) != null;
            }
        } else if (tree.fullFnProto(&buffer, member)) |proto| {
            if (proto.visib_token == null) continue;
            name = tree.tokenSlice(proto.name_token orelse continue);
        } else continue;

        const value = try std.fmt.allocPrint(gpa, "@import(\"{s}\").{s}", .{ basename, name });
        if (is_type) {
            try putType(gpa, context, name, value);
        } else {
            try putDeclaration(gpa, context, try std.fmt.allocPrint(gpa, "const {s} = {s};", .{ name, value }));
        }
    }
}

/// Adds the type `name`, and a value of it with its name in `snake_case`.
fn putType(gpa: Allocator, context: *Context, name: []const u8, value: []const u8) !void {
    try putDeclaration(gpa, context, try std.fmt.allocPrint(gpa, "const {s} = {s};", .{ name, value }));
    var snake: std.ArrayList(u8) = .empty;
    for (name, 0..) |byte, index| {
        if (std.ascii.isUpper(byte) and index > 0) try snake.append(gpa, '_');
        try snake.append(gpa, std.ascii.toLower(byte));
    }
    if (std.zig.Token.getKeyword(snake.items) != null or std.zig.isPrimitive(snake.items)) return;
    if (context.contains(snake.items)) return;
    try putDeclaration(gpa, context, try std.fmt.allocPrint(gpa, "var {s}: {s} = undefined;", .{ snake.items, name }));
}
