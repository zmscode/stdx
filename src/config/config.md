# stdx.config

The settings of a program that uses `stdx`, in a `config.zon` file.

```zig
// Make the file, for example from an `init` command.
try stdx.config.writeDefault(io, .cwd(), "config.zon");

// Load it.
var parsed = try stdx.zon.read(stdx.config.Config, gpa, io, .cwd(), "config.zon", .{});
defer parsed.deinit();
stdx.log.setLevel(parsed.value.log_level);
```

The default text is `default_zon` in [config.zig](config.zig). Each setting in it is a comment, so a new file changes nothing.

To add a setting, add a field to `Config` and its lines to `default_zon`. A test fails if the two do not agree.
