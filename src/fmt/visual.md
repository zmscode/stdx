# Diagrams of stdx.fmt

## How `parseValue` selects a parser

The type decides. The checks run from top to bottom.

```mermaid
flowchart TD
    type{"The type T"}
    type -->|"[]const u8"| same["The text itself"]
    type -->|bool| bool["parseBool, default options"]
    type -->|"std.Io.Duration"| duration["parseDuration"]
    type -->|"stdx.mem.ByteSize"| size["parseByteSize"]
    type -->|"std.Io.net.IpAddress"| address["parseIpAddress"]
    type -->|integer| decimal["parseDecimal"]
    type -->|float| float["parseFloat"]
    type -->|"enum, struct or union with parse"| own["T.parse"]
    type -->|"enum without parse"| tag["The tag with this name"]
```
