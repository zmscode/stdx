# Plan: widgets for `toolsx`

Date: 2027-01-01. The list of widgets is [stdx_widgets.md](stdx_widgets.md). This
plan gives the order and the files. Delete it when both waves are done.

## Folders

```text
src/Io/Terminal/
  escape/  input/  screen/    the engine, no change
  widgets/
    draw.zig                  the namespace `Terminal.draw`
    canvas.zig                a stream or a region as the target
    text/                     safe and short text, wrapping, fields, marks
    layout/                   rules, boxes, columns, tables, lists, tree, splitter
    charts/                   bars, progress, sparkline, histogram, range
    controls/                 text field, menu, dialog, tabs, choices, keys, focus
    live/                     spinner, live line, inline view
```

Public names do not change.

## Decisions

- The typed prompts stay in `stdx.Io` (`ask`, `confirm`, `choose`, `password`).
  Selection with the arrow keys goes beside them, not in a second place.
- Each part gets its own file and its own test file.
- The parts of the "Later" rows wait for a command of `toolsx` that uses them.

## Steps

- [x] Move the files, with no change of behaviour.
- [x] Wave 1: parts 1, 2, 3, 4, 5, 17, 18 and 19.
- [x] Wave 2: parts 6, 7, 8, 9, 10, 21, 22, 23 and 29.
- [ ] Review, then delete this plan.
