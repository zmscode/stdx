# Plan: kitty graphics in `stdx.Io.Terminal`

Date: 2027-01-01. This plan is for images in the terminal, with the
[kitty graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/).
Names of new declarations are proposals. No part of it is built.

When you complete a step, tick it here. Record each change in the changelog.

## Goal

A program shows an image in a region, in the same way as it draws text:

- A menu or a dialog can cover the image.
- The image moves when the layout moves.
- A terminal without support shows the text that the program chooses.
- The program sends the pixels one time, not one time for each frame.

Not in this plan: animation, video, image decoders, image scaling in `stdx`,
relative placements, Sixel and the iTerm2 image code.

Start when a program needs images. No program does today.

## Sources

| Source                                                                                         | Read at    | Licence                              | Use                                          |
| ---------------------------------------------------------------------------------------------- | ---------- | ------------------------------------ | -------------------------------------------- |
| [Specification](https://github.com/kovidgoyal/kitty/blob/master/docs/graphics-protocol.rst)    | 2027-01-01 | GPL-3.0                              | The rules                                    |
| [Table of marks](https://github.com/kovidgoyal/kitty/blob/master/gen/rowcolumn-diacritics.txt) | 2027-01-01 | GPL-3.0                              | Row and column numbers                       |
| [kitty-zig](https://github.com/BearzRobotics/kitty-zig)                                        | `d699b9a`  | LGPL-2.1-or-later, with an exception | Ideas and terminal results. Do not copy code |
| [Ghostty](https://github.com/ghostty-org/ghostty/tree/main/src/terminal/kitty)                 | `4ec11bd`  | MIT                                  | What a second terminal does                  |
| [kitty-graphics-zig](https://github.com/remorses/kitty-graphics-zig)                           | `8599fbf`  | MIT                                  | Ideas                                        |

`stdx` has its own licence. Write the code from the specification. If you copy
code or a table, record it in [THIRD_PARTY.md](../THIRD_PARTY.md) and check its
licence first. The table of marks is a list of 297 code points: decide if we may
include it before step 3.

### What the two Zig libraries teach

`kitty-zig` needs Zig 0.17 and covers the whole protocol. Take these ideas:

- Functions that only write codes to a `Writer`. The caller reads the input.
- Query with `a=q`, then the device attributes. The second answer ends the wait.
- Put the terminal results in the documentation, with versions and dates.
- Wrap codes for tmux in one small function.

`kitty-graphics-zig` is small. It sends raw pixels and uses shared memory. Do
not copy these parts of it:

- It needs Zig 0.14, and allocates the whole base64 text.
- A small image has `m=1` and then an empty part.
- It removes a shared memory object at the next frame. The specification says
  that the terminal removes it after it reads it.

## The protocol that we use

A code is `ESC _ G keys ; data ESC \`. Keys are `name=value`, with commas
between them. The data is base64.

| Keys                    | Meaning                                                |
| ----------------------- | ------------------------------------------------------ |
| `a=t`                   | Send an image, and do not show it                      |
| `a=p,U=1`               | Make a virtual placement, which placeholder cells show |
| `a=d,d=I`               | Delete an image by identifier, and free its data       |
| `a=q`                   | Ask. The terminal answers, and keeps nothing           |
| `f=24`, `f=32`, `f=100` | RGB, RGBA, PNG. The default is `f=32`                  |
| `s`, `v`                | Width and height in pixels, for RGB and RGBA           |
| `c`, `r`                | Columns and rows of the placement                      |
| `i`                     | Image identifier, from 1                               |
| `m`                     | 1 for each part except the last one, which has 0       |
| `q=2`                   | No answers                                             |
| `o=z`                   | The data is zlib compressed                            |
| `t`                     | Where the data is. The default, `d`, is in the code    |

Rules for parts:

- One part holds at most 4096 bytes of base64.
- Each part except the last one has a length that is a multiple of 4.
- The first part has all the keys. Later parts have only `m` and `q`.
- Send all parts of one image before another graphics code.

Rules for life:

- The clear screen code, a reset and the change to the alternate screen delete
  visible images. Other erase codes do not change them.
- A delete without `d=i`, `d=n` or `d=r` does not delete a virtual placement.
- An image that you send again with the same identifier loses its placements.
- A terminal has a limit for image data. kitty has 320 MB, and Ghostty has the
  same default. It can delete old images.

## Terminal support

These results are from `kitty-zig`, on Linux, 2026-12-08. We did not try them.

| Feature                             | kitty 0.45.0 | Ghostty 1.3.1 |
| ----------------------------------- | ------------ | ------------- |
| Query                               | Yes          | Yes           |
| Unicode placeholders                | Yes          | Yes           |
| File, temporary file, shared memory | Yes          | Yes           |
| Relative placements                 | Yes          | No            |
| Animation                           | Yes          | No            |

A terminal that ignores a feature can still answer `OK`. The specification also
names Konsole, WezTerm, iTerm2, Warp and xterm.js. Nobody checked which of them
have placeholders.

## Decisions

### Unicode placeholders, not placements at the cursor

| Way           | How                                          | Good                                         | Bad                                                               |
| ------------- | -------------------------------------------- | -------------------------------------------- | ----------------------------------------------------------------- |
| At the cursor | `Session` writes the image after each change | Works in more terminals                      | `Screen` does not know about the image, so a menu cannot cover it |
| Placeholders  | Cells hold `U+10EEEE` and marks              | The diff, popups and scroll work as for text | Fewer terminals                                                   |

Use placeholders. An image is then a set of usual cells, and `render` needs no
new pass. The terminal keeps the shape of the image, so the program needs no
cell size in pixels to draw it correctly. Do not build the other way until a
program needs a terminal without placeholders.

### Identifiers below 256

The foreground colour of a placeholder cell is the identifier. An identifier
below 256 works as an indexed colour, also without 24-bit colour. Use 1 to 255.

The identifiers are shared by all programs in one window. Two programs can
choose the same one. If that matters, use 24-bit identifiers with a random start
when the terminal has 24-bit colour. Do not use the third mark.

### At most 283 rows and columns

A cell holds 14 bytes. `U+10EEEE` takes 4. The first 283 marks take at most 3
bytes, and the last 14 take 4. With an identifier below 256, a cell needs the row
mark and the column mark only: at most 10 bytes. Limit an image to 283 rows and
283 columns, so that a later third mark also fits.

### Write each mark

The specification lets a cell take its row and column from the cell on its left.
Do not use this. `render` writes single cells that changed, and a popup can cut a
row.

### The program owns the pixels

`stdx` sends the pixels and does not keep them. The allocator of the program
stays in control, and no hidden copy grows. After the terminal loses an image,
the program sends it again.

## Proposed API

```zig
// One time.
const logo: stdx.Io.Terminal.Image = session.sendImage(.{
    .format = .rgba,
    .data = pixels,
    .width = 320,
    .height = 200,
}, .{ .columns = 40, .rows = 12 }) catch |err| switch (err) {
    error.NotSupported => .none,
    else => |other| return other,
};
defer session.deleteImage(logo);

// In each frame.
if (!area.drawImage(logo)) area.print("[logo]", .{});
```

- `Image` holds the identifier, the columns and the rows. It is a value, and it
  has no memory.
- `.none` is an image that `drawImage` does not draw.
- `drawImage` returns `false` for `.none`, without support, and when `no_color`
  mode writes no colours. Without colours, the identifier does not arrive.
- A region smaller than the image shows its top left part.

Errors of `sendImage`:

| Error           | Cause                                                                 |
| --------------- | --------------------------------------------------------------------- |
| `NotSupported`  | The terminal has no placeholders, or colours are off                  |
| `InvalidImage`  | The length of the data does not agree with the size, or the size is 0 |
| `TooLarge`      | More than 283 rows or columns, or more pixels than `image_size_max`   |
| `TooManyImages` | 255 images are in use                                                 |
| `WriteFailed`   | The writer failed                                                     |

## Design by part

No new top-level module. The files are in `src/Io/Terminal/`.

### Codes: `escape/graphics.zig`

Pure functions on a `*Io.Writer`: `writeImage`, `writePlacement`, `writeDelete`
and `writeQuery`. Encode 3072 bytes of data at a time into 4096 bytes of base64
on the stack. No allocator.

Check the length of the data before the first byte goes out. A code that stops in
the middle leaves the terminal in the middle of an image.

### Support: `escape/Capabilities.zig`

Send this before the device attributes:

```text
ESC _ G i=31,s=1,v=1,a=q,t=d,f=24 ; AAAA ESC \
```

The answer `i=31;OK` means that the terminal reads graphics. It does not mean
that it has placeholders. Decide placeholders in this order:

1. The feature query `a=q,i=32,e=T,U=1`, when the answer holds `U=1`. It is new
   in kitty 0.50.
2. Else the name and version of the terminal, which `Capabilities` has already.
   Start with kitty 0.28 or later and Ghostty. Add others after a test.

New fields: `graphics: bool` and `image_placeholders: bool`.

Traps:

- Do not add the query to `Capabilities.query` without a test in a terminal that
  does not know `ESC _`. It must show nothing. `Session` asks on the alternate
  screen, where a later frame writes all cells.
- Through tmux, the query needs the wrapper. See below.

### Input: `input/input_parser.zig`

Today `ESC _` is Alt with `_`. Change three places:

- `Replies` in `Capabilities.zig` must take `ESC _ G ... ESC \` as an answer,
  so that `keepTyped` does not give it to the program.
- `Parser` must take a late answer as `.unknown`, as `deviceString` does for
  `ESC P`. Only `ESC _ G` starts it. Alt with `_` must stay a key.
- An error answer can be longer than `sequence_len_max`, which is 32. Read up to
  `ESC \` with no event for each part, and with a limit of time and length. The
  clipboard answer showed this trap: a cut answer must not take the keys.

We send `q=2`, so no answers come after the query.

### Cells: `screen/Region.zig`

`drawImage` writes one cell for each row and column:

- text: `U+10EEEE`, the mark of the row, the mark of the column
- width: 1
- foreground: the identifier, as an indexed colour
- background: from the style, which shows through transparent pixels

Write the cells directly. `Region.print` joins only the marks in its own short
table. Use `store`, so that wide characters and large text go as a whole.

### Renderer: `screen/render.zig`

- `shownColour` reduces colours for a terminal with fewer colours. With `basic`
  depth, it changes an indexed colour. Then report no support for that depth, or
  do not reduce placeholder cells.
- `hasCertainWidth` does not know `U+10EEEE`, so the renderer moves the cursor
  before each cell. That costs about 8 bytes for each cell. Add the placeholder
  after a test of its width in both terminals.
- `textWidth` of `U+10EEEE` must be 1. Test it.
- `Screen.writeText` gives the raw placeholder. Write a space or `#` for tests.

### Session: `Session.zig`

- Keep a set of 255 bits for the identifiers in use.
- `stop` deletes each image with `d=I`, before it leaves the alternate screen.
- `pause` and `runProgram`: the other program can delete images. Also,
  `eraseAll` for large text writes `ESC [ 2 J`, which deletes visible images.
  Check if virtual placements stay after it. If they do not, the program must
  send again.
- Give the program a way to know that. Proposal: `session.image_generation`, a
  number that changes when the images can be gone. Do not keep the pixels.
- A resize keeps the images. The program can choose new columns and rows with
  `writePlacement`, without a new send.

## Security and limits

- A program must not put escape codes from a file on the screen. This is
  unchanged: the data goes as base64.
- Do not read a PNG file to find its size for the program. A wrong file is a
  problem for the terminal, which has its own limits.
- Set `image_size_max`, for example 64 MiB of pixels. A send blocks the program
  while the terminal reads it.
- File, temporary file and shared memory send a name, and the terminal reads or
  deletes that object. They work on one computer only. Use the direct way first.
  If you add them later, use the verified forms `t=T` and `t=S` where the
  terminal has them.

## tmux

tmux does not pass these codes. With `allow-passthrough` on, a code can go in a
wrapper: `ESC P tmux ;`, the code with each `ESC` two times, then `ESC \`.
Placeholder cells are usual text and need no wrapper. This is why placeholders
are the only way that can work in tmux. Do tmux after the other steps.

## Steps

Each step is one commit or more, and passes `toolsx check`.

- [ ] **0. Prove it by hand.** Size: S.
      Write a script that sends a 2 by 2 image and placeholder cells. Run it in
      kitty and Ghostty. Check that a popup covers the image, what `ESC [ 2 J`
      does to it, and that 256-colour identifiers work.
      Done when: the results are in this file.
- [ ] **1. Codes.** `escape/graphics.zig`. Size: S.
      Tests: exact bytes for each function. Data of 0, 1, 3071, 3072, 3073 and
      6144 bytes, which is one part or more. `m` only with more than one part.
      A wrong length writes nothing.
- [ ] **2. Support.** `Capabilities`, `Replies`, `Parser`. Size: M.
      Tests: `OK`, an error, no answer, a cut answer, a late answer, typed keys
      between answers, Alt with `_`. Fuzz the parser.
- [ ] **3. Cells.** The table of marks, `Region.drawImage`, `render`. Size: M.
      Tests: the bytes for the 2 by 2 example of the specification, a clipped
      region, a popup over an image, colour depths, `no_color`. Add images to
      `render_model_test.zig`.
- [ ] **4. Session.** `sendImage`, `deleteImage`, identifiers, `stop` and
      `pause`. Size: M.
      Tests: 255 images, then `TooManyImages`. A failed writer leaves no
      identifier in use. In a pseudo-terminal, `stop` deletes before it leaves
      the alternate screen.
- [ ] **5. Example and documents.** Size: S.
      `browse` shows a PNG file in its preview. Add the module overview, the
      limits and the terminal results to `terminal.md`.
      Done when: a person tried it in kitty, Ghostty and one terminal without
      support.
- [ ] **6. Later, only with a reason.** tmux, zlib data, shared memory, and
      placements at the cursor for terminals without placeholders. Size: M each.

S is less than a file of change. M is one new part.

## Risks

| Risk                                                | Effect                        | What to do                                   |
| --------------------------------------------------- | ----------------------------- | -------------------------------------------- |
| A terminal answers `OK` without placeholders        | Boxes of wrong characters     | Use the feature query or the name list       |
| A font or multiplexer gives `U+10EEEE` a width of 2 | The layout moves              | Step 0, then `hasCertainWidth` stays `false` |
| Another program uses the same identifier            | The wrong image shows         | Random 24-bit identifiers                    |
| Images go away and the program does not know        | Empty space                   | `image_generation`                           |
| A large send over SSH                               | The program stops for seconds | PNG data, and `image_size_max`               |
| The specification changes                           | Old code                      | Record the version that we read              |

## Open questions

- Does `ESC [ 2 J` delete virtual placements in kitty and in Ghostty?
- Do Konsole and WezTerm have placeholders?
- Do we include the table of marks, and under which licence?
- Must `sendImage` take a writer and no session, for a program without full
  screen? The pure functions of step 1 do that already.
- Does a program need the cell size in pixels, to choose columns and rows?
  `TIOCGWINSZ` gives it on POSIX, and `stdx` reads only the cells today.
