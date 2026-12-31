//! Allocators that `std.heap` does not have, and a dictionary of strings.
//!
//! The overview of the module is in `heap.md`, beside this file.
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

/// Counts live and peak bytes, and can set a limit.
pub const CountingAllocator = @import("CountingAllocator.zig");
/// Strings by key, with their own copies, in the order of insertion.
pub const Dict = @import("Dict.zig");
/// Permits allocation until you lock it.
pub const StartupAllocator = @import("StartupAllocator.zig");
