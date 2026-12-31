# stdx.shell

A program that writes shell text must quote each value. `std` has no function
for that.

```zig
try out.writeAll("export NAME=");
try stdx.shell.quote(.posix, out, value);
```

To run a program, pass an argument list to `std.process` and build no shell
text. Use `quote` for a script or a line that a shell reads later.

| Dialect  | Shells                | `it's` becomes |
| -------- | --------------------- | -------------- |
| `.posix` | `sh`, dash, bash, zsh | `'it'\''s'`    |
| `.bash`  | bash, zsh             | `$'it\'s'`     |
| `.fish`  | fish                  | `'it\'s'`      |

- Use `.fish` for fish. The other two forms are wrong there for some values.
- A shell word cannot hold a zero byte.
- Do not write the word first in a command, where `a=b` sets a variable.
- baskingspot leaves `=ls` without quotes in `.posix`, and zsh then expands it.
  This copy quotes a leading `=`.
