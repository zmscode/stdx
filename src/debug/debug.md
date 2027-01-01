# stdx.debug

Assertions with a message, checked in every build mode.

## When to use it

- A fact must hold, only a bug can break it, and you want a message in the report.
- The check must stay in a release build.
- A library must reject a wrong argument of its caller.

## What is in it

### Checks

- `assert`: panics with your message when a fact is false. Use it by default.
- `internalAssert`: the same check. Use it in a library, for a bug of the library.
- `guard`: checks the input of a caller. The place in the code is the message.
- `assertComptime`: stops the build. Use it for a fact known at compile time.

### Stops

- `panic`: stops the program with a message. It is the panic of the Zig library.
- `fatal`: logs a message and exits with status 1. Use it when there is no bug.

## Example

A queue has a fixed number of slots. It checks its size and each index.

```zig
const capacity = 8;
// The size is known when the program is built, so a bad size stops the build.
stdx.debug.assertComptime(capacity > 0, "a queue needs slots", .{});

// The index comes from the caller, so a bad index is a wrong input.
const index: usize = 3;
stdx.debug.guard(index < capacity, @src());

// The count comes from this code, so a bad count is a bug.
const used_count: usize = index + 1;
stdx.debug.assert(used_count <= capacity, "{d} of {d} slots", .{ used_count, capacity });
```

## Design

`std.debug.assert` does not check in ReleaseFast and ReleaseSmall. There, a false
condition is undefined behaviour. These checks stay on in every build mode, so a
release build stops at the same place with the same message.

The check functions are `noinline`, so that the stack trace starts at the line
that failed. That costs a call for each check. Measure before you use one in a
hot loop.

## Limits

- You cannot turn the checks off. A build option for this is an idea in
  `docs/ideas.md`.
- The program computes the values of the message also when the check passes.
- By default, a ReleaseSmall build writes the message, but no stack trace.
- A panic cuts a message after 4,096 bytes.
