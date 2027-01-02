//! A parser for JSON that is well formed and fits its type, which `parse` tries
//! before `std.json`.
//!
//! It accepts less than `std.json`, and gives the same value for what it
//! accepts. For each other text it returns `error.Fallback`, and `std.json` then
//! reads the text again. Thus each error and each rare form comes from `std`.

const std = @import("std");
const Allocator = std.mem.Allocator;
const scan = @import("scan.zig");
const Uuid = @import("../uuid/Uuid.zig");
const jsonc = @import("jsonc.zig");

// docs:context const fast = @import("fast.zig");
// docs:context const Item = struct { name: []const u8 };
// docs:context var buffer: []u8 = undefined;
// docs:context const text: []const u8 = "{}";

/// Why this parser stops.
pub const FastError = Allocator.Error || error{
    /// `std.json` must read the text.
    Fallback,
};

/// The number of lists that can be open in a value that the parser skips.
const skip_depth_max = 64;

/// The powers of ten that an `f64` holds with no error.
const powers = powers: {
    var result: [23]f64 = undefined;
    var power: f64 = 1;
    for (&result) |*item| {
        item.* = power;
        power *= 10;
    }
    break :powers result;
};

/// An `f64` holds each whole number of this many digits with no error.
const exact_digits_max = 15;

/// An `f64` holds each whole number up to this one with no error.
const exact_mantissa_max = 1 << std.math.floatFractionalBits(f64) + 1;

/// A number of the text.
const Number = struct {
    /// The bytes of the number.
    text: []const u8,
    /// The digits before and after the point, as one whole number. It is wrong
    /// when `digit_count` is more than 19.
    mantissa: u64 = 0,
    digit_count: usize = 0,
    fraction_count: usize = 0,
    negative: bool = false,
    exponent: bool = false,
};

/// The compile-time branches that the loops over the fields of a type can use.
const comptime_quota = 1_000_000;

/// The most lists and objects that can be open in a `std.json.Value`.
const nesting_max = 128;

/// What the parser accepts.
///
/// ```zig
/// // Accept JSONC, and write the escapes over the text itself.
/// const options: fast.Options = .{ .jsonc = true, .writable = buffer };
/// ```
pub const Options = struct {
    /// Accepts a key that a struct has no field for.
    ignore_unknown_fields: bool = false,
    /// Accepts comments, trailing commas and a byte order mark.
    jsonc: bool = false,
    /// The bytes of `text`, when the parser can change them. It then writes each
    /// string with an escape over its own place, and does not allocate it. The
    /// bytes can be changed also when the parse returns `error.Fallback`.
    writable: ?[]u8 = null,
};

/// Tells if this parser can read a `T`. A type with its own `jsonParse` is an
/// example that it cannot read, unless the type is `std.json.Value`,
/// `std.json.ArrayHashMap` or `stdx.Uuid`.
///
/// Returns `true` for those three, and for a boolean, an integer, a float, an enum, and for a pointer,
/// optional, array, vector, slice, struct, tuple or tagged union of types that it
/// can read.
///
/// ```zig
/// // A struct goes to this parser, also with a field of any JSON. A `volatile`
/// // list does not.
/// comptime std.debug.assert(fast.supports(struct { extra: std.json.Value }));
/// comptime std.debug.assert(!fast.supports([]volatile u16));
/// ```
pub fn supports(
    /// The type of the result.
    comptime T: type,
) bool {
    // A large type, such as the settings of a tool, needs more than 1000.
    @setEvalBranchQuota(comptime_quota);

    return supportsSeen(T, &.{});
}

/// Does the work of `supports` for one type. Returns `true` when the parser can
/// read it.
fn supportsSeen(
    /// The type to examine.
    comptime T: type,
    /// The types that contain this one, which the function already examines.
    comptime seen: []const type,
) bool {
    // A type that contains itself was checked at its first place.
    for (seen) |earlier| {
        if (earlier == T) return true;
    }
    const next = seen ++ .{T};
    if (T == std.json.Value or T == Uuid) return true;
    if (MapValue(T)) |Value| return supportsSeen(Value, next);

    return switch (@typeInfo(T)) {
        .bool, .int, .float => true,
        .@"enum" => !std.meta.hasFn(T, "jsonParse"),
        .optional => |optional| supportsSeen(optional.child, next),
        // `std.json` does not write the sentinel of an array.
        .array => |array| array.sentinel() == null and supportsSeen(array.child, next),
        .vector => |vector| supportsSeen(vector.child, next),
        // `std.json` cannot make a pointer with an alignment of its own.
        .pointer => |pointer| (pointer.size == .one or pointer.size == .slice) and
            pointer.attrs.@"align" == null and !pointer.attrs.@"volatile" and
            supportsSeen(pointer.child, next),
        .@"struct" => |info| (info.is_tuple or !std.meta.hasFn(T, "jsonParse")) and
            supportsFields(T, next),
        .@"union" => |info| info.tag_type != null and !std.meta.hasFn(T, "jsonParse") and
            supportsVariants(T, next),
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => false,
    };
}

