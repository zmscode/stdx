# Diagrams of stdx.syntax

## From an error to its place

The returned error gives the kind. The diagnostic gives the place.

```mermaid
sequenceDiagram
    participant C as Caller
    participant P as Your parser
    participant R as Cursor
    C->>P: text and a Diagnostic
    P->>R: take, eat, peek
    P->>R: place() at the error
    R-->>P: Place, with line and column
    P-->>C: the error, and the filled Diagnostic
```
