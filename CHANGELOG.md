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
- `zig build docs`.
- `stdx.config` and `stdx.zon.writeTemplate`.
- `stdx.testing.check` and `stdx.testing.Gen`.
- `stdx.fmt.parseBool`.

### Changed

- `stdx.flags` refuses `+` and `_` in an integer value.
- `stdx.zon.Document` refuses `+` and `_` in a list index.
- `stdx.flags` accepts each boolean spelling of `stdx.fmt.parseBool`, such as
  `--verbose=1`.
- The design notes of `stdx.fmt` are now comments in its source file.

### Removed

- `stdx.fmt.eql` and `stdx.fmt.findScalar`. Use `std.mem`.

### Fixed

- `stdx.zon` syncs a new file before it replaces the old one.
