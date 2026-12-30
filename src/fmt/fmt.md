# ideas:

- concise string functions (reducing boilerplate with "u8")

    ```zig
    // e.g.

    stdx.mem.eql(first, second);
    // v.s.
    std.mem.eql(u8, first, second);
    ```

- `parseBool` that allows multiple forms of text/number
  boolean options to parse

    ```zig
    // e.g.

    pub fn parseBool(raw: []const u8) ?bool {
        return static_map.String(bool, .{
    	    .{ "true", true },
    	    .{ "TRUE", true },
    	    .{ "True", true },
    	    .{ "t", true },
    	    .{ "T", true },
    	    .{ "1", true },
    	    .{ "false", false },
    	    .{ "FALSE", false },
    	    .{ "False", false },
    	    .{ "f", false },
    	    .{ "F", false },
    	    .{ "0", false },
        }).get(raw);
    }
    ```

- `parseInt` that allows multiple forms of text/number
  options to parse

    ```zig
    // e.g.

    // https://github.com/baskingspot/stdx/blob/main/src/fmt/atoi.zig

    pub Options = struct {
    	overflow: Overflow = .checked,
        leading_zeros: LeadingZeros = .allow,
        plus_sign: PlusSign = .allow,
        negative_zero: NegativeZero = .allow,
    };

    pub fn parseInt(raw: []const u8, options: Options) ?bool {
    	// ...
    }
    ```