/// Returns `true` when the parser can read each field of a struct, and none is
/// `comptime`.
fn supportsFields(
    /// The struct type.
    comptime T: type,
    /// The types that the function already examines.
    comptime seen: []const type,
) bool {
    const info = @typeInfo(T).@"struct";
    for (info.field_types, info.field_attrs) |Field, attributes| {
        if (attributes.@"comptime" or !supportsSeen(Field, seen)) return false;
    }

    return true;
}

/// Returns the type of one value when `T` is a `std.json.ArrayHashMap`.
fn MapValue(
    /// The type to examine.
    comptime T: type,
) ?type {
    if (@typeInfo(T) != .@"struct" or !@hasField(T, "map")) return null;
    const Map = @FieldType(T, "map");
    if (@typeInfo(Map) != .@"struct" or !@hasDecl(Map, "KV")) return null;
    const Value = @FieldType(Map.KV, "value");

    return if (T == std.json.ArrayHashMap(Value)) Value else null;
}

/// Returns `true` when the parser can read the value of each variant of a union.
fn supportsVariants(
    /// The union type.
    comptime T: type,
    /// The types that the function already examines.
    comptime seen: []const type,
) bool {
    for (@typeInfo(T).@"union".field_types) |Field| {
        if (Field != void and !supportsSeen(Field, seen)) return false;
    }

    return true;
}

/// Reads all of `text` as one value of `T`.
///
/// Returns the value. Its lists are in `arena`. Each of its strings points into
/// `text`, or is in `arena`.
///
/// Errors:
/// - `error.Fallback`: the text is wrong, or has a form that only `std.json`
///   reads.
/// - `error.OutOfMemory`: `arena` has no memory.
///
/// ```zig
/// // Try this parser first. `std.json` reads each text that it refuses.
/// const item = fast.parse(Item, arena, text, .{}) catch |err| switch (err) {
///     error.OutOfMemory => return err,
///     // Call `std.json` here.
///     error.Fallback => return,
/// };
/// std.log.info("{s}", .{item.name});
/// ```
pub fn parse(
    /// A type that `supports` accepts.
    comptime T: type,
    /// Holds the lists of the result.
    arena: Allocator,
    /// The full text. The function changes it only through `options.writable`.
    text: []const u8,
    /// What the parser accepts.
    options: Options,
) FastError!T {
    var parser: Parser = .{ .arena = arena, .text = text, .options = options };
    if (options.jsonc and std.mem.startsWith(u8, text, jsonc.byte_order_mark)) {
        parser.index = jsonc.byte_order_mark.len;
    }
    var result: T = undefined;
    try parser.value(T, &result);
    parser.space();
    if (parser.index != text.len) return error.Fallback;

    return result;
}

