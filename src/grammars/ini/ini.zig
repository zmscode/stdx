//! INI files into a struct, and a struct into an INI file.
//!
//! The overview of the module is in `docs/ini.md`, beside this file.
//!
//! ```zig
//! const Settings = struct { name: []const u8, server: struct { port: u16 = 80 } = .{} };
//!
//! const settings = try stdx.grammars.ini.parse(Settings, arena, "name = demo\n[server]\nport = 81", .{});
//! ```

const reader = @import("reader.zig");
const writer = @import("writer.zig");

/// The options of `parse`.
pub const Options = reader.Options;
/// Why `parse` refused a text.
pub const ParseError = reader.ParseError;
/// Reads an INI text into a struct.
pub const parse = reader.parse;
/// The longest text of one value that `write` formats, in bytes.
pub const value_len_max = writer.value_len_max;
/// Writes a struct as an INI text.
pub const write = writer.write;
/// Why `write` refused a struct.
pub const WriteError = writer.WriteError;
