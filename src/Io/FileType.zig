//! The type of a file, from its name or from its first bytes.
//!
//! ```zig
//! const kind = stdx.Io.FileType.fromPath("photos/cat.JPG") orelse return error.UnknownType;
//! if (kind.category() == .image) try writer.print("content-type: {s}\n", .{kind.mediaType()});
//! ```
//!
//! The list has the common types only. It does not try to have them all.

const std = @import("std");

// docs:context var kind: stdx.Io.FileType = undefined;
// docs:context var file: std.Io.File = undefined;

/// A common type of file.
///
/// ```zig
/// const kind: stdx.Io.FileType = .png;
/// const usual = kind.extensions()[0]; // "png"
/// ```
pub const FileType = enum {
    /// PNG picture.
    png,
    /// JPEG picture.
    jpeg,
    /// GIF picture.
    gif,
    /// WebP picture.
    webp,
    /// SVG drawing, which is XML text.
    svg,
    /// Windows bitmap.
    bmp,
    /// TIFF picture.
    tiff,
    /// AVIF picture.
    avif,
    /// HEIC picture, such as from a telephone camera.
    heic,
    /// Windows icon.
    ico,
    /// MP3 sound.
    mp3,
    /// WAV sound.
    wav,
    /// FLAC sound.
    flac,
    /// Ogg sound.
    ogg,
    /// MPEG-4 sound.
    m4a,
    /// MPEG-4 video.
    mp4,
    /// QuickTime video.
    mov,
    /// WebM video.
    webm,
    /// Matroska video.
    mkv,
    /// AVI video.
    avi,
    /// Plain text.
    txt,
    /// Markdown text.
    markdown,
    /// HTML page.
    html,
    /// PDF document.
    pdf,
    /// Word document, which is a ZIP file.
    docx,
    /// Excel workbook, which is a ZIP file.
    xlsx,
    /// PowerPoint presentation, which is a ZIP file.
    pptx,
    /// ZIP archive.
    zip,
    /// gzip compressed bytes.
    gzip,
    /// tar archive.
    tar,
    /// Zstandard compressed bytes.
    zstd,
    /// XZ compressed bytes.
    xz,
    /// bzip2 compressed bytes.
    bzip2,
    /// 7-Zip archive.
    seven_zip,
    /// Zig source.
    zig,
    /// C source or header.
    c,
    /// C++ source or header.
    cpp,
    /// Rust source.
    rust,
    /// Go source.
    go,
    /// Python source.
    python,
    /// JavaScript source.
    javascript,
    /// TypeScript source.
    typescript,
    /// Shell script.
    shell,
    /// CSS style sheet.
    css,
    /// JSON values.
    json,
    /// ZON values.
    zon,
    /// TOML settings.
    toml,
    /// YAML values.
    yaml,
    /// XML document.
    xml,
    /// Comma separated values.
    csv,
    /// SQLite database.
    sqlite,
    /// TrueType font.
    ttf,
    /// OpenType font.
    otf,
    /// Web font.
    woff,
    /// Web font, version 2.
    woff2,
    /// WebAssembly module.
    wasm,
    /// ELF program, such as on Linux.
    elf,
    /// Mach-O program of one architecture, such as on macOS.
    macho,
    /// Windows program (PE).
    exe,

    /// What a file of a type holds. Each type has one category.
    ///
    /// ```zig
    /// // Accept pictures only.
    /// const is_picture = kind.category() == .image;
    /// ```
    pub const Category = enum {
        /// A picture.
        image,
        /// Sound only.
        audio,
        /// Moving pictures, usually with sound.
        video,
        /// Text or pages that a person reads.
        document,
        /// Other files in one file, or compressed bytes.
        archive,
        /// Source text of a program.
        code,
        /// Values that a program reads.
        data,
        /// The shapes of letters.
        font,
        /// A program that a system or a runtime runs.
        executable,
    };

    /// The most bytes that `fromBytes` reads. Read this many from the start of a file.
    ///
    /// ```zig
    /// var head: [stdx.Io.FileType.head_len_max]u8 = undefined;
    /// ```
    pub const head_len_max = 262;

    /// Finds the type from the extension of a file name. Letter case has no effect.
    ///
    /// ```zig
    /// const kind = stdx.Io.FileType.fromPath("C:\\photos\\cat.JPG"); // .jpeg
    /// ```
    ///
    /// Returns null when the name has no extension, or one that is not in the list.
    /// A name such as `.zig` is a hidden file with no extension. Only the last
    /// extension counts, so `a.tar.gz` is `.gzip`.
    pub fn fromPath(
        /// A path or a file name. `/` and `\` are both separators.
        path: []const u8,
    ) ?FileType {
        const start = if (std.mem.findLastAny(u8, path, "/\\")) |index| index + 1 else 0;
        const name = path[start..];
        const dot = std.mem.findScalarLast(u8, name, '.') orelse return null;
        if (dot == 0) return null;

        return fromExtension(name[dot + 1 ..]);
    }

    /// Finds the type from an extension. Letter case has no effect.
    ///
    /// ```zig
    /// const kind = stdx.Io.FileType.fromExtension("yml"); // .yaml
    /// ```
    ///
    /// Returns null when the extension is not in the list. An extension that two
    /// types use gives one of them: `ts` is `.typescript`, not MPEG video, and
    /// `h` is `.c`, not `.cpp`.
    pub fn fromExtension(
        /// The extension, with or without its dot.
        extension: []const u8,
    ) ?FileType {
        const wanted = if (std.mem.startsWith(u8, extension, ".")) extension[1..] else extension;
        for (std.enums.values(FileType)) |kind| {
            for (kind.extensions()) |each| {
                if (std.ascii.eqlIgnoreCase(each, wanted)) return kind;
            }
        }

        return null;
    }

    /// Finds the type from the magic number, which is a fixed mark near the start
    /// of a file. Use it when the name is missing or can be wrong.
    ///
    /// ```zig
    /// var head: [stdx.Io.FileType.head_len_max]u8 = undefined;
    /// const len = try file.readPositionalAll(io, &head, 0);
    /// const kind = stdx.Io.FileType.fromBytes(head[0..len]); // .png
    /// ```
    ///
    /// Returns null when no mark matches. Most text types have no mark, such as
    /// `.zig` and `.json`. A container gives its own type: a `.docx` file gives
    /// `.zip`. An SVG file that starts with `<?xml ` gives `.xml`. A match does not
    /// show that the rest of the file is correct.
    pub fn fromBytes(
        /// The start of the file. Bytes after `head_len_max` have no effect.
        head: []const u8,
    ) ?FileType {
        for (std.enums.values(FileType)) |kind| {
            for (table.get(kind).magic) |signature| {
                if (!signature.matches(head)) continue;
                // WebM is a form of Matroska, with the same first bytes.
                if (kind == .mkv and isWebm(head)) return .webm;

                return kind;
            }
        }

        return null;
    }

    /// Gives the category of the type.
    ///
    /// ```zig
    /// const category = stdx.Io.FileType.flac.category(); // .audio
    /// ```
    pub fn category(
        /// The type.
        kind: FileType,
    ) Category {
        return table.get(kind).category;
    }

    /// Gives the media type (MIME type), such as for a `content-type` header.
    ///
    /// ```zig
    /// const media = stdx.Io.FileType.svg.mediaType(); // "image/svg+xml"
    /// ```
    ///
    /// Returns static text. A type with no registered media type gives the usual one.
    pub fn mediaType(
        /// The type.
        kind: FileType,
    ) []const u8 {
        return table.get(kind).media_type;
    }

    /// Gives the extensions of the type, without dots, in lower case.
    ///
    /// ```zig
    /// const usual = stdx.Io.FileType.jpeg.extensions()[0]; // "jpg"
    /// ```
    ///
    /// Returns static memory with one item or more. The first item is the usual one.
    pub fn extensions(
        /// The type.
        kind: FileType,
    ) []const []const u8 {
        return table.get(kind).extensions;
    }

    /// Tells if a file of the type is text that a person can edit.
    ///
    /// ```zig
    /// const editable = stdx.Io.FileType.svg.isText(); // true, although it is an image
    /// ```
    pub fn isText(
        /// The type.
        kind: FileType,
    ) bool {
        return table.get(kind).text;
    }
};