/// The state of one parse.
const Parser = struct {
    arena: Allocator,
    text: []const u8,
    options: Options,
    /// The next byte to read.
    index: usize = 0,
    /// The open lists and objects of a `std.json.Value`.
    depth: usize = 0,

    /// Moves past spaces, and past comments when `options.jsonc` is `true`.
    inline fn space(
        /// The parser.
        self: *Parser,
    ) void {
        // Most tokens have no space before them.
        if (self.index < self.text.len) {
            const byte = self.text[self.index];
            if (byte > ' ' and byte != '/') return;
        }
        self.spaceRun();
    }

    /// Does the work of `space` when the next byte can be a space or a comment.
    fn spaceRun(
        /// The parser.
        self: *Parser,
    ) void {
        // Each turn moves `index` forward.
        while (self.index < self.text.len) : (self.index += 1) {
            switch (self.text[self.index]) {
                ' ', '\n', '\r', '\t' => {},
                // A comment with no end stays, and `std.json` path reports it.
                '/' => if (!self.comment()) return,
                // lint:allow switch_else: each other byte is not a space.
                else => return,
            }
        }
    }

    /// Moves to the last byte of the comment that starts here.
    ///
    /// Returns `false` when no comment starts here, it has no end or
    /// `options.jsonc` is `false`.
    fn comment(
        /// The parser. `index` is at a `/`.
        self: *Parser,
    ) bool {
        if (!self.options.jsonc) return false;
        const found = jsonc.commentEnd(self.text, self.index) orelse return false;
        const end = found catch return false;
        self.index = end - 1;

        return true;
    }

    /// Takes the comma after an item. Returns `false` when the list or object has
    /// no more items.
    inline fn another(
        /// The parser.
        self: *Parser,
        /// The byte that closes the list, `]` or `}`.
        close: u8,
    ) bool {
        if (!self.take(',')) return false;
        if (!self.options.jsonc) return true;
        self.space();

        return self.index >= self.text.len or self.text[self.index] != close;
    }

    /// Takes `byte` when it is next, after spaces.
    ///
    /// Returns `true` when it took the byte.
    inline fn take(
        /// The parser.
        self: *Parser,
        /// The byte to take.
        byte: u8,
    ) bool {
        self.space();
        if (self.index >= self.text.len or self.text[self.index] != byte) return false;
        self.index += 1;

        return true;
    }

    /// Takes `byte`, which must be next after spaces.
    ///
    /// Returns `error.Fallback` when another byte or no byte is there.
    inline fn expect(
        /// The parser.
        self: *Parser,
        /// The byte to take.
        byte: u8,
    ) FastError!void {
        if (!self.take(byte)) return error.Fallback;
    }

    /// Takes `expected` when it is next, after spaces.
    ///
    /// Returns `true` when it took the bytes.
    inline fn word(
        /// The parser.
        self: *Parser,
        /// The bytes to take. It must not be empty.
        comptime expected: []const u8,
    ) bool {
        self.space();
        if (self.text.len - self.index < expected.len) return false;
        // One compare of integers, not a call that compares two slices.
        const Int = @Int(.unsigned, expected.len * 8);
        const found: Int = @bitCast(self.text[self.index..][0..expected.len].*);
        if (found != @as(Int, @bitCast(expected[0..expected.len].*))) return false;
        self.index += expected.len;

        return true;
    }

    /// Reads one value.
    ///
    /// Errors: as for `parse`.
    fn value(
        /// The parser.
        self: *Parser,
        /// The type of the value, which `supports` accepts.
        comptime T: type,
        /// Gets the value.
        out: *T,
    ) FastError!void {
        // These have their own `jsonParse`, which this parser copies.
        if (T == Uuid) {
            // Its `jsonParse` also takes a list of bytes, which `std.json` reads.
            const found = try self.string(true);
            out.* = Uuid.parse(found) catch return error.Fallback;
            return;
        }
        if (T == std.json.Value) {
            out.* = try self.dynamic();
            return;
        }
        if (comptime MapValue(T)) |Value| return self.map(Value, &out.map);
        switch (@typeInfo(T)) {
            .bool => {
                if (self.word("true")) {
                    out.* = true;
                } else if (self.word("false")) {
                    out.* = false;
                } else return error.Fallback;
            },
            .int => out.* = try self.integer(T),
            .float => out.* = try self.float(T),
            .@"enum" => out.* = std.meta.stringToEnum(T, try self.string(true)) orelse return error.Fallback,
            .optional => |optional| {
                if (self.word("null")) {
                    out.* = null;
                    return;
                }
                var child: optional.child = undefined;
                try self.value(optional.child, &child);
                out.* = child;
            },
            .array => |info| if (info.child == u8 and self.peek('"')) {
                const found = try self.string(true);
                if (found.len != info.len) return error.Fallback;
                out.* = found[0..info.len].*;
            } else {
                out.* = try self.array(T);
            },
            .vector => |vector| out.* = try self.array([vector.len]vector.child),
            .pointer => try self.reference(T, out),
            .@"struct" => |info| if (info.is_tuple) {
                try self.tuple(T, out);
            } else {
                try self.object(T, out);
            },
            .@"union" => try self.variant(T, out),
            // lint:allow switch_else: `supports` refuses each other type.
            else => comptime unreachable,
        }
    }

    /// Reads a pointer to one item, a string or a list.
    ///
    /// Errors: as for `parse`.
    fn reference(
        /// The parser.
        self: *Parser,
        /// The pointer or slice type.
        comptime T: type,
        /// Gets the value.
        out: *T,
    ) FastError!void {
        const info = @typeInfo(T).pointer;
        if (info.size == .one) {
            const item = try self.arena.create(info.child);
            try self.value(info.child, item);
            out.* = item;
        } else if (info.child != u8 or self.peek('[')) {
            out.* = try self.slice(T);
        } else {
            const found = try self.string(true);
            if (info.sentinel()) |sentinel| {
                out.* = try self.arena.dupeSentinel(u8, found, sentinel);
            } else {
                out.* = if (info.attrs.@"const") found else try self.arena.dupe(u8, found);
            }
        }
    }

    /// Reads a tuple, which has each of its items.
    ///
    /// Errors: as for `parse`.
    fn tuple(
        /// The parser.
        self: *Parser,
        /// The tuple type.
        comptime T: type,
        /// Gets the value.
        result: *T,
    ) FastError!void {
        const info = @typeInfo(T).@"struct";
        try self.expect('[');
        inline for (info.field_types, 0..) |Field, index| {
            if (index > 0) try self.expect(',');
            var item: Field = undefined;
            try self.value(Field, &item);
            result[index] = item;
        }
        // Only a trailing comma can be here.
        if (info.field_types.len > 0 and self.another(']')) return error.Fallback;
        try self.expect(']');
    }

    /// Reads a union: an object with one key, which is the name of the variant.
    /// The value of a variant with no value is `{}`.
    ///
    /// Errors: as for `parse`.
    fn variant(
        /// The parser.
        self: *Parser,
        /// The tagged union type.
        comptime T: type,
        /// Gets the value.
        result: *T,
    ) FastError!void {
        try self.expect('{');
        const key = try self.string(true);
        const tag = std.meta.stringToEnum(std.meta.FieldEnum(T), key) orelse return error.Fallback;
        try self.expect(':');
        switch (tag) {
            inline else => |found| {
                const Field = @FieldType(T, @tagName(found));
                if (Field == void) {
                    try self.expect('{');
                    try self.expect('}');
                    result.* = @unionInit(T, @tagName(found), {});
                } else {
                    var payload: Field = undefined;
                    try self.value(Field, &payload);
                    result.* = @unionInit(T, @tagName(found), payload);
                }
            },
        }
        // The object has one key, which can have a comma after it.
        if (self.another('}')) return error.Fallback;
        try self.expect('}');
    }

    /// Reads an object into a map. A key two times is `error.Fallback`.
    ///
    /// Errors: as for `parse`.
    fn map(
        /// The parser.
        self: *Parser,
        /// The type of one value.
        comptime Value: type,
        /// Gets the keys and values.
        out: *std.array_hash_map.String(Value),
    ) FastError!void {
        out.* = .empty;
        try self.expect('{');
        if (self.take('}')) return;
        var more = true;
        // Each turn reads one key and its value.
        while (more) {
            const key = try self.string(true);
            try self.expect(':');
            const entry = try out.getOrPut(self.arena, key);
            if (entry.found_existing) return error.Fallback;
            try self.value(Value, entry.value_ptr);
            more = self.another('}');
        }
        try self.expect('}');
    }

    /// Reads a value of any type, as `std.json.Value` does.
    ///
    /// Returns the value. Returns `error.Fallback` also for more than
    /// `nesting_max` open lists, which `std.json` reads with no recursion.
    fn dynamic(
        /// The parser.
        self: *Parser,
    ) FastError!std.json.Value {
        self.space();
        if (self.index >= self.text.len) return error.Fallback;

        return switch (self.text[self.index]) {
            '"' => .{ .string = try self.string(true) },
            '{' => self.nested(dynamicObject),
            '[' => self.nested(dynamicArray),
            't', 'f' => boolean: {
                if (self.word("true")) break :boolean .{ .bool = true };
                if (self.word("false")) break :boolean .{ .bool = false };

                return error.Fallback;
            },
            'n' => if (self.word("null")) .null else error.Fallback,
            // lint:allow switch_else: each other byte starts a number, or is wrong.
            else => self.dynamicNumber(),
        };
    }

    /// Reads a list or an object one level down.
    ///
    /// Returns the value. Errors: as for `dynamic`.
    fn nested(
        /// The parser.
        self: *Parser,
        /// Reads the list or the object.
        comptime read: fn (*Parser) FastError!std.json.Value,
    ) FastError!std.json.Value {
        if (self.depth == nesting_max) return error.Fallback;
        self.depth += 1;
        defer self.depth -= 1;

        return read(self);
    }

    /// Reads a list of any values. Returns it. Errors: as for `dynamic`.
    fn dynamicArray(
        /// The parser. `index` is at the `[`.
        self: *Parser,
    ) FastError!std.json.Value {
        try self.expect('[');
        var items: std.json.Array = .init(self.arena);
        if (self.take(']')) return .{ .array = items };
        var more = true;
        // Each turn reads one item.
        while (more) {
            try items.append(try self.dynamic());
            more = self.another(']');
        }
        try self.expect(']');

        return .{ .array = items };
    }

    /// Reads an object of any values. Returns it. Errors: as for `dynamic`.
    fn dynamicObject(
        /// The parser. `index` is at the `{`.
        self: *Parser,
    ) FastError!std.json.Value {
        var entries: std.json.ObjectMap = .empty;
        try self.map(std.json.Value, &entries);

        return .{ .object = entries };
    }

    /// Reads a number into the kind that `std.json` gives it.
    ///
    /// Returns the value. Returns `error.Fallback` when no number is next.
    fn dynamicNumber(
        /// The parser.
        self: *Parser,
    ) FastError!std.json.Value {
        const found = try self.number();
        const minus_zero = found.negative and found.digit_count == 1 and found.mantissa == 0;
        if (found.fraction_count > 0 or found.exponent or minus_zero) {
            const float_value = std.fmt.parseFloat(f64, found.text) catch return error.Fallback;
            // A number too large for an `f64` stays as its text.
            if (!std.math.isFinite(float_value)) return .{ .number_string = found.text };

            return .{ .float = float_value };
        }
        const whole = std.fmt.parseInt(i64, found.text, 10) catch {
            return .{ .number_string = found.text };
        };

        return .{ .integer = whole };
    }

    /// Returns `true` when `byte` is next, after spaces. It does not take it.
    inline fn peek(
        /// The parser.
        self: *Parser,
        /// The byte to look for.
        byte: u8,
    ) bool {
        self.space();

        return self.index < self.text.len and self.text[self.index] == byte;
    }

    /// Reads a number as JSON defines it.
    ///
    /// Returns its parts. Returns `error.Fallback` when no such number is next.
    fn number(
        /// The parser.
        self: *Parser,
    ) FastError!Number {
        self.space();
        const start = self.index;
        var result: Number = .{ .text = "", .negative = self.byteIf("-") };
        if (self.byteIf("0")) {
            result.digit_count = 1;
        } else try self.digits(&result);
        if (self.byteIf(".")) {
            const whole = result.digit_count;
            try self.digits(&result);
            result.fraction_count = result.digit_count - whole;
        }
        if (self.byteIf("eE")) {
            result.exponent = true;
            _ = self.byteIf("+-");
            var ignored: Number = .{ .text = "" };
            try self.digits(&ignored);
        }
        result.text = self.text[start..self.index];

        return result;
    }

    /// Reads a number with no fraction and no exponent into an integer.
    ///
    /// Returns `error.Fallback` for other numbers, and for a value that `T` cannot
    /// hold.
    fn integer(
        /// The parser.
        self: *Parser,
        /// The integer type.
        comptime T: type,
    ) FastError!T {
        const found = try self.number();
        if (found.fraction_count > 0 or found.exponent) return error.Fallback;
        // A larger number can be too large for `mantissa`.
        if (found.digit_count > 19) {
            return std.fmt.parseInt(T, found.text, 10) catch error.Fallback;
        }
        const signed: i128 = if (found.negative) -@as(i128, found.mantissa) else found.mantissa;

        return std.math.cast(T, signed) orelse error.Fallback;
    }

    /// Reads a number into a float.
    ///
    /// Returns the value. Returns `error.Fallback` when no number is next.
    fn float(
        /// The parser.
        self: *Parser,
        /// The float type.
        comptime T: type,
    ) FastError!T {
        const found = try self.number();
        // One division of two exact numbers rounds correctly. `T` must be `f64`,
        // because a second rounding to a smaller type can give a different value.
        if (T == f64 and found.digit_count <= exact_digits_max and !found.exponent) {
            const whole: f64 = @floatFromInt(found.mantissa);
            const result = whole / powers[found.fraction_count];

            return if (found.negative) -result else result;
        }

        if (T == f64) {
            if (scaled(found)) |result| return result;
        }

        return std.fmt.parseFloat(T, found.text) catch error.Fallback;
    }

    /// Takes the next byte when it is one of `set`, with no space before it.
    ///
    /// Returns `true` when it took a byte.
    inline fn byteIf(
        /// The parser.
        self: *Parser,
        /// The bytes that are permitted.
        comptime set: []const u8,
    ) bool {
        if (self.index >= self.text.len) return false;
        inline for (set) |byte| {
            if (self.text[self.index] == byte) {
                self.index += 1;
                return true;
            }
        }

        return false;
    }

    /// Reads one digit or more into `result`.
    ///
    /// Returns `error.Fallback` when no digit is next.
    fn digits(
        /// The parser.
        self: *Parser,
        /// Gets the digits: they go into `mantissa`, which wraps, and into
        /// `digit_count`.
        result: *Number,
    ) FastError!void {
        const start = self.index;
        // Each turn moves `index` forward.
        while (self.index < self.text.len) : (self.index += 1) {
            const digit = self.text[self.index] -% '0';
            if (digit > 9) break;
            result.mantissa = result.mantissa *% 10 +% digit;
        }
        if (self.index == start) return error.Fallback;
        result.digit_count += self.index - start;
    }

    /// Reads a string. One with no escape points into `text`. One with an escape
    /// is in `arena`, or in `text` when that is writable. When `keep` is
    /// `false`, it only checks the string, and the result has no meaning.
    inline fn string(
        /// The parser.
        self: *Parser,
        /// `false` to only check the string.
        comptime keep: bool,
    ) FastError![]const u8 {
        try self.expect('"');
        const start = self.index;
        const end = try self.run(scan.plainRun);
        if (self.byteIf("\"")) return self.text[start..end];

        return self.escaped(keep, start);
    }

    /// Reads the rest of a string that starts at `start`, from its first escape.
    ///
    /// Returns the string, as for `string`. Errors: as for `parse`.
    fn escaped(
        /// The parser. `index` is at the first byte that is not plain.
        self: *Parser,
        /// `false` to only check the string.
        comptime keep: bool,
        /// The first byte of the string, after its quote.
        start: usize,
    ) FastError![]const u8 {
        // A character is shorter than its escape. Thus, in the text itself, no
        // write reaches a byte that is not read, and the length of the string in
        // the text is enough room in `arena`.
        const room: []u8 = if (!keep)
            &.{}
        else if (self.options.writable) |writable|
            writable[start..]
        else
            try self.arena.alloc(u8, self.quoteAt() - start);
        var length: usize = 0;
        // The plain bytes that are not in `room` yet start here.
        var from = start;
        // Each turn reads one escape and the run after it.
        while (self.byteIf("\\")) {
            if (keep) length += copy(room[length..], self.text[from .. self.index - 1]);
            var bytes: [4]u8 = undefined;
            const byte_len = try self.escape(&bytes);
            if (keep) length += copy(room[length..], bytes[0..byte_len]);
            from = self.index;
            const end = try self.run(scan.plainRunBlocks);
            if (self.byteIf("\"")) {
                if (!keep) return "";
                length += copy(room[length..], self.text[from..end]);
                // The arena can use the rest of the room again.
                if (self.options.writable == null) _ = self.arena.resize(room, length);

                return room[0..length];
            }
        }

        return error.Fallback;
    }

    /// Returns the index of the quote that ends the string at `index`, or of the
    /// byte that makes the string wrong.
    fn quoteAt(
        /// The parser.
        self: *const Parser,
    ) usize {
        var at = scan.plainRun(self.text, self.index).end;
        // Each turn moves `at` forward, past one escape and the run after it.
        while (at < self.text.len and self.text[at] == '\\') {
            at = scan.plainRun(self.text, @min(at + 2, self.text.len)).end;
        }

        return at;
    }

    /// Reads plain string bytes. Returns the index after them.
    ///
    /// Returns `error.Fallback` when the bytes are not correct UTF-8.
    inline fn run(
        /// The parser.
        self: *Parser,
        /// `scan.plainRun` or `scan.plainRunBlocks`.
        comptime find: fn (
            /// The bytes to search.
            []const u8,
            /// The index of the first byte to look at.
            usize,
        ) scan.Run,
    ) FastError!usize {
        const found = find(self.text, self.index);
        const bytes = self.text[self.index..found.end];
        if (!found.ascii and !std.unicode.utf8ValidateSlice(bytes)) return error.Fallback;
        self.index = found.end;

        return found.end;
    }

    /// Reads an escape after its backslash, and writes its character into `out`.
    /// Returns the number of bytes of the character.
    fn escape(
        /// The parser. `index` is after the backslash.
        self: *Parser,
        /// Gets the bytes of the character in UTF-8.
        out: *[4]u8,
    ) FastError!usize {
        if (self.index >= self.text.len) return error.Fallback;
        const byte = self.text[self.index];
        self.index += 1;
        out[0] = switch (byte) {
            '"', '\\', '/' => byte,
            'b' => 8,
            'f' => 12,
            'n' => '\n',
            'r' => '\r',
            't' => '\t',
            'u' => return self.unicodeEscape(out),
            // lint:allow switch_else: `std.json` refuses each other byte.
            else => return error.Fallback,
        };

        return 1;
    }

    /// Reads the digits of `\u`, and of a second `\u` for a surrogate pair.
    ///
    /// Returns the number of bytes in `out`. Returns `error.Fallback` for wrong
    /// digits or a surrogate with no pair.
    fn unicodeEscape(
        /// The parser. `index` is after the `u`.
        self: *Parser,
        /// Gets the bytes of the character in UTF-8.
        out: *[4]u8,
    ) FastError!usize {
        var code: u21 = try self.hex();
        if (std.unicode.utf16IsHighSurrogate(@intCast(code))) {
            if (!self.byteIf("\\") or !self.byteIf("u")) return error.Fallback;
            const low = try self.hex();
            if (!std.unicode.utf16IsLowSurrogate(low)) return error.Fallback;
            code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00);
        }
        // A low surrogate alone has no UTF-8 form, so this refuses it.
        return std.unicode.utf8Encode(code, out) catch error.Fallback;
    }

    /// Reads four hexadecimal digits.
    ///
    /// Returns their value, or `error.Fallback`.
    fn hex(
        /// The parser.
        self: *Parser,
    ) FastError!u16 {
        if (self.text.len - self.index < 4) return error.Fallback;
        var result: u16 = 0;
        for (self.text[self.index..][0..4]) |byte| {
            const digit = std.fmt.charToDigit(byte, 16) catch return error.Fallback;
            result = result << 4 | digit;
        }
        self.index += 4;

        return result;
    }

    /// Reads a list of any length.
    ///
    /// Returns the items, which are in the arena.
    ///
    /// Errors: as for `parse`.
    fn slice(
        /// The parser.
        self: *Parser,
        /// The slice type.
        comptime T: type,
    ) FastError!T {
        const pointer = @typeInfo(T).pointer;
        const Child = pointer.child;
        try self.expect('[');
        var items: std.ArrayList(Child) = .empty;
        if (!self.take(']')) {
            // Each turn reads one item.
            var more = true;
            while (more) {
                try self.value(Child, try items.addOne(self.arena));
                more = self.another(']');
            }
            try self.expect(']');
        }

        if (pointer.sentinel()) |sentinel| return items.toOwnedSliceSentinel(self.arena, sentinel);

        return items.toOwnedSlice(self.arena);
    }

    /// Reads a list with the length of the array type.
    ///
    /// Returns the array. Returns `error.Fallback` for another number of items.
    fn array(
        /// The parser.
        self: *Parser,
        /// The array type.
        comptime T: type,
    ) FastError!T {
        try self.expect('[');
        var result: T = undefined;
        for (&result, 0..) |*item, index| {
            if (index > 0) try self.expect(',');
            try self.value(@typeInfo(T).array.child, item);
        }
        // Only a trailing comma can be here.
        if (result.len > 0 and self.another(']')) return error.Fallback;
        try self.expect(']');

        return result;
    }

    /// Reads an object into a struct. A field with no key gets its default.
    ///
    /// Errors: as for `parse`. A key two times, and a field with no key and no
    /// default, are `error.Fallback`.
    fn object(
        /// The parser.
        self: *Parser,
        /// The struct type.
        comptime T: type,
        /// Gets the value.
        result: *T,
    ) FastError!void {
        @setEvalBranchQuota(comptime_quota);
        const count = @typeInfo(T).@"struct".field_names.len;
        var seen: [count]bool = @splat(false);
        try self.expect('{');
        if (!self.take('}')) {
            // The field that comes next when the keys are in the order of `T`.
            var expected: usize = 0;
            // Each turn reads one key and its value.
            var more = true;
            while (more) {
                if (!try self.expectedField(T, result, &seen, &expected)) {
                    const key = try self.string(true);
                    try self.expect(':');
                    try self.field(T, result, &seen, &expected, key);
                }
                more = self.another('}');
            }
            try self.expect('}');
        }
        try fillDefaults(T, result, &seen);
    }

    /// Reads the value of one field of a struct.
    ///
    /// Errors: as for `parse`.
    inline fn member(
        /// The parser.
        self: *Parser,
        /// The struct type.
        comptime T: type,
        /// The index of the field.
        comptime index: usize,
        /// The value that gets the field.
        result: *T,
    ) FastError!void {
        const info = @typeInfo(T).@"struct";
        const Field = info.field_types[index];
        const key = info.field_names[index];
        if (info.layout == .auto) {
            try self.value(Field, &@field(result, key));
        } else {
            // A field of a packed or extern struct can have an address that a
            // plain pointer cannot hold.
            var item: Field = undefined;
            try self.value(Field, &item);
            @field(result, key) = item;
        }
    }

    /// Reads the field at `expected` when its key is next. This compares a known
    /// number of bytes, which is faster than a search of all names.
    ///
    /// Returns `true` when it read the field. Errors: as for `parse`.
    fn expectedField(
        /// The parser.
        self: *Parser,
        /// The struct type.
        comptime T: type,
        /// The value that gets the field.
        result: *T,
        /// One item for each field: `true` when the text had it.
        seen: []bool,
        /// The index of the field that comes next in the order of `T`. The
        /// function increases it.
        expected: *usize,
    ) FastError!bool {
        @setEvalBranchQuota(comptime_quota);
        const info = @typeInfo(T).@"struct";
        inline for (info.field_names, 0..) |name, index| {
            if (expected.* == index and comptime isPlainKey(name)) {
                if (seen[index]) return false;
                // The colon is most often next to its key, so one compare takes both.
                if (!self.word("\"" ++ name ++ "\":")) {
                    if (!self.word("\"" ++ name ++ "\"")) return false;
                    try self.expect(':');
                }
                try self.member(T, index, result);
                seen[index] = true;
                expected.* = index + 1;
                return true;
            }
        }

        return false;
    }

    /// Reads the value of one key. It skips the value of an unknown key when
    /// `options.ignore_unknown_fields` is `true`.
    ///
    /// Errors: as for `parse`. An unknown key that is not permitted, or a key two
    /// times, is `error.Fallback`.
    fn field(
        /// The parser.
        self: *Parser,
        /// The struct type.
        comptime T: type,
        /// The value that gets the field.
        result: *T,
        /// One item for each field: `true` when the text had it.
        seen: []bool,
        /// Gets the index of the field after this one.
        expected: *usize,
        /// The key, without its escapes.
        key: []const u8,
    ) FastError!void {
        @setEvalBranchQuota(comptime_quota);
        const info = @typeInfo(T).@"struct";
        inline for (info.field_names, 0..) |name, index| {
            if (std.mem.eql(u8, name, key)) {
                if (seen[index]) return error.Fallback;
                try self.member(T, index, result);
                seen[index] = true;
                expected.* = index + 1;
                return;
            }
        }
        if (!self.options.ignore_unknown_fields) return error.Fallback;
        try self.skip();
    }

    /// Reads a value and drops it. It checks it as fully as a value that it keeps.
    ///
    /// Returns `error.Fallback` for a wrong value, and for more than 64 open
    /// lists.
    fn skip(
        /// The parser.
        self: *Parser,
    ) FastError!void {
        // Bit `depth` tells if the open list at that depth is an object.
        var objects: u64 = 0;
        var depth: u7 = 0;
        // Each turn reads one value or opens one list.
        var done = false;
        while (!done) {
            const object_start = self.take('{');
            if (object_start or self.take('[')) {
                if (depth == skip_depth_max) return error.Fallback;
                const bit = @as(u64, 1) << @intCast(depth);
                objects = if (object_start) objects | bit else objects & ~bit;
                depth += 1;
                if (!self.take(if (object_start) '}' else ']')) {
                    if (object_start) try self.skipKey();
                    continue;
                }
                depth -= 1;
            } else try self.skipScalar();

            // Closes each list that ends here.
            while (depth > 0) {
                const in_object = objects >> @intCast(depth - 1) & 1 == 1;
                if (self.another(if (in_object) '}' else ']')) {
                    if (in_object) try self.skipKey();
                    break;
                }
                try self.expect(if (in_object) '}' else ']');
                depth -= 1;
            }
            done = depth == 0;
        }
    }

    /// Reads a key and its colon, and drops them.
    fn skipKey(
        /// The parser.
        self: *Parser,
    ) FastError!void {
        _ = try self.string(false);
        try self.expect(':');
    }

    /// Reads a string, a number, `true`, `false` or `null`, and drops it.
    fn skipScalar(
        /// The parser.
        self: *Parser,
    ) FastError!void {
        self.space();
        if (self.index < self.text.len and self.text[self.index] == '"') {
            _ = try self.string(false);
        } else if (!self.word("true") and !self.word("false") and !self.word("null")) {
            _ = try self.number();
        }
    }
};

