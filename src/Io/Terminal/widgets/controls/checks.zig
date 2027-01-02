//! Checks of typed text. Each one gives a message to show, or `null` when the
//! text passes.
//!
//! ```zig
//! field.draw(area, .{ .message = stdx.Io.Terminal.checks.email(field.text()) });
//! ```

const std = @import("std");

// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var field: stdx.Io.Terminal.TextField = undefined;

/// Passes a text that is not empty and not only spaces.
///
/// Returns the message, or `null`.
///
/// ```zig
/// const message = stdx.Io.Terminal.checks.required("  "); // "enter a value"
/// ```
pub fn required(
    /// The typed text.
    text: []const u8,
) ?[]const u8 {
    return if (std.mem.trim(u8, text, " \t").len == 0) "enter a value" else null;
}

/// Passes a text that looks like an email address: one `@`, a name before it, and
/// a domain with a dot after it, with no spaces. Only a message to the address
/// shows that it exists.
///
/// Returns the message, or `null`.
///
/// ```zig
/// const message = stdx.Io.Terminal.checks.email("ada@example.com"); // null
/// ```
pub fn email(
    /// The typed text.
    text: []const u8,
) ?[]const u8 {
    const message = "enter an email address, such as name@example.com";
    const at = std.mem.findScalar(u8, text, '@') orelse return message;
    const domain = text[at + 1 ..];
    if (at == 0 or std.mem.findScalar(u8, domain, '@') != null) return message;
    for (text) |byte| {
        if (byte <= ' ') return message;
    }
    // A dot inside the domain, and no empty part.
    if (std.mem.findScalar(u8, domain, '.') == null) return message;
    var parts = std.mem.splitScalar(u8, domain, '.');
    while (parts.next()) |part| {
        if (part.len == 0) return message;
    }

    return null;
}

/// Passes a whole number of 0 or more that a `u64` holds.
///
/// Returns the message, or `null`.
///
/// ```zig
/// const message = stdx.Io.Terminal.checks.wholeNumber("-1"); // "give a whole number"
/// ```
pub fn wholeNumber(
    /// The typed text.
    text: []const u8,
) ?[]const u8 {
    const message = "give a whole number";
    if (text.len == 0) return message;
    for (text) |byte| {
        if (!std.ascii.isDigit(byte)) return message;
    }
    _ = std.fmt.parseInt(u64, text, 10) catch return "the number is too large";

    return null;
}
