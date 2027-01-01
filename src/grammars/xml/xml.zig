//! XML, as far as SVG and most data files use it.
//!
//! The overview of the module is in `docs/xml.md`, beside this file.
//!
//! ```zig
//! var open: [32][]const u8 = undefined;
//! var reader: stdx.grammars.xml.Reader = .init("<a b='1'/>", .{ .open = &open }, .{});
//! const start = (try reader.next()).?.element_start;
//! ```

const decoding = @import("decode.zig");
const tag = @import("tag.zig");

/// One attribute of a start tag.
pub const Attribute = tag.Attribute;
/// The attributes of one tag, one at a time.
pub const Attributes = tag.Attributes;
/// Writes the text that a part of the file stands for.
pub const decode = decoding.decode;
/// Gives the text that a part of the file stands for.
pub const decodeAlloc = decoding.decodeAlloc;
/// Why a text cannot be decoded.
pub const DecodeError = decoding.DecodeError;
/// Where a text is in the file, which decides what `decode` changes.
pub const Decoding = decoding.Decoding;
/// A whole document as a tree.
pub const Document = @import("Document.zig");
/// The start tag of an element.
pub const Element = tag.Element;
/// Reads an XML text, one event at a time.
pub const Reader = @import("Reader.zig");
/// Writes XML as it goes.
pub const Writer = @import("Writer.zig");
