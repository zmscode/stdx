# Maths rules in config.zon

_Written 2027-01-01, for discussion. No code for this exists. It follows
[ideas-feasibility.md](ideas-feasibility.md)._

The idea: a program, or the person who runs it, selects how the maths of `stdx`
behaves. This document gives the good points and the bad points.

## What a rule could be

"Maths rules" holds three kinds of choice. They have very different risks.

| Kind | Examples | Who knows the correct answer |
| --- | --- | --- |
| **Meaning:** changes the result of a calculation | Overflow fails, saturates or wraps. NaN is permitted. Tolerance of `==` | The programmer |
| **Policy:** changes a business result | Rounding of tax. Decimals of a price | The owner of the business |
| **Presentation:** changes input and output only | Kilometres or miles. Degrees or radians on screen. Decimals shown | The user of the program |

## Four places to put a rule

| | Where | Read when | Who can change it |
| --- | --- | --- | --- |
| A | `config.zon`, next to the program | The program runs | Each user |
| B | A `.zon` file that the source imports | The build | The developer |
| C | A build option, such as `-Dlog_export` | The build | The person who builds |
| D | A comptime argument or a function name | The build | The developer, at each call |

D is what the code does now: `mulDiv(..., .up)` and
`Geometry(T, options)`.

## A: rules that config.zon sets at run time

### Good

- A change needs no new build.
- One binary can serve users with different needs.
- The rules are in one place that a person can read.
- It uses `stdx.config`, which exists.

### Bad

- **A text edit changes what the code means.** A programmer writes a sum and
  expects an error on overflow. A user selects "saturate". The program then
  continues with a wrong number, and shows no error.
- **The tests cover one setup only.** Three overflow rules and three rounding
  rules make nine programs. Each one needs tests.
- **It needs a global variable.** The style guide says to pass such things as
  parameters. With threads, a change of the rule needs an atomic value.
- **It changes libraries too.** A dependency that uses `stdx` gets the rule of the
  user, although its author did not expect it.
- **It cannot change types.** "Saturate" returns a number and "fail" returns a
  number or an error. One function must have the type that covers both, so each
  caller handles an error that cannot occur with "saturate".
- **It costs speed.** Each operation reads the rule and branches. The compiler
  cannot remove the other paths.
- **It does not work at comptime,** because no file is loaded then.
- **A bug report is not enough.** To repeat a result, you also need the file of
  the user.

## B: a file that the build reads

We made a small prototype. It works with Zig 0.17.1.

```zig
// math_rules.zon contains: .{ .overflow = .saturate }

// In the root file of the program, as `std_options` does:
pub const math_rules: stdx.math.Rules = @import("math_rules.zon");

// In stdx:
const root = @import("root");
pub const rules: Rules = if (@hasDecl(root, "math_rules")) root.math_rules else .{};
```

`stdx.math.Rules` does not exist. It is the name in this proposal.

### Good

- The rules are still in a readable `.zon` file.
- The compiler checks each name, and removes the paths that are not used.
- No global variable changes while the program runs.
- The types can change with the rule.

### Bad

- A change needs a build.
- One rule covers the whole program, also each dependency. That is the most
  important problem of A, and it stays.
- The reader of a call cannot see what it does. They must find the file.

## C: a build option

The same good and bad points as B. It is shorter to write, but the rule is then
on the command line and not in the source. It fits a choice such as the format of
a log file. It does not fit a choice that changes results.

## By kind of rule

| Rule | A: run time | B: build file | D: at the call |
| --- | --- | --- | --- |
| Overflow, NaN, tolerance | No | Possible, not advised | **Yes** |
| Rounding and decimals of money | Only in the settings of the program | Possible | **Yes** |
| Units and decimals on screen | **Yes** | No need | Pass the value from the settings |

## Presentation rules need no new code

The types of `stdx.math` hold one unit inside, and you select the unit at output.
So a user setting is a field in the settings of the program:

```zig
const Settings = struct {
    // .km or .mi
    distance_unit: stdx.math.Distance.Unit = .km,
};

// Later:
try writer.print("{d:.1} {t}", .{ run.to(settings.distance_unit), settings.distance_unit });
```

This gives the most useful part of the idea. It changes what a person sees, and
it cannot change a result.

## Advice

1. Do not let `config.zon` change the meaning of a calculation.
2. Keep overflow and rounding at the call (D). The name or the argument tells the
   reader what occurs.
3. Put presentation choices in the settings of each program, as above.
4. Do not add a `stdx.math` section to `config.zon` now. If two programs repeat the
   same presentation fields, make a chunk for them, as `stdx.log.Settings` is.

## Questions

1. Which rule did you have in mind: meaning, policy or presentation?
2. Must a person change it without a new build?
3. Is there one real program that needs it?
