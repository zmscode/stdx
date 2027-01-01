# Diagrams of the stdx.Io.Terminal widgets

## The data of a TerminalPane

A task reads the program, and the pane takes that output only in `update`.

```mermaid
sequenceDiagram
    participant P as Program in a Pty
    participant T as Read task
    participant A as TerminalPane
    participant E as Emulator
    P->>T: output
    T->>A: chunk in the queue
    Note over A: update()
    A->>E: feed(chunk)
    E-->>A: takeReplies()
    A->>P: replies
    Note over A: draw, then handle
    A->>P: input bytes of a key or the mouse
```
