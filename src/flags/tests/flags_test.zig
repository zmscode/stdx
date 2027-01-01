const std = @import("std");
const flags = @import("../flags.zig");
const config = @import("../../config/config.zig");
const Flag = flags.Flag;
const CommandInfo = flags.CommandInfo;
const testing = std.testing;

const Serve = struct {
    port: u16 = 8080,
    verbose: bool = false,
    log_level: enum { info, warn } = .info,
    ratio: ?f32 = null,
    header: []const []const u8 = &.{},
    version: ?std.SemanticVersion = null,
    positional: struct {
        root: []const u8,
        files: []const []const u8 = &.{},
    },

    pub const about = "Serves a directory.";
    pub const flags = .{
        .port = Flag{ .short = 'p', .help = "The port to listen on" },
        .verbose = Flag{ .short = 'v' },
        .root = Flag{ .help = "The directory" },
    };
};

const Tool = union(enum) {
    serve: Serve,
    dry_run: struct { count: i32 },
    version,

    pub const commands = .{ .serve = CommandInfo{ .help = "Serve a directory" } };
};

fn parse(comptime T: type, arena: std.mem.Allocator, argv: []const [:0]const u8) !T {
    return flags.parseSlice(T, arena, argv, .{});
}

test "parse flags, lists and positional arguments" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const args = try parse(Serve, arena.allocator(), &.{
        "-p=9000",    "--verbose",    "--log-level=warn",     "--ratio=0.5",
        "--header=a", "--header=b=c", "--version=1.2.3-rc.1", "public",
        "one",        "--",           "--two",
    });

    try testing.expectEqual(9000, args.port);
    try testing.expect(args.verbose);
    try testing.expectEqual(.warn, args.log_level);
    try testing.expectEqual(0.5, args.ratio.?);
    try testing.expectEqualStrings("b=c", args.header[1]);
    try testing.expectEqualStrings("rc.1", args.version.?.pre.?);
    try testing.expectEqualStrings("public", args.positional.root);
    try testing.expectEqualStrings("--two", args.positional.files[1]);
}

test "parse reads each spelling of a boolean" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    for ([_][:0]const u8{ "--verbose=true", "--verbose=True", "--verbose=t", "-v=1" }) |arg| {
        const args = try parse(Serve, arena.allocator(), &.{ arg, "." });
        try testing.expect(args.verbose);
    }
    for ([_][:0]const u8{ "--verbose=false", "--verbose=False", "--verbose=f", "-v=0" }) |arg| {
        const args = try parse(Serve, arena.allocator(), &.{ arg, "." });
        try testing.expect(!args.verbose);
    }
}

const Wait = struct {
    timeout: std.Io.Duration = .fromSeconds(90),
    ratio: f32 = 1,
};

test "parse reads a duration and a decimal number" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const args = try parse(Wait, arena.allocator(), &.{ "--timeout=1h30m", "--ratio=2.5" });

    try testing.expectEqual(std.Io.Duration.fromSeconds(5400), args.timeout);
    try testing.expectEqual(2.5, args.ratio);
}

test "parse refuses a bad duration and a number that is not finite" {
    try expectMessage(Wait, &.{"--timeout=30"}, "error: bad value '30' for --timeout\nhint: use a duration, such as 30s or 1h30m");
    try expectMessage(Wait, &.{"--ratio=nan"}, "error: bad value 'nan' for --ratio\nhint: use a number, such as 0.5");
    try expectMessage(Wait, &.{"--timeout"}, "error: --timeout needs a value\nhint: write --timeout=<duration>");
}

test "the help of a duration shows its default" {
    var buffer: [512]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);

    try flags.writeHelp(Wait, &writer, .{});

    try testing.expect(std.mem.find(u8, writer.buffered(), "--timeout=<duration>") != null);
    try testing.expect(std.mem.find(u8, writer.buffered(), "(default: 1m30s)") != null);
}

const Limit = struct {
    memory: @import("../../mem/mem.zig").ByteSize = .{ .bytes = 64 * 1024 * 1024 },
};

