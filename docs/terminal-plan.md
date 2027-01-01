# Plan: the open work of `stdx.Io.Terminal`

Date: 2027-01-01. This plan holds the items that were in [ideas.md](ideas.md) for
`stdx.Io.Terminal`: 14 bugs and 3 features. Names of new declarations are
proposals.

When you complete an item, tick it here. Record each change in the changelog.

## Phases

| Phase | What                                                    | State |
| ----- | ------------------------------------------------------- | ----- |
| 1     | Fix the 14 bugs                                         | Done  |
| 2     | Review for missed problems, and tidy                    | Done  |
| 3     | Clipboard reading, then text size                       | Open  |
| 4     | Harden, and review again                                | Open  |
| 5     | Confirm that phases 1 to 4 leave nothing                | Open  |
| 6     | Write the plan for kitty graphics, and delete this plan | Open  |

The headings below that say "Step" are the parts of the phases: steps 1 to 3 are
phase 1, and steps 4 and 5 are phase 3. Step 6 becomes the new plan in phase 6.

## How each bug was checked

- **Test**: a temporary test gave the wrong result on macOS, at commit `be14568b`.
- **Code**: the source shows the cause, and no test ran.

Add each test to the repository with its fix. Make sure that it fails first.

## Step 1: the double free

- [x] **`Session.start` frees the screen and the session twice.** Check: code.
  - Where: `Session.zig`. It runs `errdefer session.stop()` before `askTerminal`.
    `stop` frees the screen and the session. Then the two older `errdefer` lines
    free them again.
  - Fix: after `setUp`, undo only what the older lines do not. Call
    `session.pause()` and `session.watcher.uninstall()`.
  - Test: a session needs a terminal. Move the set up after allocation into one
    function with its own `errdefer` lines, and test it with a writer that fails.

## Step 2: the panics

- [x] **`TextField.draw` has an integer overflow.** Check: test.
  - Case: a field of 1 column holds `U+FE0F`. Insert `U+2764` before it, then draw.
  - Cause: the two join into one character of 2 cells, across the cursor. The
    scroll loop then subtracts more than it added.
  - Fix: when the next character ends after the cursor, set the offset to the
    cursor and stop.
- [x] **`TextField.insert` panics with its own text.** Check: test.
  - Case: `field.insert(field.text())` with the cursor at 0.
  - Cause: `@memcpy` gets memory that overlaps.
  - Fix: write the new bytes after the text, then use `std.mem.rotate` to move
    them to the cursor. Nothing moves while the function reads `added`.
  - Limit: the free space must hold the new bytes. This is true today.
- [x] **`Region.fill` has an integer overflow.** Check: test.
  - Case: a screen of 65535 columns, filled with a wide character.
  - Fix: add the width with `+|=`.

## Step 3: the other bugs

### Characters

- [x] **Equal regional letters all join.** Check: test. Four of `U+1F1E6` have a
      width of 2, and must have 4.
  - Fix: in `glyph.joined`, join a regional letter only as the second code point.
- [x] **After a joiner, each character joins a wide one.** Check: test. A wide
      letter, a joiner and `a` have a width of 2.
  - Fix: join only after an emoji, and only a symbol or an emoji. Keep `U+2640`,
    `U+2642` and `U+2695`, which have a width of 1 and are part of real sequences.
  - Test: a family, a person with a job, and the wrong case above.

### Escape codes

- [x] **`StyledText.appendAnsi` leaves the tail of some codes.** Check: test.
      `ESC ) 0 x` gives `0x`, and must give `x`.
  - Fix: add a state for the bytes `0x20` to `0x2F` after `ESC`. The byte after
    them ends the code.
- [x] **`StyledText` misreads a colour with colour space 0.** Check: test.
      `38:2:0:255:0:0` gives green, and must give red.
  - Fix: in the colon form, six parts have a colour space. Do not read it.
- [x] **`writeWithoutEscapes` leaves the last byte of an `ESC O` code.** Check:
      test. `a ESC O P b` gives `aPb`.
  - Fix: `ESC O` has three bytes.

### Input and widgets

- [x] **`ESC` and half a character give a key.** Check: test. The parser gives
      Alt with `U+00C3`.
  - Fix: in `Parser.finish`, give a key with Alt only for an ASCII byte.
- [x] **`Input.readCapabilities` can wait longer than `limit`.** Check: code.
  - Cause: with a part of a code, `fill` waits `escape_timeout` and not the rest
    of the limit. The wait can be 50 ms too long.
  - Fix: use the shorter of the two times.
  - Also document that an `Io` that cannot wait blocks until bytes come.
