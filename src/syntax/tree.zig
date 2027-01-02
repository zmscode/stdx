//! A tree of the parts of a text, in one array for each field of a node, in the
//! order of the text.

const std = @import("std");
const Allocator = std.mem.Allocator;

// docs:context const Kind = enum { list, item };
// docs:context const Tree = stdx.syntax.Tree(Kind);
// docs:context var tree: Tree = undefined;
// docs:context const text: []const u8 = "";
// docs:context const token: struct { start: u32, end: u32 } = .{ .start = 0, .end = 0 };
// docs:context const index: Tree.Index = .root;
// docs:context var children: Tree.Children = undefined;
// docs:context var count: usize = 0;

/// Makes a tree type. Its nodes point into a text, which the caller keeps.
///
/// ```zig
/// const Kind = enum { list, item };
/// var tree: stdx.syntax.Tree(Kind) = .init(text);
/// defer tree.deinit(gpa);
/// ```
pub fn Tree(
    /// The kinds of node.
    comptime Kind: type,
) type {
    return struct {
        /// The whole text. The caller keeps it.
        text: []const u8,
        /// The nodes, in the order of the text. A loop that reads one field reads
        /// one array.
        nodes: std.MultiArrayList(Node) = .empty,
        /// The node that gets the next child, or `null` before the root and after
        /// its end.
        parent: ?Index = null,
        /// The largest number of nodes.
        nodes_max: u32 = std.math.maxInt(u32),

        const Self = @This();

        /// The place of a node in `nodes`.
        ///
        /// ```zig
        /// // The first node that you add is the root.
        /// const root: Tree.Index = .root;
        /// const text_of_root = tree.slice(root);
        /// ```
        pub const Index = enum(u32) {
            /// The first node, which holds all others.
            root = 0,
            _,
        };

        /// One part of the text.
        ///
        /// ```zig
        /// const node: Tree.Node = tree.get(.root);
        /// if (node.kind == .list) std.log.info("{d} bytes at {d}", .{ node.len, node.start });
        /// ```
        pub const Node = struct {
            /// What it is.
            kind: Kind,
            /// The index of its first byte.
            start: u32,
            /// The number of its bytes.
            len: u32,
            /// The node that holds it. The root is its own parent.
            parent: Index,
            /// The first node after this node and all its children.
            end: Index,
        };

        /// Why a node cannot be added.
        pub const Error = Allocator.Error || error{
            /// The tree has `nodes_max` nodes.
            TooManyNodes,
        };

        /// Starts with no node.
        ///
        /// ```zig
        /// var tree: Tree = .init(text);
        /// ```
        ///
        /// Returns the tree.
        pub fn init(
            /// The text. It has less than 4 GiB. The caller keeps it.
            text: []const u8,
        ) Self {
            std.debug.assert(text.len <= std.math.maxInt(u32));

            return .{ .text = text };
        }

        /// Frees the nodes.
        ///
        /// ```zig
        /// defer tree.deinit(gpa);
        /// ```
        pub fn deinit(
            /// The tree.
            tree: *Self,
            /// The allocator of `add` and `open`.
            gpa: Allocator,
        ) void {
            tree.nodes.deinit(gpa);
        }

        /// Adds a node with no children, as the next child of the open node.
        ///
        /// ```zig
        /// _ = try tree.add(gpa, .item, token.start, token.end - token.start);
        /// ```
        ///
        /// Returns the index of the node.
        ///
        /// Errors: those of `Error`.
        pub fn add(
            /// The tree. It has an open node, or no node.
            tree: *Self,
            /// Holds the nodes.
            gpa: Allocator,
            /// What the node is.
            kind: Kind,
            /// The index of its first byte.
            start: u32,
            /// The number of its bytes.
            len: u32,
        ) Error!Index {
            // A tree has one root.
            std.debug.assert(tree.parent != null or tree.nodes.len == 0);
            if (tree.nodes.len >= tree.nodes_max) return error.TooManyNodes;

            const index: Index = @fromBackingInt(@intCast(tree.nodes.len));
            try tree.nodes.append(gpa, .{
                .kind = kind,
                .start = start,
                .len = len,
                .parent = tree.parent orelse .root,
                .end = @fromBackingInt(@intCast(tree.nodes.len + 1)),
            });

            return index;
        }

        /// Adds a node that gets the next nodes as its children, until `close`.
        ///
        /// ```zig
        /// const list = try tree.open(gpa, .list, token.start);
        /// ```
        ///
        /// Returns the index of the node.
        ///
        /// Errors: those of `Error`.
        pub fn open(
            /// The tree. It has an open node, or no node.
            tree: *Self,
            /// Holds the nodes.
            gpa: Allocator,
            /// What the node is.
            kind: Kind,
            /// The index of its first byte.
            start: u32,
        ) Error!Index {
            const index = try tree.add(gpa, kind, start, 0);
            tree.parent = index;

            return index;
        }

        /// Ends the open node. Its parent is then open.
        ///
        /// ```zig
        /// tree.close(token.end);
        /// ```
        pub fn close(
            /// The tree. It has an open node.
            tree: *Self,
            /// The index after the last byte of the node.
            end: u32,
        ) void {
            const index = tree.parent.?;
            const at = @backingInt(index);
            const starts = tree.nodes.items(.start);
            std.debug.assert(end >= starts[at]);
            tree.nodes.items(.len)[at] = end - starts[at];
            tree.nodes.items(.end)[at] = @fromBackingInt(@intCast(tree.nodes.len));
            tree.parent = if (index == .root) null else tree.nodes.items(.parent)[at];
        }

        /// Gives all the fields of a node.
        ///
        /// ```zig
        /// const node = tree.get(.root);
        /// ```
        ///
        /// Returns a copy of the node.
        pub fn get(
            /// The tree.
            tree: *const Self,
            /// A node of the tree.
            index: Index,
        ) Node {
            return tree.nodes.get(@backingInt(index));
        }

        /// Gives the bytes of a node.
        ///
        /// ```zig
        /// const word = tree.slice(index);
        /// ```
        ///
        /// Returns a part of `text`.
        pub fn slice(
            /// The tree.
            tree: *const Self,
            /// A node that is not open.
            index: Index,
        ) []const u8 {
            const node = tree.get(index);

            return tree.text[node.start..][0..node.len];
        }

        /// Gives the children of a node, in order.
        ///
        /// ```zig
        /// var children = tree.children(.root);
        /// while (children.next()) |child| std.log.info("{s}", .{tree.slice(child)});
        /// ```
        ///
        /// Returns the iterator.
        pub fn children(
            /// The tree. It stays as it is while you use the iterator.
            tree: *const Self,
            /// A node that is not open.
            index: Index,
        ) Children {
            const at = @backingInt(index);

            return .{
                .ends = tree.nodes.items(.end),
                .index = at + 1,
                .end = @backingInt(tree.nodes.items(.end)[at]),
            };
        }

        /// The children of one node. It steps over the children of each child.
        ///
        /// ```zig
        /// var found: Tree.Children = tree.children(.root);
        /// while (found.next()) |child| count += tree.slice(child).len;
        /// ```
        pub const Children = struct {
            /// The `end` of each node of the tree.
            ends: []const Index,
            /// The next child.
            index: u32,
            /// The first node after the last child.
            end: u32,

            /// Gives the next child.
            ///
            /// ```zig
            /// while (children.next()) |_| count += 1;
            /// ```
            ///
            /// Returns its index, or `null` after the last one.
            pub fn next(
                /// The iterator.
                iterator: *Children,
            ) ?Index {
                if (iterator.index >= iterator.end) return null;
                const child = iterator.index;
                iterator.index = @backingInt(iterator.ends[child]);

                return @fromBackingInt(child);
            }
        };
    };
}
