# stdx.Io.Terminal.graph

Node graphs and flowcharts in a terminal, such as a call graph. The program owns
the nodes and the edges.

## When to use it

- You want to show how things connect, such as the calls between functions.
- You want to print a flowchart in a report, also in a pipe.
- The user must move in a graph, or change it with the keys or the mouse.

## What is in it

### Data

- `Graph`: the nodes, the edges and the groups.
- `Node`: one box, with its label, `Shape` and style.
- `Edge`: one arrow, with its label, `Line` and `Path`.
- `Group`: a frame with a title around some nodes.
- `Place`: the rectangle of a node, in cells of the graph.

### Layout

- `layout`: gives each node a size and a place, in layers.
- `measure`: gives each node a size only. Use it with your own positions.
- `bounds`: finds the rectangle around a drawing, which is an `Extent`.

### Output

- `write`: lays out a graph and writes it as lines. Use it for a report.
- `draw`: draws a graph with places into a region of a screen.
- `inner`: gives the region inside a node, for a widget of your own.

### Interaction

- `View`: selects, pans, zooms and edits a graph with the keys and the mouse.
- `Zoom`: the zoom levels of a view.

## Defaults

### Limits

| Name | Value | How to change |
| ---- | ----- | ------------- |
| `nodes_max` | 256 nodes | You cannot change it. |
| `edges_max` | 512 edges | You cannot change it. |
| Groups that show | 64 | You cannot change it. |
| `label_lines_max` | 8 lines | You cannot change it. |
| `label_width_max` | 40 cells | You cannot change it. |
| `Extent.side_max` | 512 cells | You cannot change it. |
| Side of a node after a resize with the mouse | 200 cells | You cannot change it. A longer label permits more. |

### Nodes, edges and groups

- `Graph.edges` and `Graph.groups`: empty.
- `Node.shape`: `.rounded`.
- `Node.style` and `Node.label_style`: the style of the terminal.
- `Node.title`: empty. `Node.fill`: `null`, thus no colour behind the node.
- `Node.width_min` and `Node.height_min`: 0 cells and 0 lines.
- `Node.is_pinned`: `false`.
- `Edge.label`: empty. `Edge.style`: the style of the terminal.
- `Edge.line`: `.solid`. `Edge.path`: `.step`. `Edge.animated`: `false`.
- `Group.title`: empty. `Group.style`: blue.

### Layout

- `LayoutOptions.direction`: `.top_down`.
- `LayoutOptions.node_gap`: 3 cells for `top_down`, and 1 line for `left_right`.
- `LayoutOptions.rank_gap`: 3 lines for `top_down`, and 6 cells for
  `left_right`. Labels of edges make it larger. It is at least 3.

### Drawing

Change these in `DrawOptions`.

- `offset`: column 0 and row 0. `direction`: `.top_down`. `zoom`: `.full`.
- `glyphs`: `.unicode`. `handles`: `true`. `tick`: 0.
- `grid`: `false`. `grid_style`: bright black.
- `selected` and `selected_edge`: `null`. `chosen`: empty.
- `selected_style` and `selected_edge_style`: bold cyan.

`WriteOptions.layout` and `WriteOptions.draw` have the defaults above.

### View

Each of these is a field of `View`.

- `zoom`: `.full`. `wheel`: `.zoom`.
- `wheel_notches`: 3 turns of the wheel for one zoom level.
- `is_locked` and `is_multi`: `false`.
- `has_controls`: `false`. `minimap`: `null`, thus no map.
- A pan step is 4 columns or 1 line. You cannot change it.
- `step` pans when a drag is 2 cells or less from the border. You cannot change it.

## Behaviour

### Memory and ownership

- The program owns the nodes, the edges, the labels and the places.
- `layout`, `measure`, `draw` and `View` do not allocate.
- `write` allocates a screen with your allocator, and frees it before it returns.
- `View.remove` changes your slices. It gives the new counts.

### Errors

- `layout` returns `error.TooManyNodes`, `error.TooManyEdges` or
  `error.UnknownNode`.
- `draw` returns no error. It does not show an edge with an unknown node.
- `write` also returns the errors of the screen and of the terminal.

### Threads

The module has no global state and no lock. Use one `View` from one thread.

### Panics

A safe build stops when one of these is false:

- `places` of `layout` has one item for each node.
- `places` of `View.remove` has one item for each node, and there are at most
  `nodes_max` nodes.

### Cost

The working memory of `layout` and `draw` is on the stack, with a fixed size.

## Design

- The layout puts the nodes in layers. An edge goes from a layer to a later one.
  An edge that closes a cycle goes back to an earlier layer.
- The order in each layer makes few edges cross.
- A terminal cannot make a character smaller. A zoom level thus moves the nodes
  nearer, makes the boxes smaller and shows less in them.
- `View` does not add or remove edges itself. `handle` tells the program what
  the user wants, and the program changes its own data.

## Limits

- The layout does not know about groups. Give the nodes of a group near places.
- A straight path uses Braille dots only. Its `Line` has no effect.
- A drawing of `write` is cut at `Extent.side_max` cells on each side.
- The number of nodes and edges is small and fixed.
