//! Points, sizes and rectangles for graphics and user interfaces.
//!
//! Use it to place things, to test if a point is in an area, and to find where two
//! areas overlap. `Options` is part of the type, so a rectangle of one setup cannot
//! go where a rectangle of another setup belongs.
//!
//! The main declarations:
//! - `Geometry`: makes the `Point`, `Size` and `Rect` types.
//! - `Options`: the y direction, the edges, negative sizes and the float tolerance.
//!
//! ```zig
//! const ui = stdx.math.Geometry(f32, .{});
//! const button = ui.rect(10, 10, 80, 24);
//! const hit = button.contains(.{ .x = 12, .y = 20 }); // true
//! ```
//!
//! The options are comptime, not a context that each call receives. Two setups
//! then give two types, and they cannot mix.
//!
//! Limits: no rotation, and no conversion between two setups.

const std = @import("std");
const debug = @import("../debug/debug.zig");

/// Which way the `y` axis points. It decides which edge is the top.
///
/// ```zig
/// const world = stdx.math.Geometry(f32, .{ .y_direction = .up });
/// ```
pub const YDirection = enum {
    /// Larger `y` is higher, as in mathematics.
    up,
    /// Larger `y` is lower, as on a screen.
    down,
};

/// Which borders belong to a rectangle.
///
/// ```zig
/// const ui = stdx.math.Geometry(i32, .{ .edges = .closed });
/// ```
pub const Edges = enum {
    /// A rectangle has its smallest `x` and `y` edges, but not its largest ones.
    /// Rectangles that touch do not intersect, so each pixel has one owner.
    half_open,
    /// A rectangle has all four edges. Rectangles that touch intersect.
    closed,
};

/// What `Rect.init` does with a negative width or height.
///
/// ```zig
/// const ui = stdx.math.Geometry(f32, .{ .negative_size = .normalize });
/// ```
pub const NegativeSize = enum {
    /// A negative size is a bug.
    assert,
    /// The rectangle extends the other way from the origin.
    normalize,
};

/// The settings of a `Geometry`.
///
/// ```zig
/// const options: stdx.math.GeometryOptions = .{ .y_direction = .up, .tolerance = 0.001 };
/// ```
pub const Options = struct {
    /// Which way `y` points. The default is that of a screen.
    y_direction: YDirection = .down,
    /// Which borders belong to a rectangle.
    edges: Edges = .half_open,
    /// What `Rect.init` does with a negative size.
    negative_size: NegativeSize = .assert,
    /// The difference that `eql` accepts. It applies to floats only.
    tolerance: comptime_float = 0,
};

