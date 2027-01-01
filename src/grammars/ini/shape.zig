//! Which fields of a struct are keys, and which are sections.

const std = @import("std");
const mem = @import("../../mem/mem.zig");

/// Gives the struct of a section field, or `null` when the field is a key. A field
/// with a struct type is a section, but a type that has a text form is a value.
///
/// ```zig
/// const Section = SectionOf(?struct { port: u16 }); // the struct
/// ```
///
/// Returns the struct type.
pub fn SectionOf(
    /// The type of a field.
    comptime Field: type,
) ?type {
    const Value = switch (@typeInfo(Field)) {
        .optional => |optional| optional.child,
        // lint:allow switch_else: each other type is not optional.
        else => Field,
    };
    if (@typeInfo(Value) != .@"struct") return null;
    if (Value == std.Io.Duration or Value == mem.ByteSize) return null;
    if (@hasDecl(Value, "parse")) return null;

    return Value;
}
