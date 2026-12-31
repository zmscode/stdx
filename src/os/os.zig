//! Things that depend on the operating system and that `std.os` does not have. See
//! os.md.
//!
//! ```zig
//! // The folder for the settings of a program named "notes".
//! const path = try stdx.os.folderPath(gpa, init.environ_map, .config, "notes");
//! defer gpa.free(path);
//! ```

const folders = @import("folders.zig");
const open = @import("open.zig");

pub const TerminalGuard = @import("TerminalGuard.zig");
pub const ResizeWatcher = @import("ResizeWatcher.zig");

pub const Folder = folders.Folder;
pub const FolderPathError = folders.FolderPathError;
pub const folderPath = folders.folderPath;
pub const folderPathFor = folders.folderPathFor;

pub const OpenError = open.OpenError;
pub const openWithDefaultApp = open.openWithDefaultApp;