/// Returns the value of a number when one multiplication or division of two exact
/// numbers gives it, which rounds correctly. This takes an exponent, and more
/// digits than the shortest path. It is not inline, so that path stays small.
noinline fn scaled(
    /// The number that `number` read.
    found: Number,
) ?f64 {
    // A `u64` holds each whole number of 19 digits.
    if (found.digit_count > 19 or found.mantissa > exact_mantissa_max) return null;
    var power: i64 = 0;
    if (found.exponent) {
        // `number` checked the form: `e`, then a sign or none, then digits. The
        // digits are at the end, so this reads from there.
        var index = found.text.len;
        var unit: i64 = 1;
        // Each turn moves `index` back, and the `e` stops it.
        while (std.ascii.isDigit(found.text[index - 1])) : (index -= 1) {
            // A longer exponent is rare, and `std` reads it.
            if (unit > 100) return null;
            power += unit * (found.text[index - 1] - '0');
            unit *= 10;
        }
        if (found.text[index - 1] == '-') power = -power;
    }
    power -= @intCast(found.fraction_count);
    if (@abs(power) >= powers.len) return null;

    const whole: f64 = @floatFromInt(found.mantissa);
    const size = powers[@intCast(@abs(power))];
    const result = if (power < 0) whole / size else whole * size;

    return if (found.negative) -result else result;
}

