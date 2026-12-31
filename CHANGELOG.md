# Changelog

The format is [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- `stdx.debug`, `stdx.flags`, `stdx.fmt`, `stdx.log`, `stdx.Uuid` and `stdx.zon`.
- `stdx.mem.lines`, `stdx.testing.expectFile`, `stdx.time` and `stdx.log.Throttle`.
- `stdx.fmt.parseDecimal`.
- `stdx.mem.findWord`, `stdx.mem.findLastNonZero`, `stdx.sort` and `stdx.shell`.
- `stdx.math` and `stdx.simd`.
- The `log_export` and `snapshot_update` build options.
- `zig build lint`.
- `zig build docs`, which builds the API pages, serves them at
  <http://127.0.0.1:47180> and opens them. It has the options `--port` and
  `--no-open-browser`, and its own theme and fonts.
- In the docs pages: a sidebar that lists each module with its summary,
  functions and types, Back and Forward buttons, the full name as the heading,
  and coloured code examples.
- `tools.addDocs`, for a project that depends on `stdx`.
- A usage example in the doc comment of each public function of `stdx.math`.
- `stdx.config` and `stdx.zon.writeTemplate`.
- `stdx.testing.check` and `stdx.testing.Gen`.
- `stdx.fmt.parseBool`, with an `ignore_case` option.
- `stdx.fmt.parseFloat`, a strict float parser, and `stdx.fmt.parseDuration`.
- `std.Io.Duration` flags in `stdx.flags`, such as `--timeout=1m30s`.
- `stdx.mem.ByteSize`, `stdx.fmt.parseByteSize`, and byte size flags in
  `stdx.flags`, such as `--memory=1.5GiB`.

### Changed

- `zig build test` also tests the docs server.
- `stdx.flags` refuses `+` and `_` in an integer value.
- `stdx.zon.Document` refuses `+` and `_` in a list index.
- `stdx.flags` accepts each boolean spelling of `stdx.fmt.parseBool`, such as
  `--verbose=1`.
- `stdx.fmt.parseBool` also accepts `T`, `TRUE`, `F` and `FALSE`.
- `stdx.flags` refuses `nan`, `inf`, hexadecimal, `+` and `_` in a float value.
- The design notes of `stdx.fmt` are now comments in its source file.

### Removed

- `stdx.fmt.eql` and `stdx.fmt.findScalar`. Use `std.mem`.

### Fixed

- `stdx.zon` syncs a new file before it replaces the old one.