test "parse reads a byte size" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var buffer: [512]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);

    const args = try parse(Limit, arena.allocator(), &.{"--memory=1.5GiB"});
    try flags.writeHelp(Limit, &writer, .{});

    try testing.expectEqual(1536 * 1024 * 1024, args.memory.bytes);
    try testing.expect(std.mem.find(u8, writer.buffered(), "--memory=<size>") != null);
    try testing.expect(std.mem.find(u8, writer.buffered(), "(default: 64MiB)") != null);
    try expectMessage(Limit, &.{"--memory=64M"}, "error: bad value '64M' for --memory\nhint: use a size, such as 512B or 64KiB");
}

test "parse gives the defaults" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const args = try parse(Serve, arena.allocator(), &.{"."});

    try testing.expectEqual(8080, args.port);
    try testing.expect(!args.verbose);
    try testing.expectEqual(null, args.ratio);
    try testing.expectEqual(0, args.header.len);
    try testing.expectEqual(0, args.positional.files.len);
}

test "parse commands" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const dry_run = try parse(Tool, gpa, &.{ "dry-run", "--count=-3" });
    try testing.expectEqual(-3, dry_run.dry_run.count);
    try testing.expectEqual(.version, std.meta.activeTag(try parse(Tool, gpa, &.{"version"})));
}

test "parse with a different separator" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const args = try flags.parseSlice(Serve, arena.allocator(), &.{ "--port:1", "." }, .{
        .assignment_separator = ':',
    });

    try testing.expectEqual(1, args.port);
}

fn expectMessage(comptime T: type, argv: []const [:0]const u8, message: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var output: std.Io.Writer.Allocating = .init(arena.allocator());

    const result = flags.parseSlice(T, arena.allocator(), argv, .{ .output = &output.writer });

    try testing.expectError(error.InvalidArguments, result);
    try testing.expectStringStartsWith(output.written(), message);
}

test "parse refuses bad input" {
    try expectMessage(Serve, &.{}, "error: <root> is necessary\nhint: add a value for <root>");
    try expectMessage(Serve, &.{ ".", "--nope" }, "error: unknown flag '--nope'\nUse 'program --help'");
    try expectMessage(Serve, &.{ ".", "--prot=1" }, "error: unknown flag '--prot'\nhint: did you mean '--port'?");
    try expectMessage(Serve, &.{ ".", "-pv" }, "error: unknown flag '-pv'\nhint: write each short name alone, as in -p -v");
    try expectMessage(Serve, &.{ ".", "--port", "1" }, "error: --port needs a value\nhint: write --port=1\n");
    try expectMessage(Serve, &.{ ".", "--port=" }, "error: --port needs a value\nhint: write --port=<u16>");
    try expectMessage(Serve, &.{ ".", "-p=1", "--port=2" }, "error: --port occurs more than one time\nhint: keep only one --port");
    try expectMessage(Serve, &.{ ".", "--port=70000" }, "error: bad value '70000' for --port\nhint: use a whole number from 0 to 65535");
    try expectMessage(Serve, &.{ ".", "--log-level=wrn" }, "error: bad value 'wrn' for --log-level\nhint: did you mean 'warn'?");
    try expectMessage(Serve, &.{ ".", "--log-level=x" }, "error: bad value 'x' for --log-level\nhint: use one of: info, warn");
    try expectMessage(Serve, &.{ ".", "--verbose=yes" }, "error: bad value 'yes' for --verbose\nhint: use true or false");
    try expectMessage(Serve, &.{ ".", "--version=1" }, "error: bad value '1' for --version\nhint: the value is not correct");
    try expectMessage(Tool, &.{}, "error: a command is necessary\nhint: use one of: serve, dry-run, version");
    try expectMessage(Tool, &.{"sevre"}, "error: unknown command 'sevre'\nhint: did you mean 'serve'?");
    try expectMessage(Tool, &.{"dry-run"}, "error: --count is necessary\nhint: add --count=<i32>\nUse 'program dry-run --help'");
    try expectMessage(Tool, &.{ "version", "x" }, "error: unexpected argument 'x'\nUse 'program version --help'");
    try expectMessage(Tool, &.{ "dry-run", "count" }, "error: unexpected argument 'count'\nhint: did you mean '--count'?");
}

