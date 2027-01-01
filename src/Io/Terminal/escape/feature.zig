//! Things that a terminal does only when a program asks. A terminal that does not
//! know one ignores the request.
//!
//! ```zig
//! try stdx.Io.Terminal.enableFeature(terminal, .focus);
//! defer stdx.Io.Terminal.disableFeature(terminal, .focus) catch {};
//! ```

/// What a program can ask for.
///
/// ```zig
/// try stdx.Io.Terminal.enableFeature(terminal, .colour_scheme);
/// defer stdx.Io.Terminal.disableFeature(terminal, .colour_scheme) catch {};
/// ```
pub const Feature = enum {
    /// `.focus` events when the window gets or loses the focus (mode 1004).
    focus,
    /// `.colour_scheme` events: one at once, and one at each change (mode 2031).
    colour_scheme,
    /// `.resize` events through the input, also where there is no signal, such
    /// as through some remote connections (mode 2048).
    resize_reports,
    /// The terminal counts a joined emoji as one character of 2 cells, as
    /// `textWidth` does (mode 2027).
    graphemes,

    /// Gives the escape code that asks for the feature.
    ///
    /// ```zig
    /// try writer.writeAll(stdx.Io.Terminal.Feature.focus.enableCode());
    /// ```
    ///
    /// Returns the code.
    pub fn enableCode(
        /// The feature.
        feature: Feature,
    ) []const u8 {
        return switch (feature) {
            .focus => "\x1b[?1004h",
            // Also asks for the scheme that the terminal has now.
            .colour_scheme => "\x1b[?2031h\x1b[?996n",
            .resize_reports => "\x1b[?2048h",
            .graphemes => "\x1b[?2027h",
        };
    }

    /// Gives the escape code that stops the feature.
    ///
    /// ```zig
    /// try writer.writeAll(stdx.Io.Terminal.Feature.focus.disableCode());
    /// ```
    ///
    /// Returns the code.
    pub fn disableCode(
        /// The feature.
        feature: Feature,
    ) []const u8 {
        return switch (feature) {
            .focus => "\x1b[?1004l",
            .colour_scheme => "\x1b[?2031l",
            .resize_reports => "\x1b[?2048l",
            .graphemes => "\x1b[?2027l",
        };
    }
};
