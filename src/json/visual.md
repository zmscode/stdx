# Diagrams of stdx.json

## The path of a text through `parse`

Two parsers can read a text. The second one makes each error.

```mermaid
flowchart TD
    text["Your text"] --> dialect{"dialect"}
    dialect -->|".json5"| translate["fromJson5: new JSON text"]
    dialect -->|".json or .jsonc"| supported
    translate --> supported{"Can the fast parser make T?"}
    supported -->|yes| fast["Fast parser"]
    supported -->|no| blank
    fast -->|"text fits"| value["Value of T"]
    fast -->|"gives up"| blank["JSONC only: copy with spaces over comments"]
    blank --> std["std.json"]
    std -->|success| value
    std -->|failure| error["Error, with line and column in Diagnostic"]
```
