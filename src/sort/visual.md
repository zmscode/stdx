# Diagrams of stdx.sort

## The rounds of nth

Each round keeps only the part that has index `n`, and a limit stops bad pivots.

```mermaid
flowchart TD
    start["Range: all items"] --> small{"One item or none left?"}
    small -->|"yes"| done["items[n] is in place"]
    small -->|"no"| rounds{"Rounds left?"}
    rounds -->|"no"| sort["std.mem.sortUnstable on the range"]
    sort --> done
    rounds -->|"yes"| split["Split around the pivot: before, equal, after"]
    split --> where{"Where is n?"}
    where -->|"equal part"| done
    where -->|"before or after"| keep["Keep only that part"]
    keep --> small
```