test "parse suggests only a name that is near" {
    try expectMessage(Serve, &.{ ".", "--log_level=warn" }, "error: unknown flag '--log_level'\nhint: did you mean '--log-level'?");
    try expectMessage(Serve, &.{ ".", "--rati=1" }, "error: unknown flag '--rati'\nhint: did you mean '--ratio'?");
    try expectMessage(Serve, &.{ ".", "--colour=red" }, "error: unknown flag '--colour'\nUse 'program --help'");
    try expectMessage(Serve, &.{ ".", "--" ++ @as([80]u8, @splat('p')) }, "error: unknown flag '--ppp");
}

test "parse writes the help of a command" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var output: std.Io.Writer.Allocating = .init(arena.allocator());

    const result = flags.parseSlice(Tool, arena.allocator(), &.{ "serve", "--help" }, .{
        .program = "tool",
        .output = &output.writer,
    });

    try testing.expectError(error.Help, result);
    try testing.expectEqualStrings(
        \\Usage: tool serve [flags] <root> [files...]
        \\
        \\Serves a directory.
        \\
        \\Arguments:
        \\  root                         The directory (necessary)
        \\  files
        \\
        \\Flags:
        \\  -p, --port=<u16>             The port to listen on (default: 8080)
        \\  -v, --verbose
        \\      --log-level=info|warn (default: info)
        \\      --ratio=<f32>
        \\      --header=<text>
        \\      --version=<value>
        \\  -h, --help                   Show this text
        \\
    , output.written());
}

test "writeHelp lists the commands" {
    var buffer: [256]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);

    try flags.writeHelp(Tool, &writer, .{ .program = "tool" });

    try testing.expectEqualStrings(
        \\Usage: tool <command>
        \\
        \\Commands:
        \\  serve                        Serve a directory
        \\  dry-run
        \\  version
        \\
    , writer.buffered());
}

test "fuzz parseSlice" {
    try testing.fuzz({}, fuzzParse, .{});
}

/// Any bytes, split at each zero byte, give a result or a `ParseError`.
fn fuzzParse(_: void, smith: *testing.Smith) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    var buffer: [256]u8 = undefined;
    const len = smith.slice(buffer[0 .. buffer.len - 1]);
    buffer[len] = 0;

    var argv: std.ArrayList([:0]const u8) = .empty;
    var start: usize = 0;
    for (buffer[0 .. len + 1], 0..) |byte, index| {
        if (byte != 0) continue;
        try argv.append(arena.allocator(), buffer[start..index :0]);
        start = index + 1;
    }

    _ = parse(Tool, arena.allocator(), argv.items) catch {};
}

const Site = union(enum) {
    serve: struct {
        port: u16 = 8080,
        verbose: bool = false,
        log_level: enum { info, warn } = .info,

        pub const flags = .{
            .port = Flag{ .help = "The port to listen on" },
            .verbose = Flag{ .short = 'v' },
        };
    },
    remote: union(enum) { add: struct { url: []const u8 }, list },
    version,

    pub const commands = .{
        .serve = CommandInfo{ .help = "Serve a directory" },
        .version = CommandInfo{ .help = "Print the user's version" },
    };
};

/// What fish offers for a command line, or null when there is no fish.
fn fishComplete(script: []const u8, line: []const u8) !?[]u8 {
    var buffer: [8192]u8 = undefined;
    const code = try std.fmt.bufPrint(&buffer, "{s}complete -C '{s}'", .{ script, line });
    const result = std.process.run(testing.allocator, testing.io, .{
        .argv = &.{ "fish", "--no-config", "-c", code },
    }) catch |err| switch (err) {
        error.FileNotFound => return null,
        // lint:allow switch_else: every other error fails the test
        else => return err,
    };
    testing.allocator.free(result.stderr);
    return result.stdout;
}

fn expectOffers(script: []const u8, line: []const u8, wanted: []const []const u8, unwanted: []const []const u8) !void {
    const offers = try fishComplete(script, line) orelse return;
    defer testing.allocator.free(offers);

    for (wanted) |text| {
        errdefer std.log.err("'{s}' did not offer '{s}':\n{s}", .{ line, text, offers });
        try testing.expect(std.mem.find(u8, offers, text) != null);
    }
    for (unwanted) |text| {
        errdefer std.log.err("'{s}' offered '{s}':\n{s}", .{ line, text, offers });
        try testing.expect(std.mem.find(u8, offers, text) == null);
    }
}

