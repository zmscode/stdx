//! Which part of a screen gets the keys. Tab moves to the next part, Shift-Tab to
//! the one before, and a click picks a part.
//!
//! ```zig
//! var focus: stdx.Io.Terminal.Focus(enum { files, preview }) = .{};
//! // For each event:
//! if (focus.handle(event)) continue;
//! if (focus.is(.files)) _ = list.handle(key, count);
//! // In each frame:
//! if (focus.is(.files)) border_style = .{ .foreground = .{ .basic = .cyan } };
//! ```

const std = @import("std");
const input_parser = @import("../../input/input_parser.zig");
const Region = @import("../../screen/Region.zig");

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var key: stdx.Io.Terminal.Key = undefined;
// docs:context var focus: stdx.Io.Terminal.Focus(enum { filter, files, preview }) = undefined;
// docs:context var list: stdx.Io.Terminal.ListState = undefined;
// docs:context const count: usize = 0;
// docs:context var border_style: stdx.Io.Terminal.Style = .{};
// docs:context const files_area: stdx.Io.Terminal.Region = undefined;

/// Makes the focus for the parts that `Id` names, in the order of `Id`.
///
/// ```zig
/// const Focused = stdx.Io.Terminal.Focus(enum { filter, files, preview });
/// var focus: Focused = .{ .current = .files };
/// ```
///
/// Returns the type.
pub fn Focus(
    /// An enum with one name for each part. It has at least one name.
    comptime Id: type,
) type {
    return struct {
        /// The part that has the focus.
        current: Id = ids[0],

        /// The type that `Focus` returns.
        const Self = @This();
        /// All parts, in the order of `Id`.
        const ids = std.enums.values(Id);

        /// Tells if a part has the focus.
        ///
        /// ```zig
        /// const is_active = focus.is(.files);
        /// ```
        ///
        /// Returns `true` for the current part.
        pub fn is(
            /// The focus.
            focus: Self,
            /// The part.
            id: Id,
        ) bool {
            return focus.current == id;
        }

        /// Moves to the next part, and from the last one to the first.
        ///
        /// ```zig
        /// focus.next();
        /// ```
        pub fn next(
            /// The focus.
            focus: *Self,
        ) void {
            focus.step(1);
        }

        /// Moves to the part before, and from the first one to the last.
        ///
        /// ```zig
        /// focus.previous();
        /// ```
        pub fn previous(
            /// The focus.
            focus: *Self,
        ) void {
            focus.step(ids.len - 1);
        }

        /// Moves with Tab and Shift-Tab. Tab with Ctrl, Alt or Super does nothing.
        ///
        /// ```zig
        /// if (focus.handle(event)) return;
        /// ```
        ///
        /// Returns `true` when the event was Tab or Shift-Tab.
        pub fn handle(
            /// The focus.
            focus: *Self,
            /// The event.
            event: input_parser.Event,
        ) bool {
            const key = switch (event) {
                .key => |key| key,
                .mouse, .resize, .focus, .colour_scheme, .text, .unknown, .wake => return false,
            };
            if (key.code != .tab or key.mods.ctrl or key.mods.alt or key.mods.super) return false;
            if (key.mods.shift) focus.previous() else focus.next();

            return true;
        }

        /// Gives the focus to a part when a button of the mouse goes down in it.
        /// The event is not used up, so the part can still get the click.
        ///
        /// ```zig
        /// focus.clicked(event, .files, files_area);
        /// ```
        pub fn clicked(
            /// The focus.
            focus: *Self,
            /// The event.
            event: input_parser.Event,
            /// The part.
            id: Id,
            /// Where the part is.
            area: Region,
        ) void {
            const mouse = switch (event) {
                .mouse => |mouse| mouse,
                .key, .resize, .focus, .colour_scheme, .text, .unknown, .wake => return,
            };
            if (mouse.action == .press and area.locate(mouse.position) != null) focus.current = id;
        }

        /// Moves the focus `by` parts forward, around the end of the list.
        fn step(
            /// The focus.
            focus: *Self,
            /// The number of parts, less than the number of all parts.
            by: usize,
        ) void {
            const at = std.mem.findScalar(Id, ids, focus.current).?;
            focus.current = ids[(at + by) % ids.len];
        }
    };
}
