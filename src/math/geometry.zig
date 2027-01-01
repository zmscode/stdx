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
//! // Test a click against a button, then find the part of a popup that covers it.
//! const ui = stdx.math.Geometry(f32, .{});
//! const button = ui.rect(10, 10, 80, 24);
//! // The click is inside the button.
//! std.debug.assert(button.contains(.{ .x = 12, .y = 20 }));
//! // The popup overlaps the right half of the button.
//! const popup = ui.rect(50, 0, 100, 100);
//! const covered = button.intersection(popup).?;
//! std.debug.assert(covered.eql(ui.rect(50, 10, 40, 24)));
//! ```

const std = @import("std");
const debug = @import("../debug/debug.zig");
const layout = @import("layout.zig");

/// Which way the `y` axis points. It decides which edge is the top.
///
/// ```zig
/// // A game world has height that grows upward, as in mathematics.
/// const world = stdx.math.Geometry(i32, .{ .y_direction = .up });
/// // The ground box starts at height 0 and is 10 high.
/// const ground = world.rect(0, 0, 100, 10);
/// // Thus its top is at the larger `y`.
/// std.debug.assert(ground.top() == 10);
/// std.debug.assert(ground.bottom() == 0);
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
/// // Two walls of a map touch at x = 10. A collision test must report that contact.
/// const map = stdx.math.Geometry(i32, .{ .edges = .closed });
/// const west = map.rect(0, 0, 10, 10);
/// const east = map.rect(10, 0, 10, 10);
/// // With `.closed` edges, both walls have the border, so they intersect.
/// std.debug.assert(west.intersects(east));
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
/// // A user drags a selection up and to the left, so the width and height are negative.
/// const ui = stdx.math.Geometry(i32, .{ .negative_size = .normalise });
/// const selection = ui.rect(100, 80, -40, -30);
/// // The rectangle extends the other way, and its size is positive.
/// std.debug.assert(selection.eql(ui.rect(60, 50, 40, 30)));
/// ```
pub const NegativeSize = enum {
    /// A negative size is a bug.
    assert,
    /// The rectangle extends the other way from the origin.
    normalise,
};

