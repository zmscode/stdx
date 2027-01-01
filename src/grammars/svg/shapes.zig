//! The basic shapes of SVG, in units of the drawing.

const values = @import("values.zig");

/// A `<rect>`, which can have round corners.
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
pub const Circle = struct {
    /// The `x` of the centre.
    cx: f32 = 0,
    /// The `y` of the centre.
    cy: f32 = 0,
    /// The radius.
    r: f32,
};

/// An `<ellipse>`.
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
