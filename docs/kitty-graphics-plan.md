# Plan: kitty graphics in `stdx.Io.Terminal`

Date: 2027-01-01. This plan is for one open item: images in the terminal, with the
[kitty graphics protocol](https://sw.kovidgoyal.net/kitty/graphics-protocol/).
Names of new declarations are proposals. No part of it is built.

When you complete a step, tick it here. Record each change in the changelog.

## Before you start

- Start when a program needs images. No program does today.
- Read the specification again. This plan rests on a summary of it.
- Check which terminals support Unicode placeholders. Nobody checked this.
  kitty added them in version 0.28.

## The protocol

- A code is `ESC _ G keys ; data ESC \`. The data is base64.
- One code holds at most 4096 bytes of data. Each part except the last one has
  `m=1` and a length that is a multiple of 4. The last one has `m=0`.
- `f=24` is RGB, `f=32` is RGBA and `f=100` is PNG. The first two need the size,
  `s` and `v`.
- `i` is the identifier of an image. `q=2` stops the replies.
- `a=d` deletes. `ESC [ 2 J` and the alternate screen also delete images.

`stdx` needs no image decoder. The program gives pixels, or the bytes of a PNG
file.

## What we take from kitty-graphics-zig

[kitty-graphics-zig](https://github.com/remorses/kitty-graphics-zig) is a small
library with an MIT licence. We read commit `8599fbf`. If we copy code, record
it in [THIRD_PARTY.md](../THIRD_PARTY.md).

Take these ideas:

- Send raw RGB or RGBA pixels, in parts of 4096 bytes.
- Use `q=2`, so that no reply arrives as input.
- Delete one image by its identifier.
- Give shared memory (`t=s`) as a second, faster way for large images.

Do not copy these parts:

- It needs Zig 0.14. It does not compile with our version.
- It allocates the whole base64 text. We can encode 3072 bytes at a time into one
  part, with no allocator.
- A small image has `m=1` and then an empty part. Set `m` from the data.
- It removes a shared memory object at the next frame. The terminal can still
  read it then. Read what the specification says about who removes it.
- It has no test for support, and no placement in cells.

## Placement

| Way                  | How                                          | Good                                         | Bad                                                               |
| -------------------- | -------------------------------------------- | -------------------------------------------- | ----------------------------------------------------------------- |
| At the cursor        | `Session` writes the image after each change | Works in more terminals                      | `Screen` does not know about the image, so a menu cannot cover it |
| Unicode placeholders | Cells hold `U+10EEEE` and marks              | The diff, popups and scroll work as for text | Fewer terminals                                                   |

Use placeholders. An image then is a set of usual cells. Use the other way only
if the terminals that we need do not have placeholders.

Each placeholder cell holds:

- the character `U+10EEEE`, and marks that give its row and column in the image.
  The marks come from a table in the specification.
- the identifier of the image, as the foreground colour.

The 14 bytes of a cell hold `U+10EEEE` and three marks.

Traps in the code that we have:

- `render` reduces colours for a terminal with 256 colours. It must not change
  the colour of a placeholder, because that changes the identifier.
- `Region.print` joins only the marks in its own short table. Write the cells
  directly, not as text.

## Proposed use

```zig
const logo = try session.sendImage(.{ .rgba = pixels, .width = 320, .height = 200 });
defer session.deleteImage(logo) catch {};

// In each frame.
if (!area.drawImage(logo)) area.print("[logo]", .{});
```

`drawImage` returns `false` when the terminal has no support, so the program
chooses the fallback.

## Steps

- [ ] **1. Encoder.** Pure functions that write the codes to a `Writer`: send,
  place and delete. Test the parts at 4095, 4096 and 4097 bytes. Size: S.
- [ ] **2. Support.** Add the query `a=q` to `Capabilities`, before the device
  attributes. Teach `Replies` and `Parser` to read `ESC _ G`, also when it comes
  late. Today `ESC _` is Alt with `_`. Size: M.
- [ ] **3. Cells.** Add `Region.drawImage`. Check `textWidth`, the diff and the
  model in `render_model_test.zig` with placeholders. Size: M.
- [ ] **4. Session.** Give identifiers, and delete the images at `stop` and
  `pause`. Send them again after `unpause`, or tell the program to do it.
  Size: S.
- [ ] **5. Example.** Show an image in `browse`. It needs PNG files only. Size: S.
- [ ] **6. Shared memory.** Only if step 5 is too slow. It works on the same
  computer only, not through SSH, and needs the C library. `stdx` depends only
  on `std`. Size: M.

S is less than a file of change. M is one new part.

## Large text

Large text (`Region.printScaled`) is a separate kitty protocol, and is built. The
two share only the way to ask for support.

## Open questions

- Which size in pixels is one cell? A program needs it to keep the shape of an
  image. The resize report and `TIOCGWINSZ` can give it.
- Who keeps the pixels, to send an image again?
- Does tmux need to pass the codes through? This plan does not cover tmux.
