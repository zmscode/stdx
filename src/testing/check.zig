//! Tests on random inputs that make a failed input shorter. See testing.md.
//!
//! Each decision that `Gen` makes is one integer, a choice. The list of choices
//! is the run. A replay of the list repeats the run, and `shrink` edits the list.
//! Choice 0 is always the most simple value: stop, the first tag, or the number
//! nearest to zero.
//!
//! Call these from a test only: they use `std.testing.allocator`.
//!
//! Adapted from baskingspot/testingx. See THIRD_PARTY.md.

const std = @import("std");
const assert = std.debug.assert;
// lint:allow debug_print: a test helper has no other output
const print = std.debug.print;
const Io = std.Io;
const Random = std.Random;
const testing = std.testing;
const Smith = testing.Smith;
const builtin = @import("builtin");

/// The choices of one run.
const Choices = std.ArrayList(u64);

/// The most replays that `shrink` does for one failure.
pub const shrink_tries_max = 5000;

/// The options of `check`.
pub const CheckOptions = struct {
    /// The number of random inputs.
    runs: u32 = 1000,
};

/// Runs `testOne` on `options.runs` random inputs. On the first failure, it
/// prints the seed, makes the input shorter, prints the values that `Gen` gave
/// for the short input, and returns the error.
///
/// The first run uses `std.testing.random_seed`, and each next run adds 1. Thus
/// `--seed` with the printed seed repeats the failure on the first run.
///
/// `testOne` must depend only on `context` and `Gen`. A replay cannot repeat a
/// body that reads a clock or keeps state between runs. `error.SkipZigTest`
/// skips the test.
///
/// While `check` makes the input shorter, the output of each replay stays on
/// stderr. Read the lines after `check: short input:`. A panic stops the process,
/// so `check` cannot make its input shorter.
///
/// Random inputs often miss a bug that needs one exact number in a large range.
/// Write a test for each limit that you know.
///
/// `check` is also a fuzz test. After the random inputs, it runs once on an empty
/// input. With `--fuzz`, the fuzzer makes the choices.
///
/// ```
/// try stdx.testing.check({}, struct {
///     fn run(_: void, gen: *stdx.testing.Gen) !void {
///         const a = gen.value(u32);
///         try std.testing.expect(a | 1 >= a);
///     }
/// }.run, .{});
/// ```
pub fn check(
    context: anytype,
    comptime testOne: fn (@TypeOf(context), *Gen) anyerror!void, // ziglint-ignore: Z023
    options: CheckOptions,
) anyerror!void {
    if (!builtin.fuzz) try checkRandom(context, testOne, options);

    // An ordinary run makes this call too, with one empty input: that is how
    // the build system learns which tests to fuzz.
    const Wrapper = struct {
        fn run(ctx: @TypeOf(context), smith: *Smith) anyerror!void {
            var gen: Gen = .init(.{ .fuzzer = smith });
            return testOne(ctx, &gen);
        }
    };
    return testing.fuzz(context, Wrapper.run, .{});
}

fn checkRandom(
    context: anytype,
    comptime testOne: fn (@TypeOf(context), *Gen) anyerror!void, // ziglint-ignore: Z023
    options: CheckOptions,
) anyerror!void {
    var choices: Choices = .empty;
    defer choices.deinit(testing.allocator);

    // A body and a test runner can read `random_seed`.
    const first_seed = testing.random_seed;
    defer testing.random_seed = first_seed;

    for (0..options.runs) |run| {
        const seed = first_seed +% @as(u32, @intCast(run));
        testing.random_seed = seed;
        var prng: Random.DefaultPrng = .init(seed);
        choices.clearRetainingCapacity();
        var gen: Gen = .init(.{ .random = .{
            .rng = prng.random(),
            .choices = &choices,
        } });
        const err = errorOf(testOne(context, &gen)) orelse continue;
        if (err == error.SkipZigTest) return err;

        print("check: run {d} failed with error.{t} (seed: 0x{x})\n", .{ run + 1, err, seed });
        if (!try shrink(context, testOne, err, &choices)) {
            print("check: the replay did not fail: the test depends on more than Gen\n", .{});
            return err;
        }
        print("check: short input:\n", .{});
        var shown: Gen = .{ .source = .{ .replay = choices.items }, .shown = true };
        try testOne(context, &shown);
        return err;
    }
}