test "fish reads the completion file" {
    var out: std.Io.Writer.Allocating = .init(testing.allocator);
    defer out.deinit();
    try flags.writeFishCompletions(Site, &out.writer, .{ .program = "stdx-site" });
    const script = out.written();

    try expectOffers(script, "stdx-site ", &.{ "serve\tServe a directory", "remote", "version\tPrint the user's version" }, &.{"add"});
    // A flag with a value ends in `=`, and fish does not offer it without.
    try expectOffers(script, "stdx-site serve --", &.{ "--port=\tThe port to listen on", "--verbose", "--log-level=", "--help" }, &.{ "--url", "--port\t" });
    try expectOffers(script, "stdx-site serve --log-level=", &.{ "--log-level=info", "--log-level=warn" }, &.{});
    try expectOffers(script, "stdx-site remote add --url=build.z", &.{"--url=build.zig"}, &.{});
    try expectOffers(script, "stdx-site serve ", &.{}, &.{"build.zig"});
    try expectOffers(script, "stdx-site serve -", &.{"-v"}, &.{"-p\t"});
    try expectOffers(script, "stdx-site remote ", &.{ "add", "list" }, &.{ "serve", "version" });
    try expectOffers(script, "stdx-site remote add --", &.{"--url="}, &.{"--port"});
}

test "fish completions need the = separator" {
    var buffer: [64]u8 = undefined;
    var out: std.Io.Writer = .fixed(&buffer);

    try testing.expectError(
        error.UnsupportedSeparator,
        flags.writeFishCompletions(Site, &out, .{ .assignment_separator = ':' }),
    );
}

const Store = union(enum) {
    delete: struct { dry_run: bool = false },
    list: struct { verbose: bool = false, extra: bool = false, port: u16 = 80 },

    pub const commands = .{ .delete = CommandInfo{ .confirm = true } };
};

const Listing = struct {
    verbose: bool = false,
    extra: bool = false,
    port: u16 = 80,

    pub const flags = .{
        .verbose = Flag{ .short = 'v' },
        .extra = Flag{ .short = 'x' },
        .port = Flag{ .short = 'p' },
    };
};

/// Parses with settings, and with `answer` as the reply to a question.
fn parseWith(
    comptime T: type,
    arena: std.mem.Allocator,
    argv: []const [:0]const u8,
    settings: flags.Settings,
    answer: ?[]const u8,
    prompt: ?*std.Io.Writer,
) !T {
    var answers: std.Io.Reader = .fixed(answer orelse "");

    return flags.parseSlice(T, arena, argv, .{
        .settings = settings,
        .answers = if (answer == null) null else &answers,
        .prompt = prompt,
    });
}

test "a wrong name stops unless the settings say otherwise" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    try testing.expectError(error.InvalidArguments, parseWith(Store, a, &.{"lits"}, .{}, "y\n", null));
    try testing.expectError(error.InvalidArguments, parseWith(Listing, a, &.{"--prot=1"}, .{}, "y\n", null));
}

test "closest runs a safe guess and says so" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var buffer: [256]u8 = undefined;
    var prompt: std.Io.Writer = .fixed(&buffer);

    const args = try parseWith(Store, arena.allocator(), &.{ "lits", "--prot=8" }, .{ .closest = .run }, null, &prompt);

    try testing.expectEqual(8, args.list.port);
    try testing.expectEqualStrings(
        "note: 'lits' assumed to be the command 'list'\n" ++
            "note: '--prot' assumed to be the flag '--port'\n",
        prompt.buffered(),
    );
}

test "closest asks before a command that needs it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var buffer: [512]u8 = undefined;
    var prompt: std.Io.Writer = .fixed(&buffer);
    const run: flags.Settings = .{ .closest = .run };

    const args = try parseWith(Store, a, &.{"delet"}, run, "y\n", &prompt);
    try testing.expect(args == .delete);
    try testing.expectEqualStrings(
        "'delet' assumed to be the command 'delete'. Is that correct? [y/N] ",
        prompt.buffered(),
    );
    // No, no answer and no way to ask all stop.
    for ([_]?[]const u8{ "n\n", "\n", "", null }) |answer| {
        prompt.end = 0;
        try testing.expectError(error.InvalidArguments, parseWith(Store, a, &.{"delet"}, run, answer, &prompt));
    }
}

