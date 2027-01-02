//! A parser for ZON that is well formed and fits its type, which `parse` tries
//! before `std.zon`.
//!
//! It accepts less than `std.zon`, and gives the same value for what it accepts.
//! For each other text it returns `error.Fallback`, and `std.zon` then reads the
//! text again. Thus each error and each rare form comes from `std`.
//!
//! It reads the text one time, into the type. It does not build a syntax tree.

const std = @import("std");
const Allocator = std.mem.Allocator;
const scan = @import("../json/scan.zig");

// docs:context const fast = @import("fast.zig");
// docs:context const Item = struct { name: []const u8 };
// docs:context const text: []const u8 = ".{}";

/// The compile-time branches that the loops over the fields of a type can use.
const comptime_quota = 1_000_000;

/// Why this parser stops.
pub const FastError = Allocator.Error || error{
    /// `std.zon` must read the text.
    Fallback,
};

/// An `f64` holds each whole number of this many digits with no error.
const exact_digits_max = 15;

/// A `u64` holds each whole number of this many digits.
const mantissa_digits_max = 19;

/// The powers of ten that divide a number of `exact_digits_max` digits.
const powers = powers: {
    var result: [exact_digits_max + 1]f64 = undefined;
    var power: f64 = 1;
    for (&result) |*item| {
        item.* = power;
        power *= 10;
    }
    break :powers result;
};

/// A number of the text.
const Number = struct {
    /// The bytes of the number, with its sign.
    text: []const u8,
    /// The digits before and after the point, as one whole number. It is wrong
    /// when `digit_count` is more than `mantissa_digits_max`.
    mantissa: u64 = 0,
    digit_count: usize = 0,
    fraction_count: usize = 0,
    negative: bool = false,
    exponent: bool = false,
};

/// Tells if this parser can read a `T`.
///
/// Returns `true` for a boolean, an integer, a float and an enum, and for a
/// pointer, slice, array, vector, optional, struct, tuple or union of types that
/// it can read.
///
/// ```zig
/// // A struct of plain fields goes to this parser. A `volatile` list does not.
/// comptime std.debug.assert(fast.supports(struct { port: ?u16 }));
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
    // `std.zon` gives this type the node of the syntax tree, not a value.
    if (T == std.zig.Zoir.Node.Index) return false;

    return switch (@typeInfo(T)) {
        .bool, .int, .float, .@"enum" => true,
        .array => |array| supportsSeen(array.child, next),
        .optional => |optional| supportsSeen(optional.child, next),
        .vector => |vector| supportsSeen(vector.child, next),
        .pointer => |pointer| (pointer.size == .one or pointer.size == .slice) and
            !pointer.attrs.@"volatile" and supportsSeen(pointer.child, next),
        .@"struct" => supportsFields(T, next),
        .@"union" => |info| info.field_names.len > 0 and supportsVariants(T, next),
        // lint:allow switch_else: `std.lang.Type` has many tags that do not apply.
        else => false,
    };
}

