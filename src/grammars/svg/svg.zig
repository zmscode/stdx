//! SVG: its files as a tree, a writer, and the values of its attributes.
//!
//! The overview of the module is in `docs/svg.md`, beside this file.
//!
//! ```zig
//! var path: stdx.grammars.svg.PathData = .init("M0 0L10 5z");
//! while (try path.next()) |step| try draw(step);
//! const fill: stdx.grammars.svg.Paint = try .parse("rebeccapurple");
//! ```

const paint = @import("paint.zig");
const path = @import("path.zig");
const shapes = @import("shapes.zig");
const transform = @import("transform.zig");
const values = @import("values.zig");

// docs:context const draw = struct { fn call(_: anytype) !void {} }.call;

/// A part of an ellipse, in path data.
pub const Arc = path.Arc;
/// A `<circle>`.
pub const Circle = shapes.Circle;
/// Why a text is not a colour.
pub const ColourError = paint.ColourError;
/// One command of path data.
pub const Command = path.Command;
/// A curve with two control points.
pub const Cubic = path.Cubic;
/// One `name: value` pair of a `style`.
pub const Declaration = values.Declaration;
/// An SVG file as a tree.
pub const Document = @import("Document.zig");
/// An `<ellipse>`.
pub const Ellipse = shapes.Ellipse;
/// A number with a unit.
pub const Length = values.Length;
/// A `<line>`.
pub const Line = shapes.Line;
/// A transform as a matrix of 3 by 3.
pub const Matrix = transform.Matrix;
/// The value of `fill` or `stroke`.
pub const Paint = paint.Paint;
/// Why a text is not a paint.
pub const PaintError = paint.PaintError;
/// Reads a colour of SVG.
pub const parseColour = paint.parseColour;
/// Gives the one matrix of a `transform` list.
pub const parseTransform = transform.parseTransform;
/// Reads path data, one command at a time.
pub const PathData = path.PathData;
/// Why path data cannot be read on.
pub const PathError = path.PathError;
/// A point. Its `y` goes down.
pub const Point = path.Point;
/// The properties that `Writer` puts on an element.
pub const Properties = @import("Writer.zig").Properties;
/// The `points` attribute, one point at a time.
pub const Points = values.Points;
/// Why a list of points cannot be read on.
pub const PointsError = values.PointsError;
/// A curve with one control point.
pub const Quadratic = path.Quadratic;
/// A rectangle. Its `y` goes down.
pub const Rect = values.Rect;
/// A `<rect>`.
pub const Rectangle = shapes.Rectangle;
/// A turn round a point.
pub const Rotate = transform.Rotate;
/// What `Writer` puts on the `<svg>` element.
pub const Root = @import("Writer.zig").Root;
/// A change of size.
pub const Scale = transform.Scale;
/// One basic shape of a document.
pub const Shape = shapes.Shape;
/// A curve with a mirrored first control point.
pub const SmoothCubic = path.SmoothCubic;
/// A command as the path data has it.
pub const Step = path.Step;
/// The declarations of a `style` attribute.
pub const Style = values.Style;
/// One function of a `transform`.
pub const Transform = transform.Transform;
/// Why a `transform` cannot be read.
pub const TransformError = transform.TransformError;
/// The functions of a `transform`, one at a time.
pub const Transforms = transform.Transforms;
/// A move of the origin.
pub const Translate = transform.Translate;
/// The unit of a length.
pub const Unit = values.Unit;
/// The `viewBox` attribute.
pub const ViewBox = values.ViewBox;
/// Writes SVG as it goes.
pub const Writer = @import("Writer.zig");