test "closest asks about each guess" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var buffer: [512]u8 = undefined;
    var prompt: std.Io.Writer = .fixed(&buffer);

    const args = try parseWith(Listing, arena.allocator(), &.{"--verbse"}, .{ .closest = .ask }, "YES\n", &prompt);

    try testing.expect(args.verbose);
}

test "short names group for flags without a value" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const grouped: flags.Settings = .{ .group_short = true };

    const args = try parseWith(Listing, a, &.{"-vx"}, grouped, null, null);
    try testing.expect(args.verbose and args.extra);

    // A flag with a value, an unknown letter and a repeat are errors.
    for ([_][:0]const u8{ "-vp", "-vz", "-vv" }) |arg| {
        try testing.expectError(error.InvalidArguments, parseWith(Listing, a, &.{arg}, grouped, null, null));
    }
    try testing.expectError(error.InvalidArguments, parseWith(Listing, a, &.{"-vx"}, .{}, null, null));
}

test "--completions=fish writes the completion file" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var output: std.Io.Writer.Allocating = .init(a);
    const options: flags.Options = .{ .program = "ls", .output = &output.writer };

    try testing.expectError(error.Help, flags.parseSlice(Listing, a, &.{"--completions=fish"}, options));
    try testing.expect(std.mem.find(u8, output.written(), "complete -c 'ls'") != null);

    try testing.expectError(error.InvalidArguments, flags.parseSlice(Listing, a, &.{"--completions=zsh"}, options));
    // A field of the same name wins.
    const Own = struct { completions: []const u8 = "" };
    const own = try flags.parseSlice(Own, a, &.{"--completions=fish"}, options);
    try testing.expectEqualStrings("fish", own.completions);
}

test "a new config file has the command line section" {
    const App = config.File(struct { command_line: flags.Settings = .{} },
        \\.{
        \\}
        \\
    );

    try App.expectTemplate(testing.allocator);
    try testing.expect(std.mem.find(u8, App.default_text, ".closest = .hint") != null);
}

test "confirm on a flag asks before a guess of it" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Wipe = struct {
        force: bool = false,

        pub const flags = .{ .force = Flag{ .confirm = true } };
    };
    var buffer: [256]u8 = undefined;
    var prompt: std.Io.Writer = .fixed(&buffer);
    const run: flags.Settings = .{ .closest = .run };

    try testing.expectError(error.InvalidArguments, parseWith(Wipe, a, &.{"--forse"}, run, "n\n", &prompt));
    const args = try parseWith(Wipe, a, &.{"--forse"}, run, "y\n", &prompt);
    try testing.expect(args.force);
}

const Listen = struct {
    bind: std.Io.net.IpAddress,
};

test "parse reads an IP address and names it in the help text" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var output: std.Io.Writer.Allocating = .init(arena.allocator());

    const args = try parse(Listen, arena.allocator(), &.{"--bind=[::1]:80"});
    try testing.expectEqual(80, args.bind.getPort());

    const options: flags.Options = .{ .program = "listen", .output = &output.writer };
    const bad = flags.parseSlice(Listen, arena.allocator(), &.{"--bind=localhost"}, options);
    try testing.expectError(error.InvalidArguments, bad);
    try testing.expect(std.mem.indexOf(u8, output.written(), "127.0.0.1:8080") != null);

    try flags.writeHelp(Listen, &output.writer, options);
    try testing.expect(std.mem.indexOf(u8, output.written(), "--bind=<address>") != null);
}

const Global = struct {
    verbose: u8 = 0,
    profile: []const u8 = "dev",
    command: union(enum) {
        serve: struct { port: u16 = 80 },
        db: union(enum) { migrate },
        version,
    },

    pub const flags = .{ .verbose = Flag{ .short = 'v', .count = true, .help = "Say more" } };
};

