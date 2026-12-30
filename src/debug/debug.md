# ideas:

- replace `assert` with an assert with a specific message

    ```zig
    // e.g.

    pub fn panic(comptime format: []const u8, args: anytype) noreturn {
        std.debug.panic(format, args);
    }

    pub inline fn assert(ok: bool, comptime message: []const u8, args: anytype) void {
        if (!ok) {
    		@branchHint(.cold);
    	    panic(message, args);
        }
    }
    ```

## Planned: a build option for the checks

`debug.assert` stays on in every build mode, unlike `std.debug.assert`. Once
`stdx` has its configuration support, let the program choose:

```bash
zig build -Dassert_checks=safe
```

| Value              | `assert` and `internalAssert` are checked in            |
| ------------------ | ------------------------------------------------------- |
| `always` (default) | every build mode, as they are now                       |
| `safe`             | Debug and ReleaseSafe only (`std.debug.runtime_safety`) |

- A build option, not a runtime setting: the check can then compile to nothing.
- A check that is off is skipped. It does not become `unreachable`, so a false
  condition is not illegal behaviour, unlike `std.debug.assert`.
- The condition is still evaluated when it has side effects.
- `guard` checks the caller's input, so it stays on with either value.
- `assertComptime`, `panic` and `fatal` are not affected.
- A project that depends on `stdx` passes the option on, as with `log_export`.
