const std = @import("std");
const FileType = @import("../FileType.zig").FileType;

const testing = std.testing;

test "each extension of each type gives that type" {
    // This also finds an extension that two types have.
    for (std.enums.values(FileType)) |kind| {
        try testing.expect(kind.extensions().len > 0);
        for (kind.extensions()) |extension| {
            try testing.expectEqual(kind, FileType.fromExtension(extension));
        }
    }
}

test "fromExtension takes a dot and any letter case" {
    try testing.expectEqual(.jpeg, FileType.fromExtension(".JpG"));
    try testing.expectEqual(.typescript, FileType.fromExtension("ts"));
    try testing.expectEqual(.c, FileType.fromExtension("h"));
    try testing.expectEqual(null, FileType.fromExtension(""));
    try testing.expectEqual(null, FileType.fromExtension("."));
    try testing.expectEqual(null, FileType.fromExtension("nothing"));
}

test "fromPath reads the last extension of the name" {
    try testing.expectEqual(.png, FileType.fromPath("a.png"));
    try testing.expectEqual(.gzip, FileType.fromPath("/tmp/a.tar.gz"));
    try testing.expectEqual(.zig, FileType.fromPath("C:\\src\\main.zig"));
    try testing.expectEqual(.json, FileType.fromPath("~/.config.json"));
    try testing.expectEqual(null, FileType.fromPath(""));
    try testing.expectEqual(null, FileType.fromPath(".zig"));
    try testing.expectEqual(null, FileType.fromPath("src/.zig"));
    try testing.expectEqual(null, FileType.fromPath("a."));
    try testing.expectEqual(null, FileType.fromPath("a.d/readme"));
    try testing.expectEqual(null, FileType.fromPath("png"));
}

fn expectBytes(expected: ?FileType, head: []const u8) !void {
    try testing.expectEqual(expected, FileType.fromBytes(head));
}

test "fromBytes reads the magic number" {
    try expectBytes(.png, "\x89PNG\r\n\x1a\n....");
    try expectBytes(.jpeg, "\xff\xd8\xff\xe0");
    try expectBytes(.gif, "GIF89a");
    try expectBytes(.webp, "RIFF\x00\x00\x00\x00WEBPVP8 ");
    try expectBytes(.wav, "RIFF\x00\x00\x00\x00WAVEfmt ");
    try expectBytes(.heic, "\x00\x00\x00\x18ftypheic");
    try expectBytes(.mp4, "\x00\x00\x00\x18ftypisom");
    try expectBytes(.bmp, "BM\x3a\x00\x00\x00\x00\x00\x00\x00");
    try expectBytes(.pdf, "%PDF-1.7");
    try expectBytes(.zip, "PK\x03\x04");
    try expectBytes(.sqlite, "SQLite format 3\x00");
    try expectBytes(.elf, "\x7fELF\x02");
    try expectBytes(.exe, "MZ\x90\x00");
    try expectBytes(.wasm, "\x00asm\x01\x00\x00\x00");

    const tar = @as([257]u8, @splat(0)) ++ "ustar";
    comptime std.debug.assert(tar.len == FileType.head_len_max);
    try expectBytes(.tar, tar);
}

test "fromBytes tells WebM from Matroska" {
    try expectBytes(.webm, "\x1a\x45\xdf\xa3\x9f\x42\x82\x84webm");
    try expectBytes(.mkv, "\x1a\x45\xdf\xa3\xa3\x42\x82\x88matroska");
}

test "fromBytes gives null for text, and for a cut mark" {
    try expectBytes(null, "");
    try expectBytes(null, "const std = @import(\"std\");");
    try expectBytes(null, "BMW drivers");
    try expectBytes(null, "MZ is a postcode");
    try expectBytes(null, "\x89PN");
    try expectBytes(null, "RIFF\x00\x00\x00\x00WEB");
}

test "the facts of a type" {
    try testing.expectEqual(.image, FileType.svg.category());
    try testing.expect(FileType.svg.isText());
    try testing.expect(!FileType.png.isText());
    try testing.expectEqualStrings("image/jpeg", FileType.jpeg.mediaType());
    try testing.expectEqualStrings("jpg", FileType.jpeg.extensions()[0]);
    for (std.enums.values(FileType)) |kind| {
        try testing.expect(std.mem.findScalar(u8, kind.mediaType(), '/') != null);
    }
}

test "fuzz: fromBytes reads any start of a file" {
    try testing.fuzz({}, fuzzFromBytes, .{});
}

fn fuzzFromBytes(_: void, smith: *testing.Smith) !void {
    var buffer: [FileType.head_len_max + 8]u8 = undefined;
    const head = buffer[0..smith.slice(&buffer)];
    const kind = FileType.fromBytes(head);

    // Bytes after the limit have no effect.
    const short = head[0..@min(head.len, FileType.head_len_max)];
    try testing.expectEqual(kind, FileType.fromBytes(short));
}