/// Turns an error into a value. The return trace of the first failure then ends
/// here, and only the trace of the short input shows.
fn errorOf(result: anyerror!void) ?anyerror {
    return if (result) |_| null else |err| err;
}

fn printValue(value: anytype) void {
    const T = @TypeOf(value);
    if (T == []const u8) {
        print("    \"{f}\"\n", .{std.zig.fmtString(value)});
    } else {
        print("    {any}\n", .{value});
    }
}

/// Makes the values for one run of a `check` body.
pub const Gen = struct {
    source: Source,
    /// Prints each value that `Gen` returns.
    shown: bool,

    const Source = union(enum) {
        random: struct { rng: Random, choices: *Choices },
        /// The choices that the replay did not use. After the end, each choice is 0.
        replay: []const u64,
        fuzzer: *Smith,
    };

    fn init(source: Source) Gen {
        return .{ .source = source, .shown = false };
    }

    /// Returns a value of `T`. Small values and the limits of a number are more
    /// frequent. `T` can be an integer of 64 bits or less, a float, `bool`, an
    /// enum, an optional, an array, a struct or a tagged union of these. A float
    /// can have any bit pattern, with NaN and infinity.
    ///
    /// ```
    /// const op = gen.value(union(enum) { push: u8, pop });
    /// ```
    pub noinline fn value(gen: *Gen, T: type) T {
        const result = gen.make(T, callSite(@returnAddress()));
        gen.showValue(result);
        return result;
    }

    /// Returns an integer from `at_least` to `at_most`, with both limits.
    ///
    /// ```
    /// const percent = gen.intRangeAtMost(u8, 0, 100);
    /// ```
    pub noinline fn intRangeAtMost(gen: *Gen, T: type, at_least: T, at_most: T) T {
        const result = gen.int(T, at_least, at_most, callSite(@returnAddress()));
        gen.showValue(result);
        return result;
    }

    /// Returns an index into a list of `len` items. `len` must not be 0.
    ///
    /// ```
    /// const name = names[gen.index(names.len)];
    /// ```
    pub noinline fn index(gen: *Gen, len: usize) usize {
        assert(len > 0);
        const result: usize = @intCast(gen.choose(len - 1, .even, callSite(@returnAddress())));
        gen.showValue(result);
        return result;
    }

    /// Writes random values to the start of `buffer`, and returns that part. The
    /// length is from 0 to `buffer.len`.
    ///
    /// ```
    /// var buffer: [64]u8 = undefined;
    /// const text = gen.slice(u8, &buffer);
    /// ```
    pub noinline fn slice(gen: *Gen, T: type, buffer: []T) []T {
        const site = callSite(@returnAddress());
        const target = switch (gen.source) {
            .random => |random| draw(random.rng, buffer.len),
            // lint:allow switch_else: the other sources decide in `goOn`
            else => 0,
        };
        var len: usize = 0;
        // One choice to continue, then the item. `shrink` can then delete a full
        // item. A length at the start would tie each item to it.
        while (len < buffer.len and gen.goOn(len < target, site)) : (len += 1) {
            buffer[len] = gen.make(T, site +% 1);
        }
        const result = buffer[0..len];
        if (gen.shown) printValue(@as([]const T, result));
        return result;
    }

    /// The condition of a loop with a random number of steps, 31 on average. Use
    /// it, not a random count, because `shrink` can then delete a full step.
    ///
    /// ```
    /// while (gen.more()) list.push(gen.value(u8));
    /// ```
    pub noinline fn more(gen: *Gen) bool {
        const go_on = switch (gen.source) {
            .random => |random| random.rng.uintLessThan(u8, 32) != 0,
            // lint:allow switch_else: the other sources decide in `goOn`
            else => false,
        };
        return gen.goOn(go_on, callSite(@returnAddress()));
    }

    fn make(gen: *Gen, T: type, site: u32) T {
        switch (@typeInfo(T)) {
            .void => return {},
            .bool => return gen.choose(1, .even, site) == 1,
            .int => return gen.int(T, std.math.minInt(T), std.math.maxInt(T), site),
            .float => {
                const Bits = @Int(.unsigned, @bitSizeOf(T));
                return @bitCast(gen.make(Bits, site));
            },
            .@"enum" => {
                const values = comptime std.enums.values(T);
                return values[@intCast(gen.choose(values.len - 1, .even, site))];
            },
            .optional => |optional| {
                if (gen.choose(1, .even, site) == 0) return null;
                return gen.make(optional.child, site +% 1);
            },
            .array => |array| {
                var result: T = undefined;
                for (&result) |*item| item.* = gen.make(array.child, site +% 1);
                return result;
            },
            .@"struct" => {
                var result: T = undefined;
                inline for (@typeInfo(T).@"struct".field_names, 1..) |name, offset| {
                    @field(result, name) = gen.make(@FieldType(T, name), site +% @as(u32, offset));
                }
                return result;
            },
            .@"union" => switch (gen.make(std.meta.Tag(T), site)) {
                inline else => |tag| {
                    const Payload = @FieldType(T, @tagName(tag));
                    return @unionInit(T, @tagName(tag), gen.make(Payload, site +% 1));
                },
            },
            // lint:allow switch_else: `std` can add a type, and `Gen` refuses it
            else => @compileError("Gen cannot make a " ++ @typeName(T)),
        }
    }

    /// The choices count away from the number in the range nearest to zero, one
    /// side and then the other: 0, -1, 1, -2, 2. Then they use the side that is left.
    fn int(gen: *Gen, T: type, at_least: T, at_most: T, site: u32) T {
        if (@bitSizeOf(T) > 64) @compileError("Gen makes integers up to 64 bits");
        assert(at_least <= at_most);
        const origin: i128 = std.math.clamp(0, at_least, at_most);
        const below: u64 = @intCast(origin - at_least);
        const above: u64 = @intCast(at_most - origin);
        const both = @min(below, above);

        const choice = gen.choose(below + above, .weighted, site);
        const distance = if (choice <= 2 * both) choice / 2 + choice % 2 else choice - both;
        const negative = if (choice <= 2 * both) choice % 2 == 1 else below > above;
        return @intCast(if (negative) origin - distance else origin + distance);
    }

    const Spread = enum { even, weighted };

    /// Returns one choice from 0 to `max`, with both limits.
    fn choose(gen: *Gen, max: u64, spread: Spread, site: u32) u64 {
        switch (gen.source) {
            .random => |random| {
                const choice = switch (spread) {
                    .even => random.rng.uintAtMost(u64, max),
                    .weighted => draw(random.rng, max),
                };
                return gen.record(choice);
            },
            .replay => return @min(gen.next(), max),
            .fuzzer => |smith| return smith.valueRangeAtMostWithHash(u64, 0, max, site),
        }
    }

    /// `go_on` decides a random run. The other sources make their own decision.
    fn goOn(gen: *Gen, go_on: bool, site: u32) bool {
        return switch (gen.source) {
            .random => gen.record(@intFromBool(go_on)) != 0,
            .replay => gen.next() != 0,
            .fuzzer => |smith| !smith.eosWeightedSimpleWithHash(31, 1, site),
        };
    }

    fn record(gen: *Gen, choice: u64) u64 {
        gen.source.random.choices.append(testing.allocator, choice) catch @panic("OOM");
        return choice;
    }

    fn next(gen: *Gen) u64 {
        const left = gen.source.replay;
        if (left.len == 0) return 0;
        gen.source.replay = left[1..];
        return left[0];
    }

    fn showValue(gen: *const Gen, result: anytype) void {
        if (gen.shown) printValue(result);
    }

    /// The fuzzer learns for each call site, so each site needs its own number.
    fn callSite(return_address: usize) u32 {
        return @truncate(std.hash.int(return_address));
    }
};

