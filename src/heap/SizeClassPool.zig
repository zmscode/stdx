//! Byte blocks of a few fixed sizes, from one buffer of the caller.
//!
//! The idea and the class selection come from baskingspot/stdx. See
//! THIRD_PARTY.md.
//!
//! ```zig
//! var buffer: [64 * 1024]u8 = undefined;
//! var pool: stdx.heap.SizeClassPool(&.{ 64, 256, 1024 }) = .init(&buffer);
//!
//! const message = try pool.create(100); // 100 bytes in a block of 256
//! defer pool.destroy(message);
//! ```

const std = @import("std");
const assert = std.debug.assert;

// docs:context var buffer: [64 * 1024]u8 = undefined;
// docs:context var messages: stdx.heap.SizeClassPool(&.{ 64, 256 }) = undefined;
// docs:context var message: []align(16) u8 = undefined;

/// A pool of byte blocks over a buffer that the caller owns. Each block has the
/// size of a class. It never allocates.
///
/// A destroyed block serves the next request of its class. A block never moves
/// to a different class, so one class can be full while a different one has
/// free blocks. It is not thread-safe. Do not copy it after a `create`.
///
/// ```zig
/// const Messages = stdx.heap.SizeClassPool(&.{ 64, 256 });
/// var messages: Messages = .init(&buffer);
/// ```
pub fn SizeClassPool(
    /// The block sizes in bytes, from small to large. Each is above 0. An empty
    /// list, or a wrong order, does not compile.
    comptime classes: []const usize,
) type {
    comptime checkClasses(classes);

    return struct {
        const Self = @This();

        /// The largest size that `create` accepts.
        pub const size_max: usize = classes[classes.len - 1];

        /// The alignment of each block.
        pub const alignment: std.mem.Alignment = .@"16";

        /// Gives a block that was never used.
        fresh: std.heap.FixedBufferAllocator,
        /// The destroyed blocks of each class.
        free: [classes.len]std.SinglyLinkedList,
        /// Read it with `liveCount`.
        live_count: usize,

        /// An empty pool in `buffer`.
        ///
        /// ```zig
        /// // Keep the message blocks of a server in one static buffer.
        /// var buffer: [64 * 1024]u8 = undefined;
        /// var messages: stdx.heap.SizeClassPool(&.{ 64, 256 }) = .init(&buffer);
        /// // The pool never allocates, so `create` fails when the buffer is full.
        /// const message = try messages.create(100);
        /// defer messages.destroy(message);
        /// ```
        pub fn init(
            /// All the memory of the blocks. It must stay valid as long as the pool.
            buffer: []u8,
        ) Self {
            return .{ .fresh = .init(buffer), .free = @splat(.{}), .live_count = 0 };
        }

        /// A block of `size` bytes, from the first class that is large enough.
        /// The bytes are not initialised. A safe build stops when `size` is 0.
        ///
        /// ```zig
        /// const message = try messages.create(100);
        /// ```
        ///
        /// Errors:
        /// - `error.OutOfMemory`: `size` is above `size_max`, or the class has no
        ///   free block and the buffer has no space for a new one.
        pub fn create(
            /// The pool.
            pool: *Self,
            /// The number of bytes, above 0.
            size: usize,
        ) error{
            /// No class holds `size`, or no free block and no space is left.
            OutOfMemory,
        }![]align(alignment.toByteUnits()) u8 {
            assert(size > 0);
            const class_index = classIndex(size) orelse return error.OutOfMemory;

            const block: [*]u8 = if (pool.free[class_index].popFirst()) |node|
                @ptrCast(node)
            else
                pool.fresh.allocator().rawAlloc(blockSize(class_index), alignment, @returnAddress()) orelse
                    return error.OutOfMemory;
            pool.live_count += 1;

            return @alignCast(block[0..size]);
        }

        /// Gives a block back to its class. The pool does not find a block
        /// that you destroy two times.
        ///
        /// A safe build stops when the block is not in the buffer, when no block
        /// is live, or when the length is above `size_max`.
        ///
        /// ```zig
        /// messages.destroy(message);
        /// ```
        pub fn destroy(
            /// The pool.
            pool: *Self,
            /// The slice from `create`, with the same length. A different length
            /// can put the block in the wrong class, and blocks can then overlap.
            block: []align(alignment.toByteUnits()) u8,
        ) void {
            assert(pool.live_count > 0);
            assert(pool.fresh.ownsSlice(block));
            // The length is from `create`, so a class holds it.
            const class_index = classIndex(block.len).?;

            @memset(block, undefined);
            const node: *std.SinglyLinkedList.Node = @ptrCast(block.ptr);
            pool.free[class_index].prepend(node);
            pool.live_count -= 1;
        }

        /// The number of blocks that were created and not destroyed.
        ///
        /// ```zig
        /// std.debug.assert(messages.liveCount() == 0); // no leak
        /// ```
        pub fn liveCount(
            /// The pool.
            pool: *const Self,
        ) usize {
            return pool.live_count;
        }

        /// Destroys all blocks at one time, and lets each class use the full
        /// buffer again.
        ///
        /// ```zig
        /// messages.reset();
        /// ```
        pub fn reset(
            /// The pool.
            pool: *Self,
        ) void {
            pool.* = .init(pool.fresh.buffer);
        }

        /// The index of the first class that holds `size` bytes, or null when `size` is
        /// above `size_max`.
        fn classIndex(
            /// The number of bytes.
            size: usize,
        ) ?usize {
            for (classes, 0..) |class_size, class_index| {
                if (size <= class_size) return class_index;
            }
            return null;
        }

        /// The bytes of one block. A free block holds a list node.
        fn blockSize(
            /// The index of the class in `classes`.
            class_index: usize,
        ) usize {
            return @max(classes[class_index], @sizeOf(std.SinglyLinkedList.Node));
        }
    };
}

/// Stops the compilation when `classes` is empty, has a 0, or does not increase.
fn checkClasses(
    /// The block sizes of a pool.
    classes: []const usize,
) void {
    if (classes.len == 0) @compileError("SizeClassPool needs a class");
    var previous: usize = 0;
    for (classes) |size| {
        if (size <= previous) @compileError("SizeClassPool classes must be above 0 and increase");
        previous = size;
    }
}
