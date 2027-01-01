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

### Text, mixing and contrast

- `Rgb.parse` and `Rgba.parse`: read a colour that starts with `#`.
- `Rgb.format` and `Rgba.format`: write a colour as `#` text, with `{f}`.
- `Rgb.ParseError`: the text is not a colour.
- `Rgb.mix`: the colour between two colours.
- `Rgb.luminance`: how light a colour looks.
- `Rgb.contrast`: how well a person can read one colour on another.
- `Rgba.over`: the colour that a person sees on a background.
- `Oklab.fromRgb` and `Oklab.toRgb`: change between sRGB and OKLab.

### Terminal colours

- `Rgb.toIndexed`: the nearest of the 256 colours.
- `Rgb.toBasic`: the nearest of the 16 colours.
- `Rgb.fromIndexed`: the parts of one of the 256 colours.
- `BasicColour.rgb`: the parts of one of the 16 colours.

## Defaults

- `Rgba.a`: 255, which covers all. Set the field, or give alpha digits to
  `Rgba.parse`.

## Configuration

This module reads no `config.zon` key and has no build option. The caller gives
each setting in the code.

## Behaviour

- Memory: the module does not allocate. Each colour is a value.
- Threads: the module has no global state.
- Preconditions: `Rgb.mix` asserts that `amount` is from 0 to 1.
- Range: `Oklab.toRgb` limits each part to 0 to 255.
- Cost: `toBasic` compares the colour with all 16 colours in OKLab. For many
  cells of one colour, keep the result.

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
