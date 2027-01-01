# Diagrams of the stdx.Io.Terminal widgets

## Data flow of a terminal panel

A `TerminalPane` joins a program, an emulator and a view. A task reads the output.

```mermaid
flowchart LR
    C["program in a Pty"] -->|"output, read by a task"| Q["queue"]
    Q -->|"update()"| E["Emulator"]
    E -->|"draw()"| R["Region of a Screen"]
    V["events"] -->|"handle()"| P["TerminalPane"]
    P -->|"input bytes"| C
    E -->|"replies"| C
```

## One frame with controls

The program keeps the state. Each frame draws it, and each event changes it.

```mermaid
flowchart LR
    S["state of the program"] -->|"draw(area)"| R["Region"]
    R -->|"Hits.add"| H["Hits"]
    N["Session.next"] --> F{"Focus.handle took it?"}
    F -->|"no"| H
    H -->|"handle(event) of that part"| S
```
