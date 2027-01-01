//! Allocators that `std.heap` does not have, and a dictionary of strings.
//!
//! The overview of the module is in `docs/heap.md`, beside this file.
//!
//! ```zig
//! // Stop a server at the first allocation that happens after its startup.
//! var startup: stdx.heap.StartupAllocator = .init(std.heap.page_allocator);
//! const gpa = startup.allocator();
//!
//! const buffer = try gpa.alloc(u8, 4096);
//! defer gpa.free(buffer);
//!
//! startup.lock();
//! defer startup.unlock();
//! ```

/// An arena for one thread, with no atomic operations.
pub const BumpArenaAllocator = @import("BumpArenaAllocator.zig");
/// Counts live and peak bytes, and can set a limit.
pub const CountingAllocator = @import("CountingAllocator.zig");
/// Strings by key, with their own copies, in the order of insertion.
pub const Dict = @import("Dict.zig");
/// Records the bytes and lifetimes of the allocations of each call site.
pub const StatsAllocator = @import("StatsAllocator.zig");
/// An arena over a buffer, with scopes and checked references.
pub const ScopeArenaAllocator = @import("ScopeArenaAllocator.zig");
/// Byte blocks of fixed sizes from one buffer.
pub const SizeClassPool = @import("SizeClassPool.zig").SizeClassPool;
/// Permits allocation until you lock it.
pub const StartupAllocator = @import("StartupAllocator.zig");
