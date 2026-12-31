//! Selection of the n-th smallest item, which `std.sort` does not have. See sort.md.
//!
//! Adapted from baskingspot/stdx. See THIRD_PARTY.md.

const std = @import("std");
const debug = @import("../debug/debug.zig");

/// Moves the items, so that `items[n]` is the item that a sort puts there. No
/// item before it is larger, and no item after it is smaller. The order on each
/// side can be any order.
///
/// The usual cost is linear. After many bad pivots it sorts the rest, so the
/// largest cost is O(len log len). It panics when `n` is not an index of `items`.
pub fn nth(
    comptime T: type,
    items: []T,
    n: usize,
    context: anytype,
    comptime lessThan: fn (@TypeOf(context), lhs: T, rhs: T) bool,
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

test nth {
    var items = [_]u32{ 9, 1, 8, 2, 7 };

    nth(u32, &items, 2, {}, std.sort.asc(u32));

    try std.testing.expectEqual(7, items[2]);
}

/// As `nth`, and returns the item. It moves the items too.
pub fn select(
    comptime T: type,
    items: []T,
    n: usize,
    context: anytype,
    comptime lessThan: fn (@TypeOf(context), lhs: T, rhs: T) bool,
) T {
    nth(T, items, n, context, lessThan);

    return items[n];
}

test select {
    var items = [_]u32{ 9, 1, 8, 2, 7 };

    try std.testing.expectEqual(1, select(u32, &items, 0, {}, std.sort.asc(u32)));
}

/// The items from `start` to `end` are equal to the pivot.
const Range = struct { start: usize, end: usize };

/// Puts the smaller items first, then the items equal to the pivot, then the
/// larger ones. `items` has two items or more.
fn partition(
    comptime T: type,
    items: []T,
    context: anytype,
    comptime lessThan: fn (@TypeOf(context), lhs: T, rhs: T) bool,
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

fn median(
    comptime T: type,
    items: [3]T,
    context: anytype,
    comptime lessThan: fn (@TypeOf(context), lhs: T, rhs: T) bool,
) T {
    const a, const b, const c = items;

    if (lessThan(context, a, b)) {
        if (lessThan(context, b, c)) return b;

        return if (lessThan(context, a, c)) c else a;
    }
    if (lessThan(context, a, c)) return a;

    return if (lessThan(context, b, c)) c else b;
}
