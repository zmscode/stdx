//! The shape of the mouse pointer, such as a hand above a button. A terminal that
//! cannot change it ignores the request. kitty, Ghostty, iTerm2, foot, WezTerm and
//! xterm document it (OSC 22).
//!
//! ```zig
//! // In each frame of a `Screen`:
//! if (button.locate(mouse_position) != null) screen.pointer = .pointer;
//! ```

// docs:context var button: stdx.Io.Terminal.Region = undefined;
// docs:context var mouse_position: stdx.Io.Terminal.Position = undefined;
// docs:context var screen: stdx.Io.Terminal.Screen = undefined;

/// A shape, by its CSS name.
///
/// ```zig
/// // A hand above a button, in each frame of a `Screen`.
/// if (button.locate(mouse_position) != null) screen.pointer = .pointer;
/// ```
pub const Pointer = enum {
    /// The usual shape of the terminal.
    default,
    /// A hand, for a thing to click.
    pointer,
    /// An I-beam, for text.
    text,
    /// An open hand, for a thing to drag.
    grab,
    /// A closed hand, while the user drags it.
    grabbing,
    /// A border that moves to the left and right.
    col_resize,
    /// A border that moves up and down.
    row_resize,
    /// A cross, to draw.
    crosshair,
    /// A thing that the user cannot use.
    not_allowed,
    /// The program is busy.
    wait,

    /// Gives the escape code of the shape.
    ///
    /// ```zig
    /// try writer.writeAll(stdx.Io.Terminal.Pointer.pointer.code());
    /// ```
    ///
    /// Returns the code.
    pub fn code(
        /// The shape.
        shape: Pointer,
    ) []const u8 {
        return switch (shape) {
            .default => "\x1b]22;default\x1b\\",
            .pointer => "\x1b]22;pointer\x1b\\",
            .text => "\x1b]22;text\x1b\\",
            .grab => "\x1b]22;grab\x1b\\",
            .grabbing => "\x1b]22;grabbing\x1b\\",
            .col_resize => "\x1b]22;col-resize\x1b\\",
            .row_resize => "\x1b]22;row-resize\x1b\\",
            .crosshair => "\x1b]22;crosshair\x1b\\",
            .not_allowed => "\x1b]22;not-allowed\x1b\\",
            .wait => "\x1b]22;wait\x1b\\",
        };
    }
};