/// Bytes that a file has at a fixed offset.
const Part = struct {
    /// Bytes from the start of the file.
    offset: usize = 0,
    /// The bytes.
    bytes: []const u8,
};

/// One magic number. All its parts must match.
const Signature = struct {
    /// The first part.
    first: Part,
    /// A second part, for a container that names its contents later.
    second: ?Part = null,

    /// Tells if `head` has all parts of the signature.
    fn matches(
        /// The magic number.
        signature: Signature,
        /// The start of a file.
        head: []const u8,
    ) bool {
        if (!has(head, signature.first)) return false;

        return if (signature.second) |part| has(head, part) else true;
    }

    /// Tells if `head` has the bytes of `part` at its offset.
    fn has(
        /// The start of a file.
        head: []const u8,
        /// The bytes and their offset.
        part: Part,
    ) bool {
        if (head.len < part.offset) return false;

        return std.mem.startsWith(u8, head[part.offset..], part.bytes);
    }
};

/// The facts about one type.
const Info = struct {
    category: FileType.Category,
    media_type: []const u8,
    extensions: []const []const u8,
    text: bool = false,
    magic: []const Signature = &.{},
};

/// Tells if a Matroska header names the document type `webm`, in the first 64
/// bytes.
fn isWebm(
    /// The start of a file.
    head: []const u8,
) bool {
    // The header names the document type near the start.
    const header = head[0..@min(head.len, 64)];

    return std.mem.find(u8, header, "\x42\x82\x84webm") != null;
}

