//! A map from handles to values, with a fixed number of slots. `stdx.mem.SlotMap`
//! is its public name.

const std = @import("std");
const assert = std.debug.assert;

// docs:context const Connection = struct { port: u16, fn close(_: @This()) void {} };
// docs:context const Connections = stdx.mem.SlotMap(Connection);
// docs:context var connections: Connections = undefined;
// docs:context var handle: Connections.Handle = undefined;
// docs:context var connection_max: usize = undefined;

/// A map that gives a handle for each value that you add. The handle stays safe
/// after the value is removed: it then finds nothing, also when a new value uses
/// the same slot.
///
/// Use it in place of pointers when objects are removed while other code still
/// refers to them.
///
/// The caller owns the slots, and the map never allocates. A value does not move,
/// so a pointer from `get` stays valid until that value is removed. Do not copy
/// the map after you add a value, because the two copies share the slots. The map
/// is not thread-safe.
///
/// ```zig
/// const Connections = stdx.mem.SlotMap(Connection);
///
/// var slots: [64]Connections.Slot = undefined;
/// var connections: Connections = .init(&slots);
///
/// const handle = try connections.add(.{ .port = 80 });
/// _ = connections.remove(handle);
/// std.debug.assert(connections.get(handle) == null);
/// ```
pub fn SlotMap(
    /// The type of one value.
    comptime T: type,
) type {
    return struct {
        const Self = @This();

        /// The name of one value in the map. Compare two with `==`.
        ///
        /// Each `T` has its own handle type, so the compiler stops a handle of
        /// one type in a map of a different type. Two maps of the same `T`
        /// share the handle type, and nothing stops a handle of the other map.
        ///
        /// ```zig
        /// // A request keeps a handle, not a pointer, to its connection.
        /// const Request = struct { connection: Connections.Handle = .none };
        /// var request: Request = .{};
        /// // `none` names no value, so the lookup finds nothing.
        /// std.debug.assert(connections.get(request.connection) == null);
        /// request.connection = try connections.add(.{ .port = 80 });
        /// std.debug.assert(connections.get(request.connection) != null);
        /// ```
        pub const Handle = packed struct(u64) {
            /// The slot of the value.
            index: u32,
            /// How many times the slot was used and freed. It is odd for each
            /// handle that `add` returns.
            generation: u32,

            /// This use of `T` makes the type different for each `T`.
            const Item = T;

            /// A handle that never names a value.
            pub const none: Handle = .{ .index = 0, .generation = 0 };
        };

        /// The memory of one value. The map sets all of its fields.
        ///
        /// ```zig
        /// // Give the map room for 64 connections. The caller owns this memory.
        /// var slots: [64]Connections.Slot = undefined;
        /// var connections: Connections = .init(&slots);
        /// ```
        pub const Slot = struct {
            /// Odd while the slot holds a value, and even while it is free.
            generation: u32,
            /// The next slot in the list of free slots.
            next_free: u32,
            /// Defined only while `generation` is odd.
            value: T,
        };

        /// The end of the list of free slots.
        const no_slot = std.math.maxInt(u32);

        /// The storage, which the caller owns.
        slots: []Slot,
        /// Slots from this index on were never used, and are not initialised.
        used_len: u32,
        /// The first slot of the list of free slots, or `no_slot`.
        free_head: u32,
        /// The number of values in the map.
        live_count: u32,

        /// An empty map in `slots`. It does not write to the slots.
        ///
        /// ```zig
        /// // Let the number of connections of a server set the size at run time.
        /// const slots = try gpa.alloc(Connections.Slot, connection_max);
        /// // The map does not free the slots, so the caller does.
        /// defer gpa.free(slots);
        /// var connections: Connections = .init(slots);
        /// std.debug.assert(connections.count() == 0);
        /// ```
        pub fn init(
            /// The storage, which must stay valid as long as the map. Its length
            /// is the capacity, at most 2^32 - 1.
            slots: []Slot,
        ) Self {
            assert(slots.len <= no_slot);

            return .{ .slots = slots, .used_len = 0, .free_head = no_slot, .live_count = 0 };
        }

        /// The number of values in the map.
        ///
        /// ```zig
        /// const open = connections.count();
        /// ```
        pub fn count(
            /// The map.
            map: *const Self,
        ) usize {
            return map.live_count;
        }

        /// Puts `value` in a free slot and returns its handle.
        ///
        /// ```zig
        /// const handle = try connections.add(.{ .port = 80 });
        /// ```
        ///
        /// Errors:
        /// - `error.NoSpaceLeft`: no slot is free. A slot that was used 2^31
        ///   times is never free again.
        pub fn add(
            /// The map.
            map: *Self,
            /// The value, which the map copies.
            value: T,
        ) error{
            /// Each slot is in use, or has no generation left.
            NoSpaceLeft,
        }!Handle {
            const index = if (map.free_head != no_slot) reused: {
                const free = map.free_head;
                map.free_head = map.slots[free].next_free;
                break :reused free;
            } else fresh: {
                if (map.used_len == map.slots.len) return error.NoSpaceLeft;

                const next = map.used_len;
                map.slots[next].generation = 0;
                map.used_len += 1;
                break :fresh next;
            };

            const slot = &map.slots[index];
            assert(slot.generation % 2 == 0);
            slot.generation += 1;
            slot.value = value;
            map.live_count += 1;

            return .{ .index = index, .generation = slot.generation };
        }

        /// The value of `handle`, or null when the value was removed.
        ///
        /// The pointer is valid until the value is removed.
        ///
        /// ```zig
        /// if (connections.get(handle)) |connection| connection.port = 443;
        /// ```
        pub fn get(
            /// The map.
            map: *const Self,
            /// A handle from `add`, or `Handle.none`.
            handle: Handle,
        ) ?*T {
            // An even generation would match a free slot.
            if (handle.index >= map.used_len or handle.generation % 2 == 0) return null;

            const slot = &map.slots[handle.index];
            if (slot.generation != handle.generation) return null;

            return &slot.value;
        }

        /// Removes the value of `handle` and returns it, or null when it was
        /// removed before. The caller then owns what the value refers to.
        ///
        /// ```zig
        /// if (connections.remove(handle)) |connection| connection.close();
        /// ```
        pub fn remove(
            /// The map.
            map: *Self,
            /// A handle from `add`, or `Handle.none`.
            handle: Handle,
        ) ?T {
            const value = (map.get(handle) orelse return null).*;
            const slot = &map.slots[handle.index];
            slot.value = undefined;
            map.live_count -= 1;

            // The last generation. A slot that starts again from 0 would give
            // the same handles again, so it stays out of the free list.
            if (slot.generation == std.math.maxInt(u32)) {
                slot.generation = 0;
                return value;
            }

            slot.generation += 1;
            slot.next_free = map.free_head;
            map.free_head = handle.index;

            return value;
        }
    };
}