/// Writes `bytes` at the start of `out`. Returns the number of them.
fn copy(
    /// The destination. It must be as long as `bytes`, or longer.
    out: []u8,
    /// The bytes to copy. They can overlap `out`.
    bytes: []const u8,
) usize {
    // The two overlap when `out` is in the text.
    @memmove(out[0..bytes.len], bytes);

    return bytes.len;
}

/// Tells if a key with this name can be in a text with no escapes.
///
/// Returns `false` for a name with a quote, a backslash, a control byte or a byte
/// that is not ASCII.
fn isPlainKey(
    /// The name of a field.
    name: []const u8,
) bool {
    for (name) |byte| {
        if (byte == '"' or byte == '\\' or byte < 0x20 or byte >= 0x80) return false;
    }

    return true;
}

/// Gives each field that the text did not have its default.
///
/// Returns `error.Fallback` when such a field has no default.
fn fillDefaults(
    /// The struct type.
    comptime T: type,
    /// The value to complete.
    result: *T,
    /// One item for each field: `true` when the text had it.
    seen: []const bool,
) FastError!void {
    const info = @typeInfo(T).@"struct";
    inline for (info.field_names, info.field_types, info.field_attrs, 0..) |name, Field, attributes, index| {
        if (!seen[index]) {
            @field(result, name) = attributes.defaultValue(Field) orelse return error.Fallback;
        }
    }
}
