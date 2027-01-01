# Diagrams of stdx.Io.Terminal

## One turn of a full screen program

A program draws the whole frame, and the screen writes only the changes.

```mermaid
sequenceDiagram
    participant P as Program
    participant S as Session
    participant T as Terminal
    P->>S: frame()
    S-->>P: Region, empty
    P->>P: draw all parts
    P->>S: render()
    S->>T: codes for the changed cells
    T->>S: bytes of a key or a mouse action
    P->>S: next(timeout)
    S-->>P: Event, or null
```

## Life of a session

`pause` gives the terminal back for another program.

```mermaid
stateDiagram-v2
    [*] --> Running: start
    Running --> Paused: pause
    Paused --> Running: unpause
    Running --> Paused: runProgram
    Running --> [*]: stop
    Paused --> [*]: stop
```

## Which part to use

The choice depends on who owns the terminal.

```mermaid
flowchart TD
    Q{"Do you take the full screen?"}
    Q -->|"no"| A["writeStyled and the draw functions"]
    Q -->|"yes"| B{"Do you do the setup yourself?"}
    B -->|"no"| C["Session"]
    B -->|"yes"| D["Screen, RawMode and Input"]
```
