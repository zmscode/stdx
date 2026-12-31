//! The settings of a program that uses `stdx`, and the default `config.zon`.
//! See config.md.

const std = @import("std");
const Io = std.Io;
const zon = @import("../zon/zon.zig");

/// What `config.zon` can set. A setting that the file leaves out keeps its default.
pub const Config = struct {
    /// For `stdx.flags.Options.assignment_separator`.
    assignment_separator: u8 = '=',
    /// For `stdx.log.setLevel`.
    log_level: std.log.Level = .info,
};

/// The text of a new `config.zon`. Each setting is a comment with its default.
pub const default_zon =
    \\// Each setting shows its default. To change one, remove its `//` and edit it.
    \\.{
    \\    // The byte between the name of a flag and its value, as in `--port=8080`.
    \\    // .assignment_separator = '=',
    \\
    \\    // The least important level to log: .err, .warn, .info or .debug.
    \\    // .log_level = .info,
    \\}
    \\
;

/// Makes a `config.zon` with `default_zon`. It does not replace a file.
///
/// ```
/// try stdx.config.writeDefault(io, .cwd(), "config.zon");
/// ```
pub fn writeDefault(io: Io, dir: Io.Dir, path: []const u8) zon.CreateError!void {
    try zon.writeTemplate(io, dir, path, default_zon);
}
