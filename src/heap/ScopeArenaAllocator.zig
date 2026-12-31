//! An arena over a buffer, with scopes and references that know their scope.
//!
//! ```zig
//! var buffer: [4096]u8 = undefined;
//! var arena: stdx.heap.ScopeArenaAllocator = .init(&buffer);
//!
//! const scope = arena.scope();
//! const name = try arena.allocator().dupe(u8, "temporary");
//! const held = arena.ref(name);
//! scope.end(); // frees `name`
//! std.debug.assert(held.get(&arena) == null);
//! ```

const std = @import("std");
const assert = std.debug.assert;
const FixedBufferAllocator = std.heap.FixedBufferAllocator;
const Allocator = std.mem.Allocator;
const Alignment = std.mem.Alignment;

const ScopeArenaAllocator = @This();

/// The most scopes that can be open at one time.
pub const scope_depth_max = 15;

/// The byte that fills freed memory in Debug and ReleaseSafe.
pub const poison_byte = 0xAA;

/// An open part of the arena. `end` frees what was allocated in it.
pub const Scope = struct {
    /// The arena of the scope.
    arena: *ScopeArenaAllocator,
    /// The number of open scopes, with this one.
    depth: usize,
    /// The number of this scope. No other scope has it.
    serial: u64,

    /// Frees the memory of this scope. End the scopes in the opposite order of
    /// their start. A safe build stops on a wrong order.
    ///
    /// ```zig
    /// const scope = arena.scope();
    /// defer scope.end();
    /// ```
    pub fn end(
        /// The scope.
        scope_ended: Scope,
    ) void {
        const arena = scope_ended.arena;
        assert(arena.depth == scope_ended.depth);
        assert(arena.serials[arena.depth] == scope_ended.serial);

        arena.rewind(arena.marks[arena.depth]);
        arena.depth -= 1;
    }
};

/// A value that is available while its scope is open.
pub fn Ref(
    /// The type of the value, for example a slice or a pointer into the arena.
    comptime T: type,
) type {
    return struct {
        /// Read it with `get`.
        value: T,
        /// The depth of its scope.
        depth: usize,
        /// The number of its scope.
        serial: u64,

        /// The value, or null when its scope ended or the arena was reset.
        ///
        /// ```zig
        /// if (held.get(&arena)) |name| use(name);
        /// ```
        pub fn get(
            /// The reference.
            held: @This(),
            /// The arena that made it.
            arena: *const ScopeArenaAllocator,
        ) ?T {
            if (held.depth > arena.depth) return null;
            if (arena.serials[held.depth] != held.serial) return null;
            return held.value;
        }
    };
}

/// Holds the buffer.
fixed: FixedBufferAllocator,
/// The number of open scopes.
depth: usize,
/// The buffer index where each open scope starts. Index 0 is the arena.
marks: [scope_depth_max + 1]usize,
/// The number of each open scope. Index 0 changes with `reset`.
serials: [scope_depth_max + 1]u64,
/// The last number that a scope got.
serial_last: u64,

/// An empty arena in `buffer`. It never allocates.
///
/// It is not thread-safe. Do not copy it after the first scope.
///
/// ```zig
/// var arena: stdx.heap.ScopeArenaAllocator = .init(&buffer);
/// ```
pub fn init(
    /// All the memory of the arena. It must stay valid as long as the arena.
    buffer: []u8,
) ScopeArenaAllocator {
    return .{
        .fixed = .init(buffer),
        .depth = 0,
        .marks = @splat(0),
        .serials = @splat(0),
        .serial_last = 0,
    };
}

/// The `std.mem.Allocator`. It gives `error.OutOfMemory` when the buffer is full.
///
/// In a scope, do not let a list or a map of an outer scope grow. The new memory
/// would end with the inner scope. A safe build stops when an allocation of an
/// outer scope grows. It does not find the first allocation of an empty list.
///
/// A `free` of memory from an outer scope does nothing.
///
/// ```zig
/// const scratch = arena.allocator();
/// ```
pub fn allocator(
    /// The arena.
    arena: *ScopeArenaAllocator,
) Allocator {
    return .{
        .ptr = arena,
        .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free },
    };
}

/// Starts a scope. At most `scope_depth_max` can be open.
///
/// ```zig
/// const scope = arena.scope();
/// defer scope.end();
/// ```
pub fn scope(
    /// The arena.
    arena: *ScopeArenaAllocator,
) Scope {
    assert(arena.depth < scope_depth_max);
    arena.depth += 1;
    arena.serial_last += 1;
    arena.marks[arena.depth] = arena.fixed.end_index;
    arena.serials[arena.depth] = arena.serial_last;

    return .{ .arena = arena, .depth = arena.depth, .serial = arena.serial_last };
}

/// A reference to `value` that ends with the scope that is open now. With no
/// open scope, it ends at `reset`.
///
/// ```zig
/// const held = arena.ref(name);
/// ```
pub fn ref(
    /// The arena.
    arena: *const ScopeArenaAllocator,
    /// What the reference holds. The arena does not copy what it points to.
    value: anytype,
) Ref(@TypeOf(value)) {
    return .{ .value = value, .depth = arena.depth, .serial = arena.serials[arena.depth] };
}

/// Ends all scopes and frees all memory. Each `Ref` then gives null.
///
/// ```zig
/// arena.reset();
/// ```
pub fn reset(
    /// The arena.
    arena: *ScopeArenaAllocator,
) void {
    arena.rewind(0);
    arena.depth = 0;
    arena.serial_last += 1;
    arena.serials[0] = arena.serial_last;
}

fn rewind(arena: *ScopeArenaAllocator, mark: usize) void {
    assert(mark <= arena.fixed.end_index);
    if (std.debug.runtime_safety) {
        @memset(arena.fixed.buffer[mark..arena.fixed.end_index], poison_byte);
    }
    arena.fixed.end_index = mark;
}

/// Whether `memory` is from before the open scope.
fn isOuter(arena: *const ScopeArenaAllocator, memory: []const u8) bool {
    return @intFromPtr(memory.ptr) < @intFromPtr(arena.fixed.buffer.ptr) + arena.marks[arena.depth];
}

fn alloc(context: *anyopaque, len: usize, alignment: Alignment, return_address: usize) ?[*]u8 {
    const arena: *ScopeArenaAllocator = @ptrCast(@alignCast(context));
    return arena.fixed.allocator().rawAlloc(len, alignment, return_address);
}

fn resize(
    context: *anyopaque,
    memory: []u8,
    alignment: Alignment,
    new_len: usize,
    return_address: usize,
) bool {
    const arena: *ScopeArenaAllocator = @ptrCast(@alignCast(context));
    if (arena.isOuter(memory)) {
        // Growth moves an outer container into memory that `end` frees.
        assert(new_len <= memory.len);
        return new_len <= memory.len;
    }
    return arena.fixed.allocator().rawResize(memory, alignment, new_len, return_address);
}

fn remap(
    context: *anyopaque,
    memory: []u8,
    alignment: Alignment,
    new_len: usize,
    return_address: usize,
) ?[*]u8 {
    return if (resize(context, memory, alignment, new_len, return_address)) memory.ptr else null;
}

fn free(context: *anyopaque, memory: []u8, alignment: Alignment, return_address: usize) void {
    const arena: *ScopeArenaAllocator = @ptrCast(@alignCast(context));
    // A free of outer memory must not move the end below the mark of the scope.
    if (arena.isOuter(memory)) return;
    arena.fixed.allocator().rawFree(memory, alignment, return_address);
}
