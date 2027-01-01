# Diagrams of stdx.json

## The path of a text through `parse`

The fast parser gives up on what it cannot read, and `std.json` then makes each error.

```mermaid
flowchart TD
    text["Your text"] -->|".json5 becomes JSON first"| fits{"Can the fast parser make T?"}
    fits -->|"yes"| fast["Fast parser"]
    fits -->|"no"| std["std.json (.jsonc: comments blanked)"]
    fast -->|"gives up"| std
    fast -->|"success"| value["Value of T"]
    std -->|"success"| value
    std -->|"failure"| error["Error, line and column"]
```
