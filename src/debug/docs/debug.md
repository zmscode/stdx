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

## Defaults

- The module has no options.
- `fatal` exits with status 1. You cannot change it.
- A panic message has at most 4,096 bytes. `std` cuts a longer one.

## Behaviour

- The checks keep no state and do not allocate.
- Each check stops the program in all build modes. At compile time, a false
  fact stops the build.
- `args` is evaluated also when the fact is true.
- `fatal` does not write a stack trace.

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
