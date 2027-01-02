# stdx.grammars.svg

SVG files as a tree, an SVG writer, and the values that SVG keeps in its
attributes.

## When to use it

- You draw or change the paths, colours and transforms of an SVG file.
- You make a drawing or a chart as SVG.
- You have a `d`, `transform`, `viewBox` or `fill` value as text.

To read or write the XML of a file yourself, use `stdx.grammars.xml`.

## What is in it

### Document

- `Document`: the elements of a file, with `tag`, `elements`, `attribute`,
  `property`, `shape` and `viewBox`.
- `Shape`, with `Rectangle`, `Circle`, `Ellipse` and `Line`: the geometry of a
  basic shape.

### Writer

- `Writer`: `begin`, `group`, `end`, `rect`, `circle`, `ellipse`, `line`,
  `polyline`, `polygon`, `path`, `text` and `title`.
- `Root`: the `viewBox` and the size of the drawing.
- `Properties`: `id`, `class`, `fill`, `stroke`, `stroke_width`, `opacity`,
  `transform` and `style`.

### Path data

- `PathData`: the `d` attribute, one command at a time.
- `Command` and `Step`: a command, and whether its points are relative.
- `Cubic`, `SmoothCubic`, `Quadratic` and `Arc`: the numbers of the curves.
- `PathError`: why path data cannot be read on.

### Transforms

- `Transforms`: the `transform` attribute, one function at a time.
- `parseTransform`: the one `Matrix` of a whole list.
- `Transform`, `Translate`, `Scale` and `Rotate`: one function.
- `TransformError`: why a `transform` cannot be read.

### Colours

- `Paint`: the value of `fill` or `stroke`.
- `parseColour`: a colour as `#` digits, a name, `rgb()` or `hsl()`.
- `PaintError` and `ColourError`: why a text was no paint or no colour.

### Other values

- `ViewBox`, and `Length` with its `Unit`.
- `Points` of `polyline` and `polygon`, with `PointsError`.
- `Style` and `Declaration`: the `name: value` pairs of `style`.
- `Point` and `Rect`: the shapes of `stdx.math.Geometry` with `f32`.

## Defaults

- `ViewBox.x` and `ViewBox.y`: 0.
- `Length.unit`: `.none`, a unit of the drawing.
- `Step.is_relative`: `false`.
- `Length.pixels` takes 96 pixels for an inch.

## Behaviour

The writer:

- It writes on a `stdx.grammars.xml.Writer`, which sets the indent and the
  memory. It needs room for 16 attributes.
- It does not allocate.
- It escapes text. It checks each value first, and a refused call writes nothing.
- A number that is not finite is `error.NotFinite`.
- A negative size or line width is `error.NegativeSize`.
- The first command of a path is a move, or else it is `error.InvalidPath`.
- `end` of the `<svg>` element also ends the XML document.
- For an element that `Writer` has no function for, use the XML writer.

The reader:

- Only `Document` allocates. It points into your input, so keep the input.
- `Document.property` takes the pair of `style`, and else the attribute. It does
  not take a value from a parent element.
- `Document.shape` gives numbers in units of the drawing. It changes `mm`, `in`
  and the other fixed units. `%`, `em` and `ex` are `error.UnsupportedLength`.
- `Document.shape` refuses a negative width, height or radius with
  `error.NegativeSize`.
- Each value is plain text. Decode an attribute with `stdx.grammars.xml.decode`
  first.
- A value that has `parse` also has `format`, and reads back what it writes.
- `PathData` gives each command before an error, as SVG says. A browser draws them.
- A number that follows a command repeats it. After a move, it is a line.
- `Style` reads CSS: it knows comments, quotes, `\` escapes and `!important`. It
  skips a part with no `:`, with no name or with no value. A comment in the
  middle of a value stays.
- `Document.property` ignores the case of a name in `style`.
- `parseTransform` refuses a list whose matrix does not fit in `f32`. The matrix
  of one `Transform` can have infinite numbers.
- `scale(2)` has `y` also. `translate(1)` has a `y` of 0.
- The functions of a `transform` apply from the right.
- The numbers are `f32`. A number that `f32` cannot hold is an error.
- `format` does not check for numbers that are not finite. Do not give it one.

## Design

Each value is a small reader over a slice, so a program pays only for what it
reads.

`PathData` reads with `stdx.syntax.Cursor` and not with `stdx.syntax.Lexer`. The
meaning of `011` depends on its place. It can be the two flags of an arc and the
start of a number.

SVG numbers have forms that `stdx.fmt.parseFloat` refuses, such as `.5` and `+5`.
Thus this module scans its own numbers.

## Limits

- The module does not draw.
- `Document` does not follow `<use>`, and does not read `<style>` elements or
  gradients.
- `PathData` does not turn relative points into absolute points.
- `Paint` refuses a second colour after `url(…)`.
- The colour functions of CSS after `hsl()`, such as `lab()` and `oklch()`, are
  errors.
- `PathData` accepts a negative radius of an arc. A program that draws takes its
  absolute value.
