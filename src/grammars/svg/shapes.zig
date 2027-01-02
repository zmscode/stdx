//! The basic shapes of SVG, in units of the drawing.

const values = @import("values.zig");

// docs:context const point: stdx.grammars.svg.Point = .{ .x = 1, .y = 1 };

// docs:context var svg: stdx.grammars.svg.Writer = undefined;

/// A `<rect>`, which can have round corners.
///
/// ```zig
/// // A card with round corners.
/// const card: stdx.grammars.svg.Rectangle = .{ .width = 80, .height = 50, .rx = 4, .ry = 4 };
/// const area = card.bounds();
/// ```
pub const Rectangle = struct {
    /// The left edge.
    x: f32 = 0,
    /// The top edge.
    y: f32 = 0,
    /// The width.
    width: f32,
    /// The height.
    height: f32,
    /// The horizontal radius of the corners.
    rx: f32 = 0,
    /// The vertical radius of the corners.
    ry: f32 = 0,

    /// Gives the shape without its corners.
    ///
    /// ```zig
    /// const is_inside = rectangle.bounds().contains(point);
    /// ```
    ///
    /// Returns the rectangle. Its width and height must not be negative.
    pub fn bounds(
        /// The shape.
        shape: Rectangle,
    ) values.Rect {
        return .init(shape.x, shape.y, shape.width, shape.height);
    }
};

/// A `<circle>`.
///
/// ```zig
/// const dot: stdx.grammars.svg.Circle = .{ .cx = 12, .cy = 12, .r = 3 };
/// try svg.circle(dot, .{});
/// ```
pub const Circle = struct {
    /// The `x` of the centre.
    cx: f32 = 0,
    /// The `y` of the centre.
    cy: f32 = 0,
    /// The radius.
    r: f32,
};

/// An `<ellipse>`.
///
/// ```zig
/// const shadow: stdx.grammars.svg.Ellipse = .{ .cx = 12, .cy = 20, .rx = 8, .ry = 2 };
/// try svg.ellipse(shadow, .{});
/// ```
pub const Ellipse = struct {
    /// The `x` of the centre.
    cx: f32 = 0,
    /// The `y` of the centre.
    cy: f32 = 0,
    /// The horizontal radius.
    rx: f32,
    /// The vertical radius.
    ry: f32,
};

/// A `<line>`.
///
/// ```zig
/// const axis: stdx.grammars.svg.Line = .{ .y1 = 20, .x2 = 100, .y2 = 20 };
/// try svg.line(axis, .{ .stroke = .current_colour });
/// ```
pub const Line = struct {
    /// The `x` of the start.
    x1: f32 = 0,
    /// The `y` of the start.
    y1: f32 = 0,
    /// The `x` of the end.
    x2: f32 = 0,
    /// The `y` of the end.
    y2: f32 = 0,
};

/// One basic shape of a document.
///
/// ```zig
/// const shape: stdx.grammars.svg.Shape = .{ .circle = .{ .r = 5 } };
/// switch (shape) {
///     .circle => |round| std.log.info("radius {d}", .{round.r}),
///     .rect, .ellipse, .line, .polyline, .polygon, .path => {},
/// }
/// ```
pub const Shape = union(enum) {
    /// A `<rect>`.
    rect: Rectangle,
    /// A `<circle>`.
    circle: Circle,
    /// An `<ellipse>`.
    ellipse: Ellipse,
    /// A `<line>`.
    line: Line,
    /// The `points` of a `<polyline>`. Read them with `Points`.
    polyline: []const u8,
    /// The `points` of a `<polygon>`. Read them with `Points`.
    polygon: []const u8,
    /// The `d` of a `<path>`. Read it with `PathData`.
    path: []const u8,
};