/// Makes a signature of one part at the start of a file.
fn at0(
    /// The bytes of the part.
    comptime bytes: []const u8,
) Signature {
    return .{ .first = .{ .bytes = bytes } };
}

/// A RIFF file names its contents at byte 8.
fn riff(
    /// The four bytes that name the contents, such as `WAVE`.
    comptime form: []const u8,
) Signature {
    return .{ .first = .{ .bytes = "RIFF" }, .second = .{ .offset = 8, .bytes = form } };
}

/// An ISO media file, such as MP4, names its brand at byte 4.
fn brand(
    /// The four bytes of the brand, such as `isom`.
    comptime name: []const u8,
) Signature {
    return .{ .first = .{ .offset = 4, .bytes = "ftyp" ++ name } };
}

/// The facts about each type.
const table: std.enums.EnumArray(FileType, Info) = .init(.{
    .png = .{
        .category = .image,
        .media_type = "image/png",
        .extensions = &.{"png"},
        .magic = &.{at0("\x89PNG\r\n\x1a\n")},
    },
    .jpeg = .{
        .category = .image,
        .media_type = "image/jpeg",
        .extensions = &.{ "jpg", "jpeg" },
        .magic = &.{at0("\xff\xd8\xff")},
    },
    .gif = .{
        .category = .image,
        .media_type = "image/gif",
        .extensions = &.{"gif"},
        .magic = &.{ at0("GIF87a"), at0("GIF89a") },
    },
    .webp = .{
        .category = .image,
        .media_type = "image/webp",
        .extensions = &.{"webp"},
        .magic = &.{riff("WEBP")},
    },
    .svg = .{
        .category = .image,
        .media_type = "image/svg+xml",
        .extensions = &.{"svg"},
        .text = true,
    },
    .bmp = .{
        .category = .image,
        .media_type = "image/bmp",
        .extensions = &.{"bmp"},
        .magic = &.{.{ .first = .{ .bytes = "BM" }, .second = .{ .offset = 6, .bytes = "\x00\x00\x00\x00" } }},
    },
    .tiff = .{
        .category = .image,
        .media_type = "image/tiff",
        .extensions = &.{ "tiff", "tif" },
        .magic = &.{ at0("II*\x00"), at0("MM\x00*") },
    },
    .avif = .{
        .category = .image,
        .media_type = "image/avif",
        .extensions = &.{"avif"},
        .magic = &.{ brand("avif"), brand("avis") },
    },
    .heic = .{
        .category = .image,
        .media_type = "image/heic",
        .extensions = &.{"heic"},
        .magic = &.{ brand("heic"), brand("heix") },
    },
    .ico = .{
        .category = .image,
        .media_type = "image/vnd.microsoft.icon",
        .extensions = &.{"ico"},
        .magic = &.{at0("\x00\x00\x01\x00")},
    },
    .mp3 = .{
        .category = .audio,
        .media_type = "audio/mpeg",
        .extensions = &.{"mp3"},
        .magic = &.{ at0("ID3"), at0("\xff\xfb"), at0("\xff\xf3"), at0("\xff\xf2") },
    },
    .wav = .{
        .category = .audio,
        .media_type = "audio/wav",
        .extensions = &.{"wav"},
        .magic = &.{riff("WAVE")},
    },
    .flac = .{
        .category = .audio,
        .media_type = "audio/flac",
        .extensions = &.{"flac"},
        .magic = &.{at0("fLaC")},
    },
    .ogg = .{
        .category = .audio,
        .media_type = "audio/ogg",
        .extensions = &.{ "ogg", "oga", "opus" },
        .magic = &.{at0("OggS")},
    },
    .m4a = .{
        .category = .audio,
        .media_type = "audio/mp4",
        .extensions = &.{"m4a"},
        .magic = &.{brand("M4A ")},
    },
    .mp4 = .{
        .category = .video,
        .media_type = "video/mp4",
        .extensions = &.{ "mp4", "m4v" },
        .magic = &.{ brand("isom"), brand("iso2"), brand("mp41"), brand("mp42") },
    },
    .mov = .{
        .category = .video,
        .media_type = "video/quicktime",
        .extensions = &.{"mov"},
        .magic = &.{brand("qt  ")},
    },
    .webm = .{
        .category = .video,
        .media_type = "video/webm",
        .extensions = &.{"webm"},
    },
    .mkv = .{
        .category = .video,
        .media_type = "video/matroska",
        .extensions = &.{"mkv"},
        .magic = &.{at0("\x1a\x45\xdf\xa3")},
    },
    .avi = .{
        .category = .video,
        .media_type = "video/x-msvideo",
        .extensions = &.{"avi"},
        .magic = &.{riff("AVI ")},
    },
    .txt = .{
        .category = .document,
        .media_type = "text/plain",
        .extensions = &.{ "txt", "text" },
        .text = true,
    },
    .markdown = .{
        .category = .document,
        .media_type = "text/markdown",
        .extensions = &.{ "md", "markdown" },
        .text = true,
    },
    .html = .{
        .category = .document,
        .media_type = "text/html",
        .extensions = &.{ "html", "htm" },
        .text = true,
    },
    .pdf = .{
        .category = .document,
        .media_type = "application/pdf",
        .extensions = &.{"pdf"},
        .magic = &.{at0("%PDF-")},
    },
    .docx = .{
        .category = .document,
        .media_type = "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        .extensions = &.{"docx"},
    },
    .xlsx = .{
        .category = .document,
        .media_type = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        .extensions = &.{"xlsx"},
    },
    .pptx = .{
        .category = .document,
        .media_type = "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        .extensions = &.{"pptx"},
    },
    .zip = .{
        .category = .archive,
        .media_type = "application/zip",
        .extensions = &.{"zip"},
        .magic = &.{ at0("PK\x03\x04"), at0("PK\x05\x06") },
    },
    .gzip = .{
        .category = .archive,
        .media_type = "application/gzip",
        .extensions = &.{ "gz", "tgz" },
        .magic = &.{at0("\x1f\x8b\x08")},
    },
    .tar = .{
        .category = .archive,
        .media_type = "application/x-tar",
        .extensions = &.{"tar"},
        .magic = &.{.{ .first = .{ .offset = 257, .bytes = "ustar" } }},
    },
    .zstd = .{
        .category = .archive,
        .media_type = "application/zstd",
        .extensions = &.{"zst"},
        .magic = &.{at0("\x28\xb5\x2f\xfd")},
    },
    .xz = .{
        .category = .archive,
        .media_type = "application/x-xz",
        .extensions = &.{"xz"},
        .magic = &.{at0("\xfd7zXZ\x00")},
    },
    .bzip2 = .{
        .category = .archive,
        .media_type = "application/x-bzip2",
        .extensions = &.{"bz2"},
        .magic = &.{at0("BZh")},
    },
    .seven_zip = .{
        .category = .archive,
        .media_type = "application/x-7z-compressed",
        .extensions = &.{"7z"},
        .magic = &.{at0("7z\xbc\xaf\x27\x1c")},
    },
    .zig = .{
        .category = .code,
        .media_type = "text/x-zig",
        .extensions = &.{"zig"},
        .text = true,
    },
    .c = .{
        .category = .code,
        .media_type = "text/x-c",
        .extensions = &.{ "c", "h" },
        .text = true,
    },
    .cpp = .{
        .category = .code,
        .media_type = "text/x-c++",
        .extensions = &.{ "cpp", "cc", "cxx", "hpp" },
        .text = true,
    },
    .rust = .{
        .category = .code,
        .media_type = "text/x-rust",
        .extensions = &.{"rs"},
        .text = true,
    },
    .go = .{
        .category = .code,
        .media_type = "text/x-go",
        .extensions = &.{"go"},
        .text = true,
    },
    .python = .{
        .category = .code,
        .media_type = "text/x-python",
        .extensions = &.{"py"},
        .text = true,
    },
    .javascript = .{
        .category = .code,
        .media_type = "text/javascript",
        .extensions = &.{ "js", "mjs", "cjs" },
        .text = true,
    },
    .typescript = .{
        .category = .code,
        .media_type = "text/x-typescript",
        .extensions = &.{ "ts", "tsx" },
        .text = true,
    },
    .shell = .{
        .category = .code,
        .media_type = "application/x-sh",
        .extensions = &.{ "sh", "bash", "zsh", "fish" },
        .text = true,
    },
    .css = .{
        .category = .code,
        .media_type = "text/css",
        .extensions = &.{"css"},
        .text = true,
    },
    .json = .{
        .category = .data,
        .media_type = "application/json",
        .extensions = &.{"json"},
        .text = true,
    },
    .zon = .{
        .category = .data,
        .media_type = "text/x-zon",
        .extensions = &.{"zon"},
        .text = true,
    },
    .toml = .{
        .category = .data,
        .media_type = "application/toml",
        .extensions = &.{"toml"},
        .text = true,
    },
    .yaml = .{
        .category = .data,
        .media_type = "application/yaml",
        .extensions = &.{ "yaml", "yml" },
        .text = true,
    },
    .xml = .{
        .category = .data,
        .media_type = "application/xml",
        .extensions = &.{"xml"},
        .text = true,
        .magic = &.{at0("<?xml ")},
    },
    .csv = .{
        .category = .data,
        .media_type = "text/csv",
        .extensions = &.{"csv"},
        .text = true,
    },
    .sqlite = .{
        .category = .data,
        .media_type = "application/vnd.sqlite3",
        .extensions = &.{ "sqlite", "sqlite3" },
        .magic = &.{at0("SQLite format 3\x00")},
    },
    .ttf = .{
        .category = .font,
        .media_type = "font/ttf",
        .extensions = &.{"ttf"},
        .magic = &.{at0("\x00\x01\x00\x00\x00")},
    },
    .otf = .{
        .category = .font,
        .media_type = "font/otf",
        .extensions = &.{"otf"},
        .magic = &.{at0("OTTO")},
    },
    .woff = .{
        .category = .font,
        .media_type = "font/woff",
        .extensions = &.{"woff"},
        .magic = &.{at0("wOFF")},
    },
    .woff2 = .{
        .category = .font,
        .media_type = "font/woff2",
        .extensions = &.{"woff2"},
        .magic = &.{at0("wOF2")},
    },
    .wasm = .{
        .category = .executable,
        .media_type = "application/wasm",
        .extensions = &.{"wasm"},
        .magic = &.{at0("\x00asm")},
    },
    .elf = .{
        .category = .executable,
        .media_type = "application/x-elf",
        .extensions = &.{"elf"},
        .magic = &.{at0("\x7fELF")},
    },
    .macho = .{
        .category = .executable,
        .media_type = "application/x-mach-binary",
        .extensions = &.{"macho"},
        .magic = &.{ at0("\xcf\xfa\xed\xfe"), at0("\xce\xfa\xed\xfe") },
    },
    .exe = .{
        .category = .executable,
        .media_type = "application/vnd.microsoft.portable-executable",
        .extensions = &.{ "exe", "dll" },
        .magic = &.{ at0("MZ\x90\x00"), at0("MZ\x78\x00") },
    },
});
