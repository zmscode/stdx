//! Which part of the screen the mouse is on. A program names its parts while it
//! draws them, and then gets the part of each mouse event.
//!
//! ```zig
//! var hits: stdx.Io.Terminal.Hits(enum { files, preview }) = .{};
//! // In each frame:
//! hits.clear();
//! hits.add(.files, files_area);
//! hits.add(.preview, preview_area);
//! // For each mouse event:
//! const hit = hits.route(mouse) orelse return;
//! switch (hit.id) {
//!     .files => if (hit.cell) |cell| clickRow(cell.row),
//!     .preview => _ = view.handle(.{ .mouse = mouse }),
//! }
//! ```

const input_parser = @import("../../input/input_parser.zig");
const terminal_module = @import("../../terminal.zig");
const Region = @import("../../screen/Region.zig");

const Position = terminal_module.Position;

// docs:context var event: stdx.Io.Terminal.Event = undefined;
// docs:context var mouse: stdx.Io.Terminal.Mouse = undefined;
// docs:context var area: stdx.Io.Terminal.Region = undefined;
// docs:context var screen: stdx.Io.Terminal.Screen = undefined;
// docs:context const Part = enum { files, preview };
// docs:context var hits: stdx.Io.Terminal.Hits(Part) = undefined;
// docs:context const files_area: stdx.Io.Terminal.Region = undefined;
// docs:context const preview_area: stdx.Io.Terminal.Region = undefined;
// docs:context const list_area: stdx.Io.Terminal.Region = undefined;
// docs:context var view: stdx.Io.Terminal.TextView = undefined;
// docs:context var selected: usize = 0;
// docs:context const pointer_at: stdx.Io.Terminal.Position = undefined;
// docs:context var clickRow: *const fn (u16) void = undefined;
// docs:context var shapeOf: *const fn (Part) stdx.Io.Terminal.Pointer = undefined;

/// The most parts of one frame.
pub const parts_max = 64;

/// Makes the routing for the parts that `Id` names.
///
/// ```zig
/// const Parts = stdx.Io.Terminal.Hits(enum { list, popup });
/// ```
///
/// Returns the type.
pub fn Hits(
    /// A type that `==` can compare, usually an enum with one name for each part.
    comptime Id: type,
) type {
    return struct {
        /// The names of the parts, in the order that they were added.
        ids: [parts_max]Id = undefined,
        /// Where each part is.
        areas: [parts_max]Region = undefined,
        /// The number of parts.
        len: usize = 0,
        /// The part where a button went down. It gets the drag and the release.
        held: ?Id = null,

        /// The type that `Hits` returns.
        const Self = @This();

        /// A part, and the place of the pointer in it.
        ///
        /// ```zig
        /// // Select the row of the file list that the user clicked.
        /// const hit = hits.route(mouse) orelse return;
        /// // `cell` counts from the corner of the part, so `row` is the row in the list.
        /// if (hit.id == .files) if (hit.cell) |cell| {
        ///     selected = cell.row;
        /// };
        /// ```
        pub const Hit = struct {
            /// The part.
            id: Id,
            /// The cell from the corner of the part. It is `null` when a drag or a
            /// release is outside the part, or the part was not added again.
            cell: ?Position,
        };

        /// Removes all parts. Call it at the start of each frame.
        ///
        /// ```zig
        /// hits.clear();
        /// ```
        pub fn clear(
            /// The parts.
            hits: *Self,
        ) void {
            hits.len = 0;
        }

        /// Adds a part. A later part is on top of an earlier one, so add a popup
        /// last. Add each name only once in a frame. When there are `parts_max`
        /// parts, it does nothing.
        ///
        /// ```zig
        /// hits.add(.files, list_area);
        /// ```
        pub fn add(
            /// The parts.
            hits: *Self,
            /// The name of the part.
            id: Id,
            /// Where it is.
            area: Region,
        ) void {
            if (hits.len == parts_max) return;
            hits.ids[hits.len] = id;
            hits.areas[hits.len] = area;
            hits.len += 1;
        }

        /// Gives the part on top at a cell of the screen, such as for the shape of
        /// the pointer.
        ///
        /// ```zig
        /// if (hits.at(pointer_at)) |hit| screen.pointer = shapeOf(hit.id);
        /// ```
        ///
        /// Returns the part, or `null` when no part is there.
        pub fn at(
            /// The parts.
            hits: *const Self,
            /// A cell of the screen.
            position: Position,
        ) ?Hit {
            var index = hits.len;
            while (index > 0) {
                index -= 1;
                if (hits.areas[index].locate(position)) |cell| return .{ .id = hits.ids[index], .cell = cell };
            }

            return null;
        }

        /// Gives the part that a mouse event is for. A drag and a release go to the
        /// part where the button went down, also when the pointer left it. A move
        /// with no button down and a wheel step go to the part under the pointer.
        ///
        /// ```zig
        /// const hit = hits.route(mouse) orelse return;
        /// ```
        ///
        /// Returns the part, or `null` when the event is for no part. A drag or a
        /// release with no press in a part is for no part.
        pub fn route(
            /// The parts.
            hits: *Self,
            /// The event.
            mouse: input_parser.Mouse,
        ) ?Hit {
            switch (mouse.action) {
                .press => {
                    const hit = hits.at(mouse.position);
                    hits.held = if (hit) |found| found.id else null;

                    return hit;
                },
                .drag, .release => {
                    const id = hits.held orelse return null;
                    if (mouse.action == .release) hits.held = null;

                    return .{ .id = id, .cell = hits.cellIn(id, mouse.position) };
                },
                .move, .scroll_up, .scroll_down => {
                    if (mouse.action == .move) hits.held = null;

                    return hits.at(mouse.position);
                },
            }
        }

        /// Finds a cell of the screen in the first part with a name. Returns the
        /// cell from its corner, or `null` when the cell is outside it or no part
        /// has the name.
        fn cellIn(
            /// The parts.
            hits: *const Self,
            /// The name of the part.
            id: Id,
            /// A cell of the screen.
            position: Position,
        ) ?Position {
            for (hits.ids[0..hits.len], hits.areas[0..hits.len]) |other, area| {
                if (other == id) return area.locate(position);
            }

            return null;
        }
    };
}
