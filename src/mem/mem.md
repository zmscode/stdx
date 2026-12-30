# ideas:

- a string splitter that let's you tokenize and specify whether it includes a bool for including or excluding empty values

    ```zig
    //e.g.

    var first = std.mem.splitScalar(u8, "a,,b", ',');
    //outputs `[a][][b]` -> includes empty values
    var second = std.mem.tokenizeScalar(u8, "a,,b", ',');
    // outputs `[a][b]` -> excludes empty values
    ```