- [x] **`Splitter.highlight` restyles a cell outside its area.** Check: code.
  - Case: the second part is empty.
  - Fix: restyle one line when the first part fills the area.
- [x] **A `Dialog` with no buttons chooses button 0.** Check: test.
  - This is also true before the first `draw`.
  - Fix: with a count of 0, Enter gives `.used`.
- [x] **On Windows, Ctrl-C in `runProgram` can end the parent.** Check: code.
  - Fix: set a console control handler with `SetConsoleCtrlHandler` for the time
    of the wait.
  - This needs a Windows computer. The tests did not run there.

## Step 4: clipboard reading

`copyToClipboard` writes with OSC 52. The same code with `?` asks for the text:
`ESC ] 52 ; c ; ?`. The terminal replies with the text in base64.

Proposed use:

```zig
// On a key or a menu item.
try session.requestClipboard();
// The text comes later, as a paste does.
switch (try session.next(null)) {
    .text => |text| field.insert(text),
    else => {},
}
```

- The reply is a `.text` event. A program that accepts a paste needs no change,
  and no `switch` on `Event` breaks.
- The call does not wait. A terminal can ask the user first, or refuse. Then no
  event comes.
- The parser reads a reply only after a request. Without one, `ESC ]` stays Alt
  with `]`.
- A reply is longer than `sequence_len_max`. Give it in parts, as a long paste.
  Decode each group of 4 base64 bytes in the input buffer.
- A program cannot tell this text from a paste. Add a new event only when a
  program needs that.

Work:

1. Add a state to `Parser`, beside `in_paste`.
2. Add `requestClipboard` to `terminal.zig` and to `Session`.
3. Fuzz the parser with replies that stop early, and with wrong base64.
4. Try it in Ghostty, kitty and iTerm2. Record what each one does in
   `terminal.md`. Nobody tried this yet.

## Step 5: text size

The item in `ideas.md` was "(?) resizing", under "easier terminal text". We read
it as larger or smaller text. If it means the size of the window or of a panel,
`.resize` events and `Splitter` do that now.

kitty 0.40 added a code for the size of text, OSC 66. Its specification names no
other terminal.

- The code gives a scale from 1 to 7. A character then takes more rows and
  columns.
- A program detects support with cursor position reports.
- A terminal without support possibly shows nothing. The specification does not
  say.

Proposed use: `region.printScaled(text, 2, style)`. Without support, it writes
the text at the usual size.

Work:

1. Detect support in `Capabilities`.
2. Let a cell hold a scale. It has 2 bytes that are not used.
3. Mark the cells that a large character covers, so that `render` does not write
   them.
4. Write the first cell again when a covered cell changes.

Recommendation: wait. It helps in one terminal, and it changes the comparison of
cells. Large letters made from block characters work in each terminal, and can
come first if a program needs a large title.

## Step 6: kitty graphics

The protocol shows images. Its specification names Ghostty, Konsole, WezTerm,
iTerm2, Warp and others. Some have only a part of it.

- The code is `ESC _ G`, with keys and base64 data in parts of 4096 bytes.
- It accepts PNG, or RGB and RGBA pixels. `stdx` then needs no image decoder.
- A program asks for support with a query before the device attributes. This fits
  `Capabilities.query`.
- An image is not a cell. A menu over an image needs care.

The protocol has two ways to place an image:

| Way                       | How                                   | Good                                         | Bad                                        |
| ------------------------- | ------------------------------------- | -------------------------------------------- | ------------------------------------------ |
| A placement at the cursor | `Session` writes it after each change | More terminals                               | `Screen` does not know about the image     |
| Unicode placeholders      | Cells hold `U+10EEEE` and marks       | The diff, popups and scroll work as for text | kitty 0.28 or later. Check other terminals |

Recommendation: placeholders, if Ghostty supports them. Check that first.

Work:

1. Detect support. Teach the parser to skip a late `ESC _` reply.
2. Send and delete an image, with an identifier.
3. Add `region.drawImage(id)`, which fills the region with placeholders.
4. Give a fallback: a text that the program chooses.

Do not start this step until a program needs images.

## Not in this plan

- `os.TerminalGuard` has two serious bugs, and `Session` uses it. The Windows
  console has two bugs that change the input. These are `stdx.os` items, and stay
  in [ideas.md](ideas.md). Do them with step 1 if you work on `Session`.
- A `Session` with `.interrupt_keys = .signals` does not draw again after Ctrl-Z.
  [terminal.md](../src/Io/Terminal/terminal.md) lists this limit.
