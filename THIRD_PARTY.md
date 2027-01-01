# Third-party code

`stdx` is MIT ([LICENSE](LICENSE)). This file lists the code that comes from other
projects.

## baskingspot/stdx

[baskingspot/stdx](https://github.com/baskingspot/stdx), commit `73c3634`, MIT.

| File here                             | Adapted from                             | Changes                                                      |
| ------------------------------------- | ---------------------------------------- | ------------------------------------------------------------ |
| `src/time/rfc3339.zig`                | `src/time/rfc3339.zig`                   | New names, a public `Date` and `Time`                        |
| `src/time/Date.zig` (`fromEpochDay`)  | `src/time/rfc3339.zig` (`civilFromDays`) | A range check and new names                                  |
| `src/log/Throttle.zig`                | `src/time/RateLimit.zig`                 | `Io.Duration` and `Io.Timestamp` values, a minimum interval  |
| `src/mem/mem.zig` (`findWord`)        | `src/mem.zig`                            | New names                                                    |
| `src/mem/mem.zig` (`findLastNonZero`) | `src/mem.zig` (`lastIndexOfNonZero`)     | A new name, and an empty input is permitted                  |
| `src/sort/sort.zig`                   | `src/sort.zig` (`nth`, `select`)         | The partition is a function, and the check uses `stdx.debug` |
| `src/heap/BumpArenaAllocator.zig`     | `src/heap/bump.zig`                      | Chunk sizes at run time, and new names                       |
| `src/heap/SizeClassPool.zig`          | `src/heap/size_class_pool.zig`           | Own free lists, aligned blocks, `reset`                      |
| `src/shell/shell.zig`                 | `src/shell.zig` (`quote`, `word`)        | No SIMD, and `.posix` quotes a leading `=`                   |

`src/json/jsonc.zig` is new code that follows `src/jsonc.zig` at commit `e35cecd`.
It also blanks comments and trailing commas for `std.json`. The API is different.

The date algorithms are `civil_from_days` and `days_from_civil` by Howard Hinnant.

```text
MIT License

Copyright (c) 2026 Matt Robenolt

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## baskingspot/testingx

[baskingspot/testingx](https://github.com/baskingspot/testingx), commit `609f009`, MIT.

| File here                          | Adapted from            | Changes                                                   |
| ---------------------------------- | ----------------------- | --------------------------------------------------------- |
| `src/testing/check.zig`            | `src/check.zig`         | No runner hooks, stderr stays visible, `shrink` is public |
| `src/testing/tests/check_test.zig` | `src/check.zig` (tests) | A separate file, and new tests                            |

```text
MIT License

Copyright (c) 2026 baskingspot contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## direnv

The byte classes of the `.bash` and `.fish` dialects in `src/shell/shell.zig` come
from [direnv](https://github.com/direnv/direnv), through baskingspot/stdx.

```text
MIT License, Copyright (c) 2019 zimbatm and contributors.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## ratatui

[ratatui](https://github.com/ratatui/ratatui), commit `6db589a`, MIT. The code is
new Zig code that follows these parts.

| File here                    | Follows                                | Changes                                           |
| ---------------------------- | -------------------------------------- | ------------------------------------------------- |
| `src/Io/Terminal/screen/render.zig` | The buffer diff and the cell writer    | One pass that keeps the shown grid, no swap       |
| `src/Io/Terminal/screen/cell.zig`   | `Cell`                                 | 24 bytes, no memory on the heap                   |
| `src/Io/Terminal/widgets/controls/ListState.zig` | `ListState`                         | The program gives the count                       |
| `src/Io/Terminal/widgets/controls/scrollbar.zig` | The size and place of the thumb      | It counts in half rows                            |

```text
The MIT License (MIT)

Copyright (c) 2016-2022 Florian Dehau
Copyright (c) 2023-2026 The Ratatui Developers

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## CSS colour names

The table in `src/grammars/svg/colour_names.zig` has the 148 names and values of
the named colours of
[CSS Color Module Level 4](https://www.w3.org/TR/css-color-4/#named-colors). A
script took them from the specification on 2027-01-02. The specification is
copyright of the World Wide Web Consortium, under the W3C software and document
licence.
