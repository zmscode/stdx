# Review of the `stdx.http` ideas

_Written 2027-01-01, with Zig 0.17.1. The section is `stdx.http` (maybe
`stdx.net`) of [ideas.md](ideas.md). No code changed._

## Verdict

Do not make `stdx.http` or `stdx.net` now. `std` has most of the types in the
list, and no project of ours sends HTTP requests with Zig.

One gap is real: a time limit for a whole request. It is not special to HTTP, so
put it in `stdx.Io` when a program needs it.

## Who would use it

We searched our Zig projects for `std.http`, `std.Io.net` and `std.Uri`.

- `toolsx` runs a small local server for its documentation pages. It uses
  `std.http.Server`, and its routes are about 200 lines of direct code.
- `effects` parses one address in an example.
- We found no use of `std.http.Client`.

The [style guide](style.md) asks for a use in more than one project.

## The types

| Idea           | What exists                              | Recommendation                          |
| -------------- | ---------------------------------------- | --------------------------------------- |
| Ports          | `u16`, and `stdx.math.Bounded` for 1 up  | Drop                                    |
| HTTP endpoints | `std.Uri`                                | Drop                                    |
| URL            | `std.Uri`                                | Drop                                    |
| Status codes   | `std.http.Status`, with class and phrase | Drop                                    |
| Cookies        | Nothing                                  | Wait for a client that needs a session  |
| Caches         | Nothing                                  | Drop. Think again only with a real need |

Cookies and caches have long specifications (RFC 6265 and RFC 9111) with
security rules. A partial version is a risk, because it looks complete.

One small type can be useful later: a host name and a port in one text, such as
`example.com:8080`. `std.Io.net.IpAddress.parseLiteral` reads IP addresses, not
host names. `baskingspot/stdx` has this as `net.HostPort`. Add it when a setting
or a flag needs it. Its `parse` function would then work in `stdx.flags` and
`stdx.env`.

## The set of options

An `EnumSet` is the wrong shape. It can say that an option is on, but
`max retries` and `timeout_ms` need a number. A struct with defaults is the
correct shape, as in `std`.

| Option                | `std.http.Client`           | What is missing          |
| --------------------- | --------------------------- | ------------------------ |
| Keep connection alive | `keep_alive`                | Nothing                  |
| Redirects             | `redirect_behavior`         | Nothing                  |
| Streaming             | `request` and its reader    | Nothing                  |
| Time limit            | Not in `fetch`              | A limit for all the work |
| Max retries           | Nothing                     | All of it                |

## Time limit

`fetch` has no time limit. A server that accepts a connection and then sends
nothing keeps the program waiting. The connect functions take a `timeout`, but
`std.Io.Threaded` panics with `TODO` when you set one.

Cancellation solves this with no change to `std`. Run the request and a timer in
an `std.Io.Select`, and cancel the one that loses. We tested it: a `fetch` from a
silent local server stopped after 200 ms. The test ran on macOS, with plain HTTP
and `std.testing.io`. We did not test TLS, a slow DNS answer, Linux or Windows.

A helper could look like this:

```zig
const response = try stdx.Io.withTimeout(io, .fromSeconds(5), fetch, .{ &client, url });
```

It works for each function that can be cancelled, not only for requests. It
needs an `Io` that can run two tasks at the same time. It is also a first step
for the idea "make async io easier".

## Retries

Wait. A retry is safe only when the server can receive the request two times.
`std.http.Method.idempotent` tells this for the method, but not for each server.
A retry also needs a delay that grows, a limit, and a rule for which errors to
try again. Write it for the first program that needs it.

## Names and formatting

- If a module comes later, name it `net` when it holds hosts and addresses, and
  `http` when it holds requests. Do not make one module for both.
- The `stdx.fmt` idea "formatting for network inputs" can also go. IP addresses
  already format themselves, a port is a number, and a method is an enum.

## Changes to `ideas.md`

We recommend these. We did not make them.

1. Move the concrete types to `## rejected`, but keep cookies as an open item.
2. Move the `EnumSet` to `## rejected`.
3. Add "a time limit for a call" under `stdx.Io`.