/// Uniform numbers seldom hit the values that break code. A quarter of the
/// results are small, and an eighth are at the upper limit.
fn draw(rng: Random, max: u64) u64 {
    return switch (rng.uintLessThan(u8, 8)) {
        0 => max -| rng.uintLessThan(u8, 2),
        1, 2 => rng.uintAtMost(u64, max >> rng.int(u6)),
        else => rng.uintAtMost(u64, max),
    };
}

/// Returns the number of choices that the run used, if it failed with `expected`.
fn replayFails(
    context: anytype,
    comptime testOne: fn (@TypeOf(context), *Gen) anyerror!void, // ziglint-ignore: Z023
    expected: anyerror,
    choices: []const u64,
) ?usize {
    var gen: Gen = .init(.{ .replay = choices });
    const err = errorOf(testOne(context, &gen)) orelse return null;
    if (err != expected) return null;

    return choices.len - gen.source.replay.len;
}

/// Edits `choices` while the run still fails with `expected`. It deletes parts of
/// the list, then lowers each choice. Returns false, and keeps the list, when the
/// run does not fail.
///
/// `check` calls it. It is public for its tests.
///
/// ```
/// const failed = try shrink({}, testOne, error.TooLong, &choices);
/// ```
pub fn shrink(
    context: anytype,
    comptime testOne: fn (@TypeOf(context), *Gen) anyerror!void, // ziglint-ignore: Z023
    expected: anyerror,
    choices: *Choices,
) std.mem.Allocator.Error!bool {
    choices.items.len = replayFails(context, testOne, expected, choices.items) orelse return false;
    const scratch = try testing.allocator.alloc(u64, choices.items.len);
    defer testing.allocator.free(scratch);

    var tries: usize = 0;
    var progress = true;
    while (progress) {
        progress = false;

        // Divide by 2 while large, then try each size. A step is a few choices,
        // and only a delete of that exact number removes it fully.
        var size = choices.items.len;
        while (size > 0) : (size = if (size > 16) size / 2 else size - 1) {
            var start: usize = 0;
            while (start + size <= choices.items.len) {
                if (tries == shrink_tries_max) return true;
                tries += 1;
                const candidate = scratch[0 .. choices.items.len - size];
                @memcpy(candidate[0..start], choices.items[0..start]);
                @memcpy(candidate[start..], choices.items[start + size ..]);
                if (replayFails(context, testOne, expected, candidate)) |used| {
                    @memcpy(choices.items[0..used], candidate[0..used]);
                    choices.items.len = used;
                    progress = true;
                } else start += 1;
            }
        }

        // Binary search for the lowest value that still fails.
        var i: usize = 0;
        while (i < choices.items.len) : (i += 1) {
            var low: u64 = 0;
            // The first guess is 0, the most simple value and often sufficient.
            var guess: u64 = 0;
            while (i < choices.items.len and low < choices.items[i]) {
                if (tries == shrink_tries_max) return true;
                tries += 1;
                const failing = choices.items[i];
                choices.items[i] = guess;
                if (replayFails(context, testOne, expected, choices.items)) |used| {
                    choices.items.len = used;
                    progress = true;
                } else {
                    choices.items[i] = failing;
                    low = guess + 1;
                }
                if (i < choices.items.len) guess = low + (choices.items[i] -| low) / 2;
            }
        }
    }

    return true;
}
