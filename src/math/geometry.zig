//! Points, sizes and rectangles for graphics and UI. See math.md.
//!
//! `Options` is part of the type. Thus a rectangle of one setup cannot go where a
//! rectangle of another setup belongs.

const std = @import("std");

pub const YDirection = enum {
    /// Larger `y` is higher, as in mathematics.
    up,
    /// Larger `y` is lower, as on a screen.
    down,
};

pub const Edges = enum {
    /// A rectangle has its smallest `x` and `y` edges, but not its largest ones.
    /// Rectangles that touch do not intersect, so each pixel has one owner.
    half_open,
    /// A rectangle has all four edges. Rectangles that touch intersect.
    closed,
};

/// What `Rect.init` does with a negative width or height.
pub const NegativeSize = enum {
    /// A negative size is a bug.
    assert,
    /// The rectangle extends the other way from the origin.
    normalize,
};

pub const Options = struct {
    y_direction: YDirection = .down,
    edges: Edges = .half_open,
    negative_size: NegativeSize = .assert,
    /// `eql` accepts this difference. It applies to floats only.
    tolerance: comptime_float = 0,
};

/// `T` is a float or a signed whole number. The sums of the coordinates must fit
/// in `T`.
///
/// ```
/// const ui = stdx.math.Geometry(f32, .{});
/// const button: ui.Rect = ui.rect(10, 10, 80, 24);
/// ```
pub fn Geometry(comptime T: type, comptime options: Options) type {
    comptime std.debug.assert(@typeInfo(T) == .float or @typeInfo(T).int.signedness == .signed);

    return struct {
        pub const config = options;

        pub const Point = struct {
            x: T,
            y: T,

            pub fn offset(point: Point, dx: T, dy: T) Point {
                return .{ .x = point.x + dx, .y = point.y + dy };
            }

            pub fn eql(a: Point, b: Point) bool {
                return near(a.x, b.x) and near(a.y, b.y);
            }
        };

        /// The width and height are not negative.
        pub const Size = struct {
            width: T,
            height: T,

            pub fn area(size: Size) T {
                return size.width * size.height;
            }

            pub fn isEmpty(size: Size) bool {
                return size.width == 0 or size.height == 0;
            }

            pub fn eql(a: Size, b: Size) bool {
                return near(a.width, b.width) and near(a.height, b.height);
            }
        };

        /// `origin` is the corner with the smallest `x` and `y`. On the screen it
        /// is the top left for `.down` and the bottom left for `.up`.
        pub const Rect = struct {
            origin: Point,
            size: Size,

            pub fn init(x: T, y: T, width: T, height: T) Rect {
                switch (options.negative_size) {
                    .assert => {
                        std.debug.assert(width >= 0 and height >= 0);

                        return make(x, y, width, height);
                    },
                    .normalize => return fromCorners(
                        .{ .x = x, .y = y },
                        .{ .x = x + width, .y = y + height },
                    ),
                }
            }

            /// The rectangle between two opposite corners, in any order.
            pub fn fromCorners(a: Point, b: Point) Rect {
                const x = @min(a.x, b.x);
                const y = @min(a.y, b.y);

                return make(x, y, @max(a.x, b.x) - x, @max(a.y, b.y) - y);
            }

            pub fn fromCenter(middle: Point, size: Size) Rect {
                return .{
                    .origin = middle.offset(-half(size.width), -half(size.height)),
                    .size = size,
                };
            }

            pub fn left(r: Rect) T {
                return r.origin.x;
            }

            pub fn right(r: Rect) T {
                return r.origin.x + r.size.width;
            }

            /// The `y` of the edge that is higher on the screen.
            pub fn top(r: Rect) T {
                return switch (options.y_direction) {
                    .down => r.origin.y,
                    .up => r.origin.y + r.size.height,
                };
            }

            pub fn bottom(r: Rect) T {
                return switch (options.y_direction) {
                    .down => r.origin.y + r.size.height,
                    .up => r.origin.y,
                };
            }

            pub fn topLeft(r: Rect) Point {
                return .{ .x = r.left(), .y = r.top() };
            }

            pub fn bottomRight(r: Rect) Point {
                return .{ .x = r.right(), .y = r.bottom() };
            }

            /// For whole numbers, an odd size rounds toward the origin.
            pub fn center(r: Rect) Point {
                return r.origin.offset(half(r.size.width), half(r.size.height));
            }

            pub fn offset(r: Rect, dx: T, dy: T) Rect {
                return .{ .origin = r.origin.offset(dx, dy), .size = r.size };
            }

            /// Moves each edge in by `amount`, or out when it is negative. A size
            /// does not go below zero.
            pub fn inset(r: Rect, amount: T) Rect {
                const width = @max(r.size.width - 2 * amount, 0);
                const height = @max(r.size.height - 2 * amount, 0);

                return fromCenter(r.center(), .{ .width = width, .height = height });
            }

            pub fn contains(r: Rect, point: Point) bool {
                return within(point.x, r.origin.x, r.origin.x + r.size.width) and
                    within(point.y, r.origin.y, r.origin.y + r.size.height);
            }

            /// The area that both rectangles have, or null.
            pub fn intersection(a: Rect, b: Rect) ?Rect {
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

            pub fn intersects(a: Rect, b: Rect) bool {
                return a.intersection(b) != null;
            }

            /// The smallest rectangle that has both. With `.half_open` edges, an
            /// empty rectangle adds nothing.
            pub fn unionWith(a: Rect, b: Rect) Rect {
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

            pub fn eql(a: Rect, b: Rect) bool {
                return a.origin.eql(b.origin) and a.size.eql(b.size);
            }

            fn make(x: T, y: T, width: T, height: T) Rect {
                return .{ .origin = .{ .x = x, .y = y }, .size = .{ .width = width, .height = height } };
            }
        };

        /// Short for `Rect.init`.
        pub fn rect(x: T, y: T, width: T, height: T) Rect {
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