/// Makes the point, size and rectangle types for one setup. The sums of the
/// coordinates must fit in `T`.
///
/// Returns a namespace with `Point`, `Size`, `Rect` and `rect`.
///
/// ```zig
/// const grid = Geometry(i16, .{});
/// // grid.rect(0, 0, 2, 3).size.area() is 6
/// ```
pub fn Geometry(
    /// A float type, or a signed whole number type.
    comptime T: type,
    /// The setup. It is part of the types.
    comptime options: Options,
) type {
    comptime std.debug.assert(@typeInfo(T) == .float or @typeInfo(T).int.signedness == .signed);

    return struct {
        /// The options of these types.
        pub const config = options;

        /// A position.
        ///
        /// ```zig
        /// const p: ui.Point = .{ .x = 1, .y = 2 };
        /// ```
        pub const Point = struct {
            /// The horizontal position. It grows to the right.
            x: T,
            /// The vertical position. `YDirection` tells which way it grows.
            y: T,

            /// Returns the point moved by `dx` and `dy`.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const p: ui.Point = .{ .x = 1, .y = 1 };
            /// const result = p.offset(2, -1); // ui.Point{ .x = 3, .y = 0 }
            /// ```
            pub fn offset(
                /// The start.
                point: Point,
                /// The distance along `x`.
                dx: T,
                /// The distance along `y`.
                dy: T,
            ) Point {
                return .{ .x = point.x + dx, .y = point.y + dy };
            }

            /// Returns `true` if the two points are the same, within `tolerance`.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const p: ui.Point = .{ .x = 1, .y = 2 };
            /// const result = p.eql(p); // true
            /// ```
            pub fn eql(
                /// The first point.
                a: Point,
                /// The second point.
                b: Point,
            ) bool {
                return near(a.x, b.x) and near(a.y, b.y);
            }
        };

        /// A width and a height. They are not negative.
        ///
        /// ```zig
        /// const size: ui.Size = .{ .width = 80, .height = 24 };
        /// ```
        pub const Size = struct {
            /// The horizontal size.
            width: T,
            /// The vertical size.
            height: T,

            /// Returns `width * height`.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const size: ui.Size = .{ .width = 4, .height = 5 };
            /// const result = size.area(); // 20
            /// ```
            pub fn area(
                /// The size.
                size: Size,
            ) T {
                return size.width * size.height;
            }

            /// Returns `true` if the width or the height is 0.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const size: ui.Size = .{ .width = 0, .height = 5 };
            /// const result = size.isEmpty(); // true
            /// ```
            pub fn isEmpty(
                /// The size.
                size: Size,
            ) bool {
                return size.width == 0 or size.height == 0;
            }

            /// Returns `true` if the two sizes are the same, within `tolerance`.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const size: ui.Size = .{ .width = 1, .height = 1 };
            /// const result = size.eql(size); // true
            /// ```
            pub fn eql(
                /// The first size.
                a: Size,
                /// The second size.
                b: Size,
            ) bool {
                return near(a.width, b.width) and near(a.height, b.height);
            }
        };

        /// A rectangle with sides along the axes. `origin` is the corner with the smallest
        /// `x` and `y`: the top left for `.down`, and the bottom left for `.up`.
        ///
        /// ```zig
        /// const card = ui.rect(0, 0, 200, 100);
        /// const body = card.inset(8);
        /// ```
        pub const Rect = struct {
            /// The corner with the smallest `x` and `y`.
            origin: Point,
            /// The width and height.
            size: Size,

            /// Makes a rectangle. Returns it. `negative_size` decides what a negative width or
            /// height does: it stops the program, or the rectangle extends the other way.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const r: ui.Rect = .init(1, 2, 3, 4);
            /// const result = r.right(); // 4
            /// ```
            pub fn init(
                /// The `x` of the origin.
                x: T,
                /// The `y` of the origin.
                y: T,
                /// The width.
                width: T,
                /// The height.
                height: T,
            ) Rect {
                switch (options.negative_size) {
                    .assert => {
                        debug.assert(width >= 0 and height >= 0, "size is {d} by {d}, and it cannot be negative", .{ width, height });

                        return make(x, y, width, height);
                    },
                    .normalize => return fromCorners(
                        .{ .x = x, .y = y },
                        .{ .x = x + width, .y = y + height },
                    ),
                }
            }

            /// Returns the rectangle between two opposite corners.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const r: ui.Rect = .fromCorners(.{ .x = 5, .y = 5 }, .{ .x = 1, .y = 2 });
            /// const result = r; // ui.rect(1, 2, 4, 3)
            /// ```
            pub fn fromCorners(
                /// One corner.
                a: Point,
                /// The opposite corner. The order has no effect.
                b: Point,
            ) Rect {
                const x = @min(a.x, b.x);
                const y = @min(a.y, b.y);

                return make(x, y, @max(a.x, b.x) - x, @max(a.y, b.y) - y);
            }

            /// Returns the rectangle of a given size around a point.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const r: ui.Rect = .fromCenter(.{ .x = 5, .y = 5 }, .{ .width = 4, .height = 2 });
            /// const result = r; // ui.rect(3, 4, 4, 2)
            /// ```
            pub fn fromCenter(
                /// The center.
                middle: Point,
                /// The width and height.
                size: Size,
            ) Rect {
                return .{
                    .origin = middle.offset(-half(size.width), -half(size.height)),
                    .size = size,
                };
            }

            /// Returns the smallest `x`.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const result = ui.rect(1, 2, 3, 4).left(); // 1
            /// ```
            pub fn left(
                /// The rectangle.
                r: Rect,
            ) T {
                return r.origin.x;
            }

            /// Returns the largest `x`.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const result = ui.rect(1, 2, 3, 4).right(); // 4
            /// ```
            pub fn right(
                /// The rectangle.
                r: Rect,
            ) T {
                return r.origin.x + r.size.width;
            }

            /// Returns the `y` of the edge that is higher on the screen.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const result = ui.rect(1, 2, 3, 4).top(); // 2
            /// ```
            pub fn top(
                /// The rectangle.
                r: Rect,
            ) T {
                return switch (options.y_direction) {
                    .down => r.origin.y,
                    .up => r.origin.y + r.size.height,
                };
            }

            /// Returns the `y` of the edge that is lower on the screen.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const result = ui.rect(1, 2, 3, 4).bottom(); // 6
            /// ```
            pub fn bottom(
                /// The rectangle.
                r: Rect,
            ) T {
                return switch (options.y_direction) {
                    .down => r.origin.y + r.size.height,
                    .up => r.origin.y,
                };
            }

            /// Returns the top left corner, as it shows on the screen.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const result = ui.rect(1, 2, 3, 4).topLeft(); // ui.Point{ .x = 1, .y = 2 }
            /// ```
            pub fn topLeft(
                /// The rectangle.
                r: Rect,
            ) Point {
                return .{ .x = r.left(), .y = r.top() };
            }

            /// Returns the bottom right corner, as it shows on the screen.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const result = ui.rect(1, 2, 3, 4).bottomRight(); // ui.Point{ .x = 4, .y = 6 }
            /// ```
            pub fn bottomRight(
                /// The rectangle.
                r: Rect,
            ) Point {
                return .{ .x = r.right(), .y = r.bottom() };
            }

            /// Returns the center. For whole numbers, an odd size rounds toward the origin.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const result = ui.rect(0, 0, 5, 5).center(); // ui.Point{ .x = 2, .y = 2 }
            /// ```
            pub fn center(
                /// The rectangle.
                r: Rect,
            ) Point {
                return r.origin.offset(half(r.size.width), half(r.size.height));
            }

            /// Returns the rectangle moved by `dx` and `dy`. The size does not change.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const result = ui.rect(0, 0, 2, 2).offset(5, 0); // ui.rect(5, 0, 2, 2)
            /// ```
            pub fn offset(
                /// The rectangle.
                r: Rect,
                /// The distance along `x`.
                dx: T,
                /// The distance along `y`.
                dy: T,
            ) Rect {
                return .{ .origin = r.origin.offset(dx, dy), .size = r.size };
            }

            /// Moves each edge in by `amount`, around the same center.
            ///
            /// Returns the new rectangle. A size does not go below 0.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const result = ui.rect(0, 0, 10, 10).inset(2); // ui.rect(2, 2, 6, 6)
            /// ```
            pub fn inset(
                /// The rectangle.
                r: Rect,
                /// The distance for each edge. A negative value moves the edges out.
                amount: T,
            ) Rect {
                const width = @max(r.size.width - 2 * amount, 0);
                const height = @max(r.size.height - 2 * amount, 0);

                return fromCenter(r.center(), .{ .width = width, .height = height });
            }

            /// Returns `true` if the point is in the rectangle. `edges` decides if the far
            /// borders count.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const r = ui.rect(0, 0, 10, 10);
            /// _ = r.contains(.{ .x = 0, .y = 0 }); // true
            /// _ = r.contains(.{ .x = 10, .y = 0 }); // false
            /// ```
            pub fn contains(
                /// The rectangle.
                r: Rect,
                /// The point to test.
                point: Point,
            ) bool {
                return within(point.x, r.origin.x, r.origin.x + r.size.width) and
                    within(point.y, r.origin.y, r.origin.y + r.size.height);
            }

            /// Returns the area that both rectangles have, or `null` when they have none.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const both = ui.rect(0, 0, 4, 4).intersection(ui.rect(2, 2, 4, 4));
            /// const result = both.?; // ui.rect(2, 2, 2, 2)
            /// ```
            pub fn intersection(
                /// The first rectangle.
                a: Rect,
                /// The second rectangle.
                b: Rect,
            ) ?Rect {
                const x = @max(a.left(), b.left());
                const y = @max(a.origin.y, b.origin.y);
                const width = @min(a.right(), b.right()) - x;
                const height = @min(a.origin.y + a.size.height, b.origin.y + b.size.height) - y;
                const apart = switch (options.edges) {
                    .half_open => width <= 0 or height <= 0,
                    .closed => width < 0 or height < 0,
                };
                if (apart) return null;

                return make(x, y, width, height);
            }

            /// Returns `true` if `intersection` is not `null`.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const result = ui.rect(0, 0, 2, 2).intersects(ui.rect(2, 0, 2, 2)); // false
            /// ```
            pub fn intersects(
                /// The first rectangle.
                a: Rect,
                /// The second rectangle.
                b: Rect,
            ) bool {
                return a.intersection(b) != null;
            }

            /// Returns the smallest rectangle that has both. With `.half_open` edges, an empty
            /// rectangle adds nothing.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const all = ui.rect(0, 0, 1, 1).unionWith(ui.rect(3, 3, 1, 1));
            /// const result = all; // ui.rect(0, 0, 4, 4)
            /// ```
            pub fn unionWith(
                /// The first rectangle.
                a: Rect,
                /// The second rectangle.
                b: Rect,
            ) Rect {
                if (options.edges == .half_open) {
                    if (a.size.isEmpty()) return b;
                    if (b.size.isEmpty()) return a;
                }
                const x = @min(a.left(), b.left());
                const y = @min(a.origin.y, b.origin.y);
                const far_x = @max(a.right(), b.right());
                const far_y = @max(a.origin.y + a.size.height, b.origin.y + b.size.height);

                return make(x, y, far_x - x, far_y - y);
            }

            /// Returns `true` if the two rectangles are the same, within `tolerance`.
            ///
            /// ```zig
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const result = ui.rect(1, 1, 1, 1).eql(ui.rect(1, 1, 1, 1)); // true
            /// ```
            pub fn eql(
                /// The first rectangle.
                a: Rect,
                /// The second rectangle.
                b: Rect,
            ) bool {
                return a.origin.eql(b.origin) and a.size.eql(b.size);
            }

            fn make(x: T, y: T, width: T, height: T) Rect {
                return .{ .origin = .{ .x = x, .y = y }, .size = .{ .width = width, .height = height } };
            }
        };

        /// Short for `Rect.init`. Returns the rectangle.
        ///
        /// ```zig
        /// const ui = stdx.math.Geometry(i32, .{});
        /// const result = ui.rect(0, 0, 3, 4).size.area(); // 12
        /// ```
        pub fn rect(
            /// The `x` of the origin.
            x: T,
            /// The `y` of the origin.
            y: T,
            /// The width.
            width: T,
            /// The height.
            height: T,
        ) Rect {
            return Rect.init(x, y, width, height);
        }

        fn within(value: T, start: T, end: T) bool {
            return switch (options.edges) {
                .half_open => value >= start and value < end,
                .closed => value >= start and value <= end,
            };
        }

        fn half(value: T) T {
            return switch (@typeInfo(T)) {
                .float => value / 2,
                // lint:allow switch_else: all other types are whole numbers here.
                else => @divTrunc(value, 2),
            };
        }

        fn near(a: T, b: T) bool {
            return switch (@typeInfo(T)) {
                .float => @abs(a - b) <= options.tolerance,
                // lint:allow switch_else: all other types are whole numbers here.
                else => a == b,
            };
        }
    };
}
