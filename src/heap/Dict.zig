//! A dictionary of strings that keeps its own copies and the order of its keys.
//!
//! The overview of the module is in `docs/heap.md`, beside this file.
//!
//! ```zig
//! var dict: stdx.heap.Dict = .init(gpa);
//! defer dict.deinit();
//!
//! try dict.put("port", "8080");
//! const port = try dict.getAs(u16, "port") orelse 80;
//! ```

const std = @import("std");
const assert = std.debug.assert;
const Allocator = std.mem.Allocator;
const fmt = @import("../fmt/fmt.zig");

// docs:context var enableDebug: *const fn () void = undefined;

/// The dictionary, which is this file.
const Dict = @This();

/// One key and its value, for `putAll`.
///
/// ```zig
/// const pair: stdx.heap.Dict.Pair = .{ "host", "::1" };
/// try dict.putAll(&.{pair});
/// ```
pub const Pair = struct {
    /// The key, at index 0 of a tuple.
    []const u8,
    /// The value, at index 1 of a tuple.
    []const u8,
};

/// Why `getAs` cannot give a value.
///
/// ```zig
/// const port = dict.getAs(u16, "port") catch |err| switch (err) {
///     error.InvalidCharacter, error.Overflow => return error.BadPort,
/// };
/// ```
pub const GetError = error{
    /// The text is not a value of the type.
    InvalidCharacter,
    /// The number is too large for the type.
    Overflow,
};

/// The copies of the keys and values. Its child allocator also holds the table.
strings: std.heap.ArenaAllocator,
/// The keys and values, in the order of the first `put` of each key.
table: std.array_hash_map.String([]const u8),

/// An empty dictionary. It does not allocate.
///
/// Do not copy a dictionary after a `put`, because the two copies share memory.
/// It is not thread-safe.
///
/// ```zig
/// var dict: stdx.heap.Dict = .init(gpa);
/// defer dict.deinit();
/// ```
pub fn init(
    /// Gives all memory of the dictionary.
    gpa: Allocator,
) Dict {
    return .{ .strings = .init(gpa), .table = .empty };
}

/// Frees the table and every string that the dictionary gave out.
///
/// ```zig
/// defer dict.deinit();
/// ```
pub fn deinit(
    /// The dictionary.
    dict: *Dict,
) void {
    dict.table.deinit(dict.strings.child_allocator);
    dict.strings.deinit();
    dict.* = undefined;
}

/// Sets the value of `key`. A new key goes to the end of the order, and a key
/// that exists keeps its place.
///
/// `key` and `value` are copied. They can be slices that this dictionary gave.
///
/// The dictionary frees no old value before `clear` or `deinit`. Thus a slice
/// from `get` stays valid, and many changes of a value use more and more memory.
///
/// ```zig
/// try dict.put("port", "8080");
/// ```
///
/// Errors:
/// - `error.OutOfMemory`: the entries of the dictionary do not change.
pub fn put(
    /// The dictionary.
    dict: *Dict,
    /// The name of the value. All bytes and the empty string are permitted.
    key: []const u8,
    /// The text to keep.
    value: []const u8,
) Allocator.Error!void {
    const arena = dict.strings.allocator();
    const value_copy = try arena.dupe(u8, value);

    if (dict.table.getPtr(key)) |existing| {
        existing.* = value_copy;
        return;
    }

    const key_copy = try arena.dupe(u8, key);
    try dict.table.put(dict.strings.child_allocator, key_copy, value_copy);
}

/// Calls `put` for each pair, in order.
///
/// ```zig
/// try dict.putAll(&.{ .{ "host", "::1" }, .{ "port", "8080" } });
/// ```
///
/// Errors:
/// - `error.OutOfMemory`: the pairs before the failure stay in the dictionary.
pub fn putAll(
    /// The dictionary.
    dict: *Dict,
    /// The keys and values. The last value of a key that repeats wins.
    pairs: []const Pair,
) Allocator.Error!void {
    for (pairs) |pair| try dict.put(pair[0], pair[1]);
}

