# Diagrams of stdx.csv

## Where a row lives

Each call of `next` writes over the row before it.

```mermaid
sequenceDiagram
    participant C as Your code
    participant R as Reader
    participant B as Your buffers
    participant S as std.Io.Reader
    C->>R: next
    R->>S: read bytes up to the end of the row
    R->>B: write the fields
    R-->>C: slices into your buffers
    C->>R: next
    R->>B: write over the old row
    Note over C,B: The old slices are not valid now
```
