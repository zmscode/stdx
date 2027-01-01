# Diagrams of stdx.trace

## From an event to the file

Each thread has its own ring. A crash handler writes the same file.

```mermaid
sequenceDiagram
    participant M as "Main thread"
    participant T as "Other thread"
    participant R as "Rings"
    participant F as "JSON file"
    M->>R: start, which empties the rings
    M->>R: begin, counter, end
    T->>R: begin, end
    Note over R: A full ring replaces its oldest events
    alt The program ends well
        M->>F: writeFile
    else Panic or segmentation fault
        T->>R: stop all recording
        T->>F: write the crash dump
    end
```
