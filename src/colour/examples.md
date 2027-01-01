# Examples of stdx.colour

Each block is a complete test. `zig build test` compiles and runs it.

## Check a theme from a person

A person gives two colours. The text must be possible to read.

```zig
const std = @import("std");
const stdx = @import("stdx");

const Theme = struct { text: stdx.colour.Rgb, background: stdx.colour.Rgb };

fn check(theme: Theme) error{LowContrast}!void {
    // WCAG asks for 4.5 or more for normal text.
    if (theme.text.contrast(theme.background) < 4.5) return error.LowContrast;
}

test "check a theme from a person" {
    const dark: Theme = .{ .text = .white, .background = try .parse("#202020") };
    try check(dark);

    const faint: Theme = .{ .text = try .parse("#777"), .background = try .parse("#666") };
    try std.testing.expectError(error.LowContrast, check(faint));
}
```

## Show a colour on an old terminal

Put a half-clear colour on the background. Then take the nearest terminal colour.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "show a colour on an old terminal" {
    const background: stdx.colour.Rgb = .black;
    const highlight: stdx.colour.Rgba = try .parse("#ff880080");
    // A terminal cell has no transparency.
    const shown = highlight.over(background);

    var buffer: [7]u8 = undefined;
    const text = try std.fmt.bufPrint(&buffer, "{f}", .{shown});
    try std.testing.expectEqualStrings("#804400", text);

    // For 256 colours, and for 16 colours.
    try std.testing.expect(shown.toIndexed() >= 16);
    _ = shown.toBasic();
}
```

## Make a gradient

Mix two colours in equal steps.

```zig
const std = @import("std");
const stdx = @import("stdx");

test "make a gradient" {
    const from: stdx.colour.Rgb = try .parse("#ff0000");
    const to: stdx.colour.Rgb = try .parse("#0000ff");

    var steps: [5]stdx.colour.Rgb = undefined;
    for (&steps, 0..) |*step, index| {
        step.* = from.mix(to, @as(f32, @floatFromInt(index)) / (steps.len - 1));
    }
    // The ends do not change.
    try std.testing.expectEqual(from, steps[0]);
    try std.testing.expectEqual(to, steps[4]);
}
```
