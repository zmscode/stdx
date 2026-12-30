const std = @import("std");

//implement
const SemverError = error{};

// implement
pub const Version = struct {
    major: u64,
    minor: u64,
    patch: u64,

    suffix: Suffix = .{},

    pub const Suffix = struct {
        prerelease: ?Prerelease = null,
        metadata: ?Metadata = null,
    };

    pub const Prerelease = struct {
        value: []const u8,

        pub fn parse(text: []const u8) !Prerelease {
            return .{
                .value = text,
            };
        }
    };

    pub const Metadata = struct {
        value: []const u8,

        pub fn parse(text: []const u8) !Metadata {
            return .{
                .value = text,
            };
        }
    };

    /// Parse a complete SemVer version.
    ///
    /// Examples:
    ///   1.2.3
    ///   1.2.3-alpha.1
    ///   1.2.3-rc.1+build.42
    pub fn parse(text: []const u8) SemverError!Version {
        _ = text;
        //implement
    }
};
