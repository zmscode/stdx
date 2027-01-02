//! Things that depend on the operating system, and that `std.os` does not have.
//! Refer to docs/os.md.
//!
//! ```zig
//! // The folder for the settings of a program named "notes".
//! const path = try stdx.os.folderPath(gpa, init.environ_map, .config, "notes");
//! defer gpa.free(path);
//! ```

const folders = @import("folders.zig");
const open = @import("open.zig");
const process = @import("process.zig");

pub const TerminalGuard = @import("TerminalGuard.zig");
pub const ResizeWatcher = @import("ResizeWatcher.zig");
pub const Pty = @import("Pty.zig");

// docs:context var init: std.process.Init = undefined;

pub const Folder = folders.Folder;
pub const FolderPathError = folders.FolderPathError;
pub const folderPath = folders.folderPath;
pub const folderPathFor = folders.folderPathFor;

/// Where the text of a stream of a program goes.
pub const Output = process.Output;
/// The options of `run`.
pub const RunOptions = process.RunOptions;
/// How a program ended.
pub const Status = process.Status;
/// What `run` found.
pub const RunResult = process.RunResult;
/// Why a program could not run.
pub const RunError = process.RunError;
/// Runs a program, and measures its time and memory.
pub const run = process.run;
/// The stream that a text came from.
pub const Stream = process.Stream;
/// Runs a program as `run` does, and gives its output as it comes.
pub const runStreaming = process.runStreaming;

pub const OpenError = open.OpenError;
pub const openWithDefaultApp = open.openWithDefaultApp;