/// The settings of a `Geometry`.
///
/// ```zig
/// // A physics step must find when a body reaches its target, despite rounding errors.
/// const options: stdx.math.GeometryOptions = .{ .y_direction = .up, .tolerance = 0.001 };
/// const world = stdx.math.Geometry(f32, options);
/// var position: world.Point = .{ .x = 0, .y = 0 };
/// // Ten steps of 0.1 do not give exactly 1.
/// for (0..10) |_| position = position.offset(0.1, 0);
/// // The tolerance accepts the small difference.
/// std.debug.assert(position.eql(.{ .x = 1, .y = 0 }));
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
/// The build fails if `T` is not a float type or a signed whole number type.
///
/// ```zig
/// // Count the tiles of a map that is 40 tiles wide and 25 tiles high.
/// const grid = stdx.math.Geometry(i16, .{});
/// const map = grid.rect(0, 0, 40, 25);
/// std.debug.assert(map.size.area() == 1000);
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
        /// // Keep the position of the mouse pointer, and test it against a slider track.
        /// const ui = stdx.math.Geometry(i32, .{});
        /// const pointer: ui.Point = .{ .x = 30, .y = 105 };
        /// const track = ui.rect(20, 100, 200, 10);
        /// std.debug.assert(track.contains(pointer));
        /// ```
        pub const Point = struct {
            /// The horizontal position. It grows to the right.
            x: T,
            /// The vertical position. `YDirection` tells which way it grows.
            y: T,

            /// Returns the point moved by `dx` and `dy`.
            ///
            /// ```zig
            /// // Show a tooltip a short distance from the mouse pointer.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const pointer: ui.Point = .{ .x = 200, .y = 150 };
            /// // Move right and down, so that the pointer does not cover the text.
            /// const tooltip = pointer.offset(12, 16);
            /// std.debug.assert(tooltip.x == 212 and tooltip.y == 166);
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
            /// // Stop an animation when the object is at its target.
            /// const ui = stdx.math.Geometry(f32, .{ .tolerance = 0.5 });
            /// const target: ui.Point = .{ .x = 100, .y = 40 };
            /// const current: ui.Point = .{ .x = 99.8, .y = 40.1 };
            /// // Each coordinate is less than 0.5 from the target.
            /// std.debug.assert(current.eql(target));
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
        /// // Give a window its first size, and centre it on the screen.
        /// const ui = stdx.math.Geometry(i32, .{});
        /// const size: ui.Size = .{ .width = 640, .height = 480 };
        /// const window: ui.Rect = .fromCentre(.{ .x = 960, .y = 540 }, size);
        /// std.debug.assert(window.left() == 640 and window.top() == 300);
        /// ```
        pub const Size = struct {
            /// The horizontal size.
            width: T,
            /// The vertical size.
            height: T,

            /// Returns `width * height`.
            ///
            /// ```zig
            /// // Find the memory for an icon with 4 bytes in each pixel.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const icon: ui.Size = .{ .width = 64, .height = 64 };
            /// const byte_len = icon.area() * 4;
            /// std.debug.assert(byte_len == 16384);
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
            /// // Do not draw a side panel that the user made narrow until it closed.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const panel: ui.Size = .{ .width = 0, .height = 600 };
            /// // A width of 0 leaves no pixel to draw.
            /// std.debug.assert(panel.isEmpty());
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
            /// // Make a new frame buffer only when the window size changes.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const buffer_size: ui.Size = .{ .width = 800, .height = 600 };
            /// const window_size: ui.Size = .{ .width = 1024, .height = 600 };
            /// // The widths are different, so the buffer is out of date.
            /// std.debug.assert(!window_size.eql(buffer_size));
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
        /// // Lay out a card and the area for its text.
        /// const ui = stdx.math.Geometry(i32, .{});
        /// const card = ui.rect(0, 0, 200, 100);
        /// // Leave a margin of 8 on each side.
        /// const body = card.inset(8);
        /// std.debug.assert(body.eql(ui.rect(8, 8, 184, 84)));
        /// ```
        pub const Rect = struct {
            /// The corner with the smallest `x` and `y`.
            origin: Point,
            /// The width and height.
            size: Size,

            /// Makes a rectangle from its origin and size, and returns it.
            ///
            /// With `.normalise`, a negative width or height extends the rectangle the other way.
            ///
            /// Stops the program if `negative_size` is `.assert` and the width or the height is
            /// less than 0 or NaN.
            ///
            /// ```zig
            /// // Make the rectangle of a sprite from its position and its size.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const sprite: ui.Rect = .init(100, 50, 32, 48);
            /// // The far edges follow from the origin and the size.
            /// std.debug.assert(sprite.right() == 132);
            /// std.debug.assert(sprite.bottom() == 98);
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
                    .normalise => return fromCorners(
                        .{ .x = x, .y = y },
                        .{ .x = x + width, .y = y + height },
                    ),
                }
            }

            /// Returns the rectangle between two opposite corners.
            ///
            /// ```zig
            /// // A user drags the mouse to select files. The drag can go in any direction.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const press: ui.Point = .{ .x = 90, .y = 70 };
            /// const release: ui.Point = .{ .x = 20, .y = 30 };
            /// // The result has the smallest corner as its origin.
            /// const selection: ui.Rect = .fromCorners(press, release);
            /// std.debug.assert(selection.eql(ui.rect(20, 30, 70, 40)));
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

            /// Returns the rectangle of a given size around a point. A negative size does
            /// what it does in `init`: it stops the program if `negative_size` is
            /// `.assert`, and counts as positive if it is `.normalise`.
            ///
            /// ```zig
            /// // Put a dialog in the middle of a window of 800 by 600.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const window = ui.rect(0, 0, 800, 600);
            /// // Use the centre of the window as the centre of the dialog.
            /// const size: ui.Size = .{ .width = 300, .height = 200 };
            /// const dialog: ui.Rect = .fromCentre(window.centre(), size);
            /// std.debug.assert(dialog.eql(ui.rect(250, 200, 300, 200)));
            /// ```
            pub fn fromCentre(
                /// The centre.
                middle: Point,
                /// The width and height.
                size: Size,
            ) Rect {
                // Before the halves, so that the sign has no effect on the centre.
                const used: Size = switch (options.negative_size) {
                    .assert => size,
                    .normalise => .{
                        .width = @max(size.width, -size.width),
                        .height = @max(size.height, -size.height),
                    },
                };
                const origin = middle.offset(-half(used.width), -half(used.height));

                return init(origin.x, origin.y, used.width, used.height);
            }

            /// Returns the smallest `x`.
            ///
            /// ```zig
            /// // Put a label 4 units to the left of a checkbox.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const checkbox = ui.rect(100, 20, 16, 16);
            /// // The label is 60 wide, so it starts 64 before the left edge of the box.
            /// const label = ui.rect(checkbox.left() - 64, 20, 60, 16);
            /// std.debug.assert(label.right() == 96);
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
            /// // Put a Cancel button after an OK button, with a space of 8.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const ok = ui.rect(20, 200, 80, 24);
            /// // The next button starts after the right edge of this one.
            /// const cancel = ui.rect(ok.right() + 8, 200, 80, 24);
            /// std.debug.assert(cancel.left() == 108);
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
            /// // Stack a crate on a second crate, in a world where `y` points up.
            /// const world = stdx.math.Geometry(i32, .{ .y_direction = .up });
            /// const lower = world.rect(0, 0, 10, 10);
            /// // The new crate starts at the top of the lower one.
            /// const upper = world.rect(0, lower.top(), 10, 10);
            /// std.debug.assert(upper.bottom() == 10 and upper.top() == 20);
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
            /// // Open a drop-down list directly below its button, on a screen.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const button = ui.rect(40, 10, 120, 24);
            /// // With `y` down, the bottom edge has the larger `y`.
            /// const list = ui.rect(button.left(), button.bottom(), 120, 200);
            /// std.debug.assert(list.top() == 34);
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
            /// // Find where to start to draw a picture in a world where `y` points up.
            /// const world = stdx.math.Geometry(i32, .{ .y_direction = .up });
            /// const picture = world.rect(10, 20, 100, 50);
            /// // The top left corner is not the origin here, because the origin is at the bottom.
            /// const corner = picture.topLeft();
            /// std.debug.assert(corner.x == 10 and corner.y == 70);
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
            /// // Put a resize handle of 8 by 8 on the bottom right corner of a window.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const window = ui.rect(100, 100, 400, 300);
            /// const size: ui.Size = .{ .width = 8, .height = 8 };
            /// const handle: ui.Rect = .fromCentre(window.bottomRight(), size);
            /// std.debug.assert(handle.eql(ui.rect(496, 396, 8, 8)));
            /// ```
            pub fn bottomRight(
                /// The rectangle.
                r: Rect,
            ) Point {
                return .{ .x = r.right(), .y = r.bottom() };
            }

            /// Returns the centre. For whole numbers, an odd size rounds towards the origin.
            ///
            /// ```zig
            /// // A UI test must click in the middle of a button.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const button = ui.rect(10, 10, 81, 25);
            /// const click = button.centre();
            /// // The sizes are odd, so the result rounds towards the origin.
            /// std.debug.assert(click.x == 50 and click.y == 22);
            /// ```
            pub fn centre(
                /// The rectangle.
                r: Rect,
            ) Point {
                return r.origin.offset(half(r.size.width), half(r.size.height));
            }

            /// Returns the rectangle moved by `dx` and `dy`. The size does not change.
            ///
            /// ```zig
            /// // Scroll a list: move each row up by 30.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const row = ui.rect(0, 120, 300, 24);
            /// // With `y` down, a negative `dy` moves up.
            /// const scrolled = row.offset(0, -30);
            /// std.debug.assert(scrolled.eql(ui.rect(0, 90, 300, 24)));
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

            /// Divides the rectangle into rows, from the top to the bottom, whichever
            /// way `y` points. A float rectangle gets exact shares.
            ///
            /// Returns one rectangle for each length.
            ///
            /// ```zig
            /// // A header of 24, a footer of 16, and a body with the rest.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const window = ui.rect(0, 0, 320, 240);
            /// const header, const body, const footer = window.splitRows(.{
            ///     .{ .fixed = 24 }, .fill, .{ .fixed = 16 },
            /// });
            /// std.debug.assert(header.bottom() == 24 and footer.top() == 224);
            /// std.debug.assert(body.size.height == 200);
            /// ```
            pub fn splitRows(
                /// The rectangle.
                r: Rect,
                /// A tuple of lengths, such as `.{ .{ .fixed = 1 }, .fill }`.
                lengths: anytype,
            ) [lengths.len]Rect {
                var parts: [lengths.len]Rect = undefined;
                var sizes: [lengths.len]T = undefined;
                divide(r.size.height, lengths, &sizes);
                var used: T = 0;
                for (&parts, sizes) |*part, height| {
                    const y = switch (options.y_direction) {
                        .down => r.origin.y + used,
                        .up => r.origin.y + r.size.height - used - height,
                    };
                    part.* = make(r.origin.x, y, r.size.width, height);
                    used += height;
                }

                return parts;
            }

            /// Divides the rectangle into columns, from the left to the right.
            ///
            /// Returns one rectangle for each length.
            ///
            /// ```zig
            /// // A side bar of 30 percent, and the rest.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const side, const content = ui.rect(0, 0, 200, 100).splitColumns(.{ .{ .percent = 30 }, .fill });
            /// std.debug.assert(side.size.width == 60 and content.left() == 60);
            /// ```
            pub fn splitColumns(
                /// The rectangle.
                r: Rect,
                /// A tuple of lengths, such as `.{ .{ .percent = 30 }, .fill }`.
                lengths: anytype,
            ) [lengths.len]Rect {
                var parts: [lengths.len]Rect = undefined;
                var sizes: [lengths.len]T = undefined;
                divide(r.size.width, lengths, &sizes);
                var x = r.origin.x;
                for (&parts, sizes) |*part, width| {
                    part.* = make(x, r.origin.y, width, r.size.height);
                    x += width;
                }

                return parts;
            }

            /// Gives the size of each part of one side, in `sizes`. `lengths` is a tuple
            /// with one length for each part. A safe build stops the program when
            /// `total` is negative.
            fn divide(
                /// The length of the side. It must not be negative.
                total: T,
                /// A tuple of lengths, such as `.{ .{ .percent = 30 }, .fill }`.
                lengths: anytype,
                /// Gets the size of each part, in the order of `lengths`.
                sizes: *[lengths.len]T,
            ) void {
                var all: [lengths.len]layout.Length = undefined;
                inline for (lengths, 0..) |length, index| all[index] = .from(length);
                layout.split(T, total, &all, sizes);
            }

            /// Moves each edge in by `amount`, around the same centre.
            ///
            /// Returns the new rectangle. A size does not go below 0.
            ///
            /// ```zig
            /// // Draw a border of 2 around a text field.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const field = ui.rect(10, 10, 100, 20);
            /// // A negative amount moves the edges out.
            /// const border = field.inset(-2);
            /// std.debug.assert(border.eql(ui.rect(8, 8, 104, 24)));
            /// ```
            pub fn inset(
                /// The rectangle.
                r: Rect,
                /// The distance for each edge. A negative value moves the edges out.
                amount: T,
            ) Rect {
                const width = @max(r.size.width - 2 * amount, 0);
                const height = @max(r.size.height - 2 * amount, 0);

                return fromCentre(r.centre(), .{ .width = width, .height = height });
            }

            /// Returns `true` if the point is in the rectangle. `edges` decides if the far
            /// borders count.
            ///
            /// ```zig
            /// // Find if a click is on a menu item of 100 by 20.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const item = ui.rect(0, 0, 100, 20);
            /// std.debug.assert(item.contains(.{ .x = 50, .y = 0 }));
            /// // With `.half_open` edges, `y` = 20 belongs to the item below, not to this one.
            /// std.debug.assert(!item.contains(.{ .x = 50, .y = 20 }));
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
            /// // Draw only the part of a sprite that is on the screen.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const screen = ui.rect(0, 0, 320, 240);
            /// const sprite = ui.rect(300, 100, 32, 32);
            /// // The last 12 columns of the sprite are off the screen.
            /// const visible = sprite.intersection(screen).?;
            /// std.debug.assert(visible.eql(ui.rect(300, 100, 20, 32)));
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
            /// // Test if a shot hits an enemy.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const shot = ui.rect(48, 10, 4, 4);
            /// const enemy = ui.rect(50, 0, 16, 16);
            /// std.debug.assert(shot.intersects(enemy));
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
            /// // An object moved. Find one area to redraw that has its old and new positions.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const before = ui.rect(10, 10, 20, 20);
            /// const after = ui.rect(25, 15, 20, 20);
            /// const dirty = before.unionWith(after);
            /// std.debug.assert(dirty.eql(ui.rect(10, 10, 35, 25)));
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
            /// // Do the layout again only if the window moved or changed size.
            /// const ui = stdx.math.Geometry(i32, .{});
            /// const last = ui.rect(0, 0, 800, 600);
            /// const current = ui.rect(20, 0, 800, 600);
            /// // The size is the same, but the origin is not.
            /// std.debug.assert(!current.eql(last));
            /// ```
            pub fn eql(
                /// The first rectangle.
                a: Rect,
                /// The second rectangle.
                b: Rect,
            ) bool {
                return a.origin.eql(b.origin) and a.size.eql(b.size);
            }

            /// Makes a rectangle from four numbers, to shorten the code that makes many.
            ///
            /// Returns the rectangle.
            fn make(
                /// The position of the left edge.
                x: T,
                /// The other position of the corner, on the y axis.
                y: T,
                /// The size along the x axis.
                width: T,
                /// The size along the y axis.
                height: T,
            ) Rect {
                return .{ .origin = .{ .x = x, .y = y }, .size = .{ .width = width, .height = height } };
            }
        };

        /// Short for `Rect.init`. Returns the rectangle.
        ///
        /// Stops the program if `negative_size` is `.assert` and the width or the height is
        /// less than 0 or NaN.
        ///
        /// ```zig
        /// // Make the rectangle of one cell in a grid of 32 by 32 cells.
        /// const ui = stdx.math.Geometry(i32, .{});
        /// const column = 3;
        /// const row = 2;
        /// const cell = ui.rect(column * 32, row * 32, 32, 32);
        /// std.debug.assert(cell.eql(ui.rect(96, 64, 32, 32)));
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

        /// Tells if `value` is between two edges. The `edges` option decides if a value at
        /// `end` is inside: `.closed` says yes, and `.half_open` says no.
        ///
        /// Returns `true` when `value` is inside.
        fn within(
            /// The position to test.
            value: T,
            /// The first edge. It is always inside.
            start: T,
            /// The last edge.
            end: T,
        ) bool {
            return switch (options.edges) {
                .half_open => value >= start and value < end,
                .closed => value >= start and value <= end,
            };
        }

        /// Divides by 2. A whole number rounds towards zero, so the half of 5 is 2.
        ///
        /// Returns the half.
        fn half(
            /// The number to divide.
            value: T,
        ) T {
            return switch (@typeInfo(T)) {
                .float => value / 2,
                // lint:allow switch_else: all other types are whole numbers here.
                else => @divTrunc(value, 2),
            };
        }

        /// Tells if two values are equal. For floats, a difference up to the `tolerance`
        /// option counts as equal, because float results are seldom exact.
        ///
        /// Returns `true` when they are equal.
        fn near(
            /// The first value.
            a: T,
            /// The second value.
            b: T,
        ) bool {
            return switch (@typeInfo(T)) {
                // `a == b` first: the difference of two equal infinities is not a number.
                .float => a == b or @abs(a - b) <= options.tolerance,
                // lint:allow switch_else: all other types are whole numbers here.
                else => a == b,
            };
        }
    };
}