/// The value of `key`, or null when the key is not there.
///
/// The slice stays valid until `clear` or `deinit`, also after `put` or
/// `remove` of the same key.
///
/// ```zig
/// const host = dict.get("host") orelse "localhost";
/// ```
pub fn get(
    /// The dictionary.
    dict: *const Dict,
    /// The name of the value. Upper and lower case are different.
    key: []const u8,
) ?[]const u8 {
    return dict.table.get(key);
}

/// The value of `key` as a `T`, or null when the key is not there.
///
/// `T` is an integer, a float, `bool` or an enum, and a different type does not
/// compile. `stdx.fmt` has the rules for
/// numbers and booleans. An enum value is the exact name of a tag.
///
/// ```zig
/// const port = try dict.getAs(u16, "port") orelse 80;
/// ```
///
/// Errors:
/// - `error.InvalidCharacter`: the value is not a `T`.
/// - `error.Overflow`: the number is too large for `T`.
pub fn getAs(
    /// The dictionary.
    dict: *const Dict,
    /// The type of the result.
    comptime T: type,
    /// The name of the value.
    key: []const u8,
) GetError!?T {
    const text = dict.get(key) orelse return null;

    return switch (@typeInfo(T)) {
        .int => try fmt.parseDecimal(T, text),
        .float => try fmt.parseFloat(T, text),
        .bool => try fmt.parseBool(text, .{}),
        .@"enum" => std.meta.stringToEnum(T, text) orelse error.InvalidCharacter,
        // lint:allow switch_else: `T` is any type, and the others do not compile
        else => @compileError("Dict.getAs cannot read " ++ @typeName(T)),
    };
}

/// Whether `key` is in the dictionary.
///
/// ```zig
/// if (dict.has("debug")) enableDebug();
/// ```
pub fn has(
    /// The dictionary.
    dict: *const Dict,
    /// The name of the value.
    key: []const u8,
) bool {
    return dict.table.contains(key);
}

/// Removes `key` and keeps the order of the other keys. It returns false when
/// the key was not there. The time grows with the number of keys.
///
/// ```zig
/// _ = dict.remove("debug");
/// ```
pub fn remove(
    /// The dictionary.
    dict: *Dict,
    /// The name of the value.
    key: []const u8,
) bool {
    return dict.table.orderedRemove(key);
}

/// Removes every key and keeps the memory for new entries.
///
/// Each slice that the dictionary gave out is invalid after this.
///
/// ```zig
/// dict.clear();
/// ```
pub fn clear(
    /// The dictionary.
    dict: *Dict,
) void {
    dict.table.clearRetainingCapacity();
    // A false result means that the arena frees more than it must.
    _ = dict.strings.reset(.retain_capacity);
}

/// The number of keys.
///
/// ```zig
/// const settings_count = dict.count();
/// ```
pub fn count(
    /// The dictionary.
    dict: *const Dict,
) usize {
    return dict.table.count();
}

/// The keys, in order. `values` has the value of each key at the same index.
///
/// The list is invalid after `put`, `remove` or `clear`. Each string in it
/// stays valid until `clear` or `deinit`.
///
/// ```zig
/// for (dict.keys(), dict.values()) |key, value| try writer.print("{s}={s}\n", .{ key, value });
/// ```
pub fn keys(
    /// The dictionary.
    dict: *const Dict,
) []const []const u8 {
    return dict.table.keys();
}

/// The values, in the order of `keys`. The list is invalid after `put`,
/// `remove` or `clear`.
///
/// ```zig
/// const first = if (dict.count() > 0) dict.values()[0] else "";
/// ```
pub fn values(
    /// The dictionary.
    dict: *const Dict,
) []const []const u8 {
    assert(dict.table.keys().len == dict.table.values().len);
    return dict.table.values();
}
