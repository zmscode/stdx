# stdx.colour

Colours: hex text, mixing, contrast and the nearest terminal colour.

## When to use it

- A person gives a colour in a flag or a file, such as `#ff8800`.
- You make a theme, and a test must show that its text is possible to read.
- You mix two colours for a gradient.
- A terminal shows only 256 or 16 colours.

## What is in it

### Colours

- `Rgb`: red, green and blue parts. Use it to read, write, mix and compare colours.
- `Rgba`: a colour with an alpha part, which you can put on a background.
- `BasicColour`: the 16 colours of each colour terminal.
- `Oklab`: a colour space in which equal distances look equal.

### Terminal colours

- `Rgb.toIndexed`: the nearest of the 256 colours.
- `Rgb.toBasic`: the nearest of the 16 colours.
- `Rgb.fromIndexed`: the parts of one of the 256 colours.
- `BasicColour.rgb`: the parts of one of the 16 colours.

## Example

```zig
const Theme = struct { text: stdx.colour.Rgb, background: stdx.colour.Rgb };

// Refuse a theme that a person cannot read.
fn check(theme: Theme) error{LowContrast}!void {
    if (theme.text.contrast(theme.background) < 4.5) return error.LowContrast;
}
```

## Defaults

- `Rgba.a`: 255, which covers all. Set the field, or give alpha digits to
  `Rgba.parse`.

## Design

`mix` works in OKLab. A mix of the sRGB parts makes some gradients dark or grey
in the middle. `stdx.Io.Terminal` uses `Rgb` and `BasicColour` from here.

A terminal cell has no transparency, so `Rgba.over` gives the `Rgb` to show. HSV
and HSL are not here, because no program needs them yet.

## Limits

- A `stdx.Io.Terminal.Screen` changes a colour to one that the terminal shows.
  The functions that write to a `std.Io.Terminal` do not. There, use
  `stdx.Io.Terminal.ColourDepth.reduce`.
- The 16 basic colours are different on each computer. The values are those of
  xterm.
