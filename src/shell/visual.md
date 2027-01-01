# Diagrams of stdx.shell

## Text, words and shell lines

`split` reads a line into words. `quote` does the opposite.

```mermaid
flowchart LR
    L["Command line of a person"] -->|split| W["Words"]
    W -->|"os.run, with no shell"| P["Program"]
    W -->|writeCommand| S["Line that is safe to paste"]
    V["Name and value"] -->|"writeExport, writeList, writeUnset"| E["Line for eval or source"]
```
