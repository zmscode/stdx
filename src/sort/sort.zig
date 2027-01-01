//! Selection of the n-th smallest item, which `std.sort` does not have.
//!
//! The overview of the module is in `docs/sort.md`, beside this file.
//!
//! ```zig
//! // The median of some request times, without a full sort.
//! var times_ms = [_]u32{ 31, 12, 250, 14, 13 };
//! const median_ms = stdx.sort.select(u32, &times_ms, times_ms.len / 2, {}, std.sort.asc(u32));
//! std.debug.assert(median_ms == 14);
//! ```
//!
//! Adapted from baskingspot/stdx. See THIRD_PARTY.md.

const std = @import("std");
const debug = @import("../debug/debug.zig");

/// Moves the items, so that `items[n]` is the item that a sort puts there. No
/// item before it is larger, and no item after it is smaller. "Smaller" means
/// first in the order of `lessThan`. The order on each side can be any order.
///
/// ```zig
/// // Find the three fastest of five runs. Their order does not matter.
/// var times_ms = [_]u32{ 31, 12, 250, 14, 13 };
/// stdx.sort.nth(u32, &times_ms, 2, {}, std.sort.asc(u32));
/// // The first three items are now 12, 13 and 14, in any order.
/// std.debug.assert(times_ms[2] == 14);
/// std.debug.assert(times_ms[0] + times_ms[1] + times_ms[2] == 12 + 13 + 14);
/// ```
///
/// `lessThan` receives `context` at each call. Give `{}` when its first parameter
/// is `void`, as with `std.sort.asc`.
///
/// The usual cost is linear. After many bad pivots it sorts the rest, so the
/// largest cost is O(len log len). It does not allocate memory. Equal items can
/// change places.
///
/// It panics when `n` is not an index of `items`.
pub fn nth(
    /// The type of one item.
    comptime T: type,
    /// The items. The function changes their order.
    items: []T,
    /// The index of the item that you want, from 0. It must be less than
    /// `items.len`.
    n: usize,
    /// A value that `lessThan` receives at each call.
    context: anytype,
    /// Returns `true` when `lhs` must come before `rhs`, and `false` for equal
    /// items. `std.sort.asc(T)` puts the smallest first.
    comptime lessThan: fn (
        /// The `context` of the caller.
        @TypeOf(context),
        /// The first item to compare.
        lhs: T,
        /// The second item to compare.
        rhs: T,
    ) bool,
) void {
    debug.assert(n < items.len, "n is {d} and the length is {d}", .{ n, items.len });

    var start: usize = 0;
    var end: usize = items.len;
    var rounds_left: usize = 2 * std.math.log2_int_ceil(usize, items.len);

    while (end - start > 1) : (rounds_left -= 1) {
        if (rounds_left == 0) {
            return std.mem.sortUnstable(T, items[start..end], context, lessThan);
        }

        const equal = partition(T, items[start..end], context, lessThan);

        if (n < start + equal.start) {
            end = start + equal.start;
        } else if (n >= start + equal.end) {
            start += equal.end;
        } else {
            return;
        }
    }
}

/// As `nth`, and returns the item. It moves the items too.
///
/// ```zig
/// // A board shows the third-best score, so the largest score comes first.
/// var scores = [_]u32{ 50, 90, 20, 80, 70 };
/// const third = stdx.sort.select(u32, &scores, 2, {}, std.sort.desc(u32));
/// std.debug.assert(third == 70);
/// ```
///
/// Returns a copy of the item that a sort puts at index `n`. It panics when `n`
/// is not an index of `items`. `context` and `lessThan` are as for `nth`.
pub fn select(
    /// The type of one item.
    comptime T: type,
    /// The items. The function changes their order.
    items: []T,
    /// The index of the item in the sorted order, from 0. It must be less than
    /// `items.len`.
    n: usize,
    /// A value that `lessThan` receives at each call.
    context: anytype,
    /// The order of the items, as for `nth`.
    comptime lessThan: fn (
        /// The `context` of the caller.
        @TypeOf(context),
        /// The first item to compare.
        lhs: T,
        /// The second item to compare.
        rhs: T,
    ) bool,
) T {
    nth(T, items, n, context, lessThan);

    return items[n];
}

/// The part of the items that is equal to the pivot: `items[start..end]`.
const Range = struct { start: usize, end: usize };

/// Splits `items` in three parts: the items that come before the pivot in the
/// order of `lessThan`, the items equal to it, and the items after it. For
/// `{ 3, 1, 2 }` the pivot is 2, and the result is `{ 1, 2, 3 }`.
///
/// Returns the place of the items that are equal to the pivot. There is at least
/// one such item. `context` and `lessThan` are as for `nth`.
fn partition(
    /// The type of one item.
    comptime T: type,
    /// The part of the list to split, of two items or more.
    items: []T,
    /// A value that `lessThan` receives at each call.
    context: anytype,
    /// The order of the items, as for `nth`.
    comptime lessThan: fn (
        /// The `context` of the caller.
        @TypeOf(context),
        /// The first item to compare.
        lhs: T,
        /// The second item to compare.
        rhs: T,
    ) bool,
) Range {
    const sample: [3]T = .{ items[0], items[items.len / 2], items[items.len - 1] };
    const pivot = median(T, sample, context, lessThan);
    var start: usize = 0;
    var index: usize = 0;
    var end: usize = items.len;

    while (index < end) {
        if (lessThan(context, items[index], pivot)) {
            std.mem.swap(T, &items[start], &items[index]);
            start += 1;
            index += 1;
        } else if (lessThan(context, pivot, items[index])) {
            end -= 1;
            std.mem.swap(T, &items[index], &items[end]);
        } else {
            index += 1;
        }
    }

    return .{ .start = start, .end = end };
}

/// Returns the middle one of three items, in the order of `lessThan`. For 9, 1
/// and 8 it returns 8. `context` and `lessThan` are as for `nth`.
fn median(
    /// The type of one item.
    comptime T: type,
    /// The three items, in any order.
    items: [3]T,
    /// A value that `lessThan` receives at each call.
    context: anytype,
    /// The order of the items, as for `nth`.
    comptime lessThan: fn (
        /// The `context` of the caller.
        @TypeOf(context),
        /// The first item to compare.
        lhs: T,
        /// The second item to compare.
        rhs: T,
    ) bool,
) T {
    const a, const b, const c = items;

    if (lessThan(context, a, b)) {
        if (lessThan(context, b, c)) return b;

        return if (lessThan(context, a, c)) c else a;
    }
    if (lessThan(context, a, c)) return a;

    return if (lessThan(context, b, c)) c else b;
}