fn expectFailure(comptime T: type, argv: []const [:0]const u8, expected: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var output: std.Io.Writer.Allocating = .init(arena.allocator());

    const result = flags.parseSlice(T, arena.allocator(), argv, .{ .output = &output.writer });
    try testing.expectError(error.InvalidArguments, result);
    try testing.expect(std.mem.indexOf(u8, output.written(), expected) != null);
}

fn expectHelp(argv: []const [:0]const u8, start: []const u8) !void {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var output: std.Io.Writer.Allocating = .init(arena.allocator());

    const result = flags.parseSlice(Global, arena.allocator(), argv, .{ .output = &output.writer });
    try testing.expectError(error.Help, result);
    try testing.expectStringStartsWith(output.written(), start);
}

test "parse reads flags before a command" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const args = try parse(Global, arena.allocator(), &.{ "--profile=prod", "serve", "--port=9" });
    try testing.expectEqualStrings("prod", args.profile);
    try testing.expectEqual(9, args.command.serve.port);

    const nested = try parse(Global, arena.allocator(), &.{ "db", "migrate" });
    try testing.expectEqual(.migrate, std.meta.activeTag(nested.command.db));

    try expectFailure(Global, &.{"-v"}, "a command is necessary");
    try expectFailure(Global, &.{ "version", "--profile=a" }, "write --profile before the command");
    try expectFailure(Global, &.{"sreve"}, "did you mean 'serve'?");
}

test "parse uses the default command" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const Args = struct { command: union(enum) { list, clear } = .list };

    const args = try parse(Args, arena.allocator(), &.{});
    try testing.expectEqual(.list, std.meta.activeTag(args.command));
}

test "parse counts a flag" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();

    const cases = [_]struct { []const [:0]const u8, u8 }{
        .{ &.{"version"}, 0 },
        .{ &.{ "-v", "version" }, 1 },
        .{ &.{ "-vvv", "version" }, 3 },
        .{ &.{ "-vv", "--verbose", "version" }, 3 },
    };
    for (cases) |case| {
        const args = try parse(Global, arena.allocator(), case[0]);
        try testing.expectEqual(case[1], args.verbose);
    }
    try expectFailure(Global, &.{ "--verbose=2", "version" }, "--verbose takes no value");
}

test "help before a command shows its help text" {
    try expectHelp(&.{"--help"}, "Usage: program [flags] <command>\n");
    try expectHelp(&.{"help"}, "Usage: program [flags] <command>\n");
    try expectHelp(&.{ "help", "serve" }, "Usage: program serve [flags]\n");
    try expectHelp(&.{ "help", "db" }, "Usage: program db <command>\n");
    try expectHelp(&.{ "help", "db", "migrate" }, "Usage: program db migrate [flags]\n");
    try expectHelp(&.{ "db", "help", "migrate" }, "Usage: program db migrate [flags]\n");
    try expectFailure(Global, &.{ "help", "nope" }, "unknown command 'nope'");
}

test "help lists the commands and the flags before them" {
    var output: std.Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();

    try flags.writeHelp(Global, &output.writer, .{});
    for ([_][]const u8{ "Commands:", "  serve", "Flags:", "  -v, --verbose", "Say more", "--profile=<text>" }) |part| {
        try testing.expect(std.mem.indexOf(u8, output.written(), part) != null);
    }
    try testing.expect(std.mem.indexOf(u8, output.written(), "--verbose=") == null);
}

test "fish completes the flags before a command, and the commands" {
    var output: std.Io.Writer.Allocating = .init(testing.allocator);
    defer output.deinit();

    try flags.writeFishCompletions(Global, &output.writer, .{ .program = "tool" });
    for ([_][]const u8{ "-s v -l verbose", "-a serve", "--profile=", "--port=" }) |part| {
        try testing.expect(std.mem.indexOf(u8, output.written(), part) != null);
    }
}

test "help and dates as a program reads them" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const Date = @import("../../time/Date.zig");
    const Report = struct { since: Date };

    const args = try parse(Report, arena.allocator(), &.{"--since=2027-01-31"});
    try testing.expectEqual(31, args.since.day);
    try expectFailure(Report, &.{"--since=31/01/2027"}, "use a date, such as 2027-01-31");
    try expectFailure(Report, &.{}, "--since=<date>");
}
