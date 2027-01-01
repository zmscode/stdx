# Diagrams of stdx.Io

## A write to a full BoundedWriter

The function and `on_full` decide what occurs at `size_max`.

```mermaid
flowchart TD
    full["The write passes size_max"] --> how{"Which function?"}
    how -->|"printOrFlush, writeAllOrFlush"| one{"Write alone fits size_max?"}
    one -->|"yes"| send["Send the old text on, then add"]
    one -->|"no"| error["error.LimitExceeded"]
    how -->|"writeJson, writeZon"| error
    how -->|"others"| mode{"on_full"}
    mode -->|".fail"| error
    mode -->|".truncate"| cut["Add what fits, end with '...'"]
```