/// Returns `true` when the parser can read each field of a struct. It does not
/// read a `comptime` field, so the type of one does not matter.
fn supportsFields(
    /// The struct type.
    comptime T: type,
    /// The types that the function already examines.
    comptime seen: []const type,
) bool {
    const info = @typeInfo(T).@"struct";
    for (info.field_types, info.field_attrs) |Field, attributes| {
        if (!attributes.@"comptime" and !supportsSeen(Field, seen)) return false;
    }

    return true;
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
/// - `error.Fallback`: the text is wrong, or has a form that only `std.zon`
///   reads.
/// - `error.OutOfMemory`: `arena` has no memory.
///
/// ```zig
/// // Try this parser first. `std.zon` reads each text that it refuses.
/// const item = fast.parse(Item, arena, text) catch |err| switch (err) {
///     error.OutOfMemory => return err,
///     // Call `std.zon` here.
///     error.Fallback => return,
/// };
/// std.log.info("{s}", .{item.name});
/// ```
pub fn parse(
    /// A type that `supports` accepts.
    comptime T: type,
    /// Holds the lists of the result.
    arena: Allocator,
    /// The full text.
    text: []const u8,
) FastError!T {
    var parser: Parser = .{ .arena = arena, .text = text };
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
    /// The next byte to read.
    index: usize = 0,

    /// Moves past spaces and comments.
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
        while (self.index < self.text.len) {
            switch (self.text[self.index]) {
                ' ', '\n', '\r', '\t' => self.index += 1,
                // A `/` that starts no comment stays, and no token can take it.
                '/' => if (!self.comment()) return,
                // lint:allow switch_else: each other byte is not a space.
                else => return,
            }
        }
    }

    /// Moves to the end of the comment that starts here, at its line feed.
    ///
    /// Returns `false`, and does not move, when no comment starts here, when it
    /// is a document comment, or when it has a byte that ZON refuses.
    fn comment(
        /// The parser. `index` is at a `/`.
        self: *Parser,
    ) bool {
        const rest = self.text[self.index..];
        if (rest.len < 2 or rest[1] != '/') return false;
        // `///` and `//!` are errors in ZON, but `////` is a comment.
        if (rest.len > 2 and rest[2] == '!') return false;
        if (rest.len > 2 and rest[2] == '/' and (rest.len == 3 or rest[3] != '/')) return false;
        var end: usize = 2;
        // Each turn moves `end` forward.
        while (end < rest.len and rest[end] != '\n') : (end += 1) {
            const byte = rest[end];
            const line_end = byte == '\r' and end + 1 < rest.len and rest[end + 1] == '\n';
            if ((byte < 0x20 and !line_end) or byte == 0x7f) return false;
        }
        self.index += end;

        return true;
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

        return self.byteIf(byte);
    }

    /// Takes the next byte when it is `byte`, with no space before it.
    ///
    /// Returns `true` when it took the byte.
    inline fn byteIf(
        /// The parser.
        self: *Parser,
        /// The byte to take.
        byte: u8,
    ) bool {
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

    /// Takes `expected` when it is next, with no space before it.
    ///
    /// Returns `true` when it took the bytes.
    inline fn word(
        /// The parser.
        self: *Parser,
        /// The bytes to take. It must not be empty.
        comptime expected: []const u8,
    ) bool {
        if (self.text.len - self.index < expected.len) return false;
        // One compare of integers, not a call that compares two slices.
        const Int = @Int(.unsigned, expected.len * 8);
        const found: Int = @bitCast(self.text[self.index..][0..expected.len].*);
        if (found != @as(Int, @bitCast(expected[0..expected.len].*))) return false;
        self.index += expected.len;

        return true;
    }

    /// Takes the `.{` that opens a struct or a list.
    ///
    /// Returns `error.Fallback` when it is not next.
    inline fn open(
        /// The parser.
        self: *Parser,
    ) FastError!void {
        try self.expect('.');
        try self.expect('{');
    }

    /// Takes the comma after an item, and the `}` that closes the list.
    ///
    /// Returns `true` when one more item comes, and `false` after the `}`.
    /// Returns `error.Fallback` when neither a comma nor a `}` is next.
    inline fn another(
        /// The parser.
        self: *Parser,
    ) FastError!bool {
        if (self.take(',')) return !self.take('}');
        try self.expect('}');

        return false;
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
        switch (@typeInfo(T)) {
            .bool => {
                self.space();
                if (self.word("true")) {
                    out.* = true;
                } else if (self.word("false")) {
                    out.* = false;
                } else return error.Fallback;
            },
            .int => out.* = try self.integer(T),
            .float => out.* = try self.float(T),
            .@"enum" => out.* = try self.literal(T),
            .optional => |optional| {
                self.space();
                if (self.word("null")) {
                    out.* = null;
                } else {
                    var some: optional.child = undefined;
                    try self.value(optional.child, &some);
                    out.* = some;
                }
            },
            .array => |array| {
                try self.fixed(array.child, out);
                // A sentinel is after the last item.
                if (array.sentinel()) |sentinel| out[array.len] = sentinel;
            },
            .vector => |vector| {
                var array: [vector.len]vector.child = undefined;
                try self.fixed(vector.child, &array);
                out.* = array;
            },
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
            const item = try self.arena.alignedCreate(
                info.child,
                .fromByteUnitsOptional(info.attrs.@"align"),
            );
            try self.value(info.child, item);
            out.* = item;
        } else if (comptime takesString(T)) {
            const found = try self.string();
            if (info.sentinel() == null) {
                out.* = found;
            } else {
                // The text has no zero after the string.
                out.* = try self.arena.dupeSentinel(u8, found, 0);
            }
        } else {
            out.* = try self.slice(T);
        }
    }

    /// Reads a decimal number with no `_`. The caller checks the byte after it,
    /// so another form, such as `0x1f` or `007`, stops the parse there.
    ///
    /// Returns its parts. Returns `error.Fallback` when no such number is next.
    fn number(
        /// The parser.
        self: *Parser,
    ) FastError!Number {
        self.space();
        const start = self.index;
        var result: Number = .{ .text = "", .negative = self.byteIf('-') };
        if (self.byteIf('0')) {
            result.digit_count = 1;
        } else try self.digits(&result);
        if (self.byteIf('.')) {
            const whole = result.digit_count;
            try self.digits(&result);
            result.fraction_count = result.digit_count - whole;
        }
        if (self.byteIf('e')) {
            result.exponent = true;
            if (!self.byteIf('+')) _ = self.byteIf('-');
            var ignored: Number = .{ .text = "" };
            try self.digits(&ignored);
        }
        result.text = self.text[start..self.index];
        // ZON refuses `-0`, because it can mean two things.
        const whole_number = result.fraction_count == 0 and !result.exponent;
        if (result.negative and whole_number and result.mantissa == 0) return error.Fallback;

        return result;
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

    /// Reads a number with no fraction and no exponent into an integer.
    ///
    /// Returns `error.Fallback` for other numbers, and for a value that `T`
    /// cannot hold.
    fn integer(
        /// The parser.
        self: *Parser,
        /// The integer type.
        comptime T: type,
    ) FastError!T {
        const found = try self.number();
        if (found.fraction_count > 0 or found.exponent) return error.Fallback;
        if (found.digit_count > mantissa_digits_max) return error.Fallback;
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
        // `std.zon` converts a large whole number as an integer.
        const whole_number = found.fraction_count == 0 and !found.exponent;
        if (whole_number and found.digit_count > exact_digits_max) return error.Fallback;

        // `std.zon` reads the number as an `f128` and then rounds it to `T`. One
        // rounding straight to `T` can give a different last bit.
        const wide = std.fmt.parseFloat(f128, found.text) catch return error.Fallback;

        return @floatCast(wide);
    }

    /// Reads a string in quotes. One with no escape points into `text`, and one
    /// with an escape is in `arena`.
    ///
    /// Returns the bytes of the string. Errors: as for `parse`.
    fn string(
        /// The parser.
        self: *Parser,
    ) FastError![]const u8 {
        try self.expect('"');
        const plain = try self.run(scan.plainRun);
        if (self.byteIf('"')) return plain;

        var result: std.ArrayList(u8) = .empty;
        try result.appendSlice(self.arena, plain);
        // Each turn reads one escape and the run after it.
        while (self.byteIf('\\')) {
            try result.append(self.arena, try self.escape());
            try result.appendSlice(self.arena, try self.run(scan.plainRunBlocks));
            if (self.byteIf('"')) return result.toOwnedSlice(self.arena);
        }

        return error.Fallback;
    }

    /// Reads plain string bytes. Returns them.
    ///
    /// Returns `error.Fallback` for the byte 0x7f, which ZON refuses and the scan
    /// does not stop at.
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
    ) FastError![]const u8 {
        const end = find(self.text, self.index).end;
        const bytes = self.text[self.index..end];
        if (std.mem.findScalar(u8, bytes, 0x7f) != null) return error.Fallback;
        self.index = end;

        return bytes;
    }

    /// Reads a short escape after its backslash. `std.zon` reads the long forms,
    /// `\x` and `\u`.
    ///
    /// Returns the byte that the escape stands for, or `error.Fallback`.
    fn escape(
        /// The parser. `index` is after the backslash.
        self: *Parser,
    ) FastError!u8 {
        if (self.index >= self.text.len) return error.Fallback;
        const byte = self.text[self.index];
        self.index += 1;

        return switch (byte) {
            '"', '\'', '\\' => byte,
            'n' => '\n',
            'r' => '\r',
            't' => '\t',
            // lint:allow switch_else: `std.zon` reads or refuses each other byte.
            else => error.Fallback,
        };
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
        try self.open();
        var items: std.array_list.Aligned(Child, .fromByteUnitsOptional(pointer.attrs.@"align")) = .empty;
        var more = !self.take('}');
        // Each turn reads one item.
        while (more) {
            try self.value(Child, try items.addOne(self.arena));
            more = try self.another();
        }

        if (pointer.sentinel()) |sentinel| return items.toOwnedSliceSentinel(self.arena, sentinel);

        return items.toOwnedSlice(self.arena);
    }

    /// Reads exactly as many items as an array has.
    ///
    /// Errors: as for `parse`.
    fn fixed(
        /// The parser.
        self: *Parser,
        /// The type of one item.
        comptime Child: type,
        /// The array that gets the items.
        out: []Child,
    ) FastError!void {
        try self.open();
        var count: usize = 0;
        var more = !self.take('}');
        // Each turn reads one item.
        while (more) {
            if (count == out.len) return error.Fallback;
            try self.value(Child, &out[count]);
            count += 1;
            more = try self.another();
        }
        if (count != out.len) return error.Fallback;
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
        try self.open();
        var more = !self.take('}');
        const info = @typeInfo(T).@"struct";
        inline for (info.field_types, info.field_attrs, 0..) |Field, attributes, index| {
            // The text can stop before a `comptime` item, but cannot have it.
            if (attributes.@"comptime") {
                if (more) return error.Fallback;
            } else {
                if (!more) return error.Fallback;
                if (info.layout == .auto) {
                    try self.value(Field, &result[index]);
                } else {
                    var item: Field = undefined;
                    try self.value(Field, &item);
                    result[index] = item;
                }
                more = try self.another();
            }
        }
        if (more) return error.Fallback;
    }

    /// Reads a name after its `.`, such as the name of an enum value.
    ///
    /// Returns the field of `Tag` that has the name, or `error.Fallback`.
    fn named(
        /// The parser. `index` is after the `.`.
        self: *Parser,
        /// An enum type.
        comptime Tag: type,
    ) FastError!Tag {
        self.space();
        const key = self.identifier();
        // ZON writes a keyword only with quotes, such as `.@"error"`.
        if (!std.zig.isValidId(key)) return error.Fallback;

        return std.meta.stringToEnum(Tag, key) orelse error.Fallback;
    }

    /// Reads an enum value, such as `.red`.
    ///
    /// Returns the value. Errors: as for `parse`.
    fn literal(
        /// The parser.
        self: *Parser,
        /// The enum type.
        comptime T: type,
    ) FastError!T {
        try self.expect('.');

        return self.named(T);
    }

    /// Reads a union. A variant with no value is `.name`, and only a tagged
    /// union can have that form. Each other variant is `.{ .name = value }`.
    ///
    /// Errors: as for `parse`.
    fn variant(
        /// The parser.
        self: *Parser,
        /// The union type.
        comptime T: type,
        /// Gets the value.
        result: *T,
    ) FastError!void {
        const Tag = std.meta.FieldEnum(T);
        try self.expect('.');
        if (!self.take('{')) {
            switch (try self.named(Tag)) {
                inline else => |tag| {
                    if (@typeInfo(T).@"union".tag_type == null or @FieldType(T, @tagName(tag)) != void) {
                        return error.Fallback;
                    }
                    result.* = @unionInit(T, @tagName(tag), {});
                },
            }

            return;
        }
        try self.expect('.');
        switch (try self.named(Tag)) {
            inline else => |tag| {
                const Field = @FieldType(T, @tagName(tag));
                if (Field == void) return error.Fallback;
                try self.expect('=');
                var payload: Field = undefined;
                try self.value(Field, &payload);
                result.* = @unionInit(T, @tagName(tag), payload);
            },
        }
        // A union has one field, which can have a comma after it.
        if (try self.another()) return error.Fallback;
    }

    /// Reads the bytes that a name can have.
    ///
    /// Returns them. The result is empty when none is next.
    fn identifier(
        /// The parser.
        self: *Parser,
    ) []const u8 {
        const start = self.index;
        // Each turn moves `index` forward.
        while (self.index < self.text.len) : (self.index += 1) {
            const byte = self.text[self.index];
            if (!std.ascii.isAlphanumeric(byte) and byte != '_') break;
        }

        return self.text[start..self.index];
    }

    /// Reads a struct. A field that the text does not have gets its default.
    ///
    /// Errors: as for `parse`. An unknown field, a field two times, and a field
    /// that is not there and has no default, are `error.Fallback`.
    fn object(
        /// The parser.
        self: *Parser,
        /// The struct type.
        comptime T: type,
        /// Gets the value.
        result: *T,
    ) FastError!void {
        @setEvalBranchQuota(comptime_quota);
        const info = @typeInfo(T).@"struct";
        var seen: [info.field_names.len]bool = @splat(false);
        try self.open();
        // The field that comes next when the text is in the order of `T`.
        var expected: usize = 0;
        var more = !self.take('}');
        // Each turn reads one field.
        while (more) {
            try self.expect('.');
            self.space();
            if (!try self.expectedField(T, result, &seen, &expected)) {
                try self.anyField(T, result, &seen, &expected);
            }
            more = try self.another();
        }
        inline for (info.field_names, info.field_types, info.field_attrs, 0..) |name, Field, attributes, index| {
            // A `comptime` field has its value already.
            if (!attributes.@"comptime" and !seen[index]) {
                @field(result, name) = attributes.defaultValue(Field) orelse return error.Fallback;
            }
        }
    }

    /// Reads the value of one field of a struct.
    ///
    /// Errors: as for `parse`.
    inline fn field(
        /// The parser.
        self: *Parser,
        /// The struct type.
        comptime T: type,
        /// The index of the field, which is not `comptime`.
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

    /// Reads the field at `expected` when its name is next. This compares a known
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
        inline for (info.field_names, info.field_attrs, 0..) |name, attributes, index| {
            if (expected.* == index and comptime (!attributes.@"comptime" and isPlainName(name))) {
                const start = self.index;
                // A longer name can start with this one.
                if (seen[index] or !self.word(name) or !self.take('=')) {
                    self.index = start;
                    return false;
                }
                try self.field(T, index, result);
                seen[index] = true;
                expected.* = index + 1;
                return true;
            }
        }

        return false;
    }

    /// Reads a field of any name.
    ///
    /// Errors: as for `object`.
    fn anyField(
        /// The parser. `index` is at the name.
        self: *Parser,
        /// The struct type.
        comptime T: type,
        /// The value that gets the field.
        result: *T,
        /// One item for each field: `true` when the text had it.
        seen: []bool,
        /// Gets the index of the field after this one.
        expected: *usize,
    ) FastError!void {
        @setEvalBranchQuota(comptime_quota);
        const key = self.identifier();
        const info = @typeInfo(T).@"struct";
        inline for (info.field_names, info.field_attrs, 0..) |name, attributes, index| {
            // `std.zon` refuses a text that has a `comptime` field.
            if (comptime (!attributes.@"comptime" and isPlainName(name))) {
                if (std.mem.eql(u8, name, key)) {
                    if (seen[index]) return error.Fallback;
                    try self.expect('=');
                    try self.field(T, index, result);
                    seen[index] = true;
                    expected.* = index + 1;
                    return;
                }
            }
        }

        return error.Fallback;
    }
};

/// Tells if a text in quotes can give a slice of type `T`.
///
/// Returns `true` for a slice of constant bytes with no alignment of its own,
/// and with no sentinel or the sentinel 0. Each other slice needs a list.
fn takesString(
    /// A slice type.
    comptime T: type,
) bool {
    const pointer = @typeInfo(T).pointer;
    if (pointer.child != u8 or !pointer.attrs.@"const") return false;
    if (pointer.attrs.@"align") |alignment| {
        if (alignment != 1) return false;
    }
    const sentinel = pointer.sentinel() orelse return true;

    return sentinel == 0;
}

/// Tells if ZON can write this field name with no quotes.
///
/// Returns `false` for a keyword, such as `error`, and for a name that is not an
/// identifier. The text then has `.@"name"`, which `std.zon` reads.
fn isPlainName(
    /// The name of a field.
    name: []const u8,
) bool {
    return std.zig.isValidId(name);
}
