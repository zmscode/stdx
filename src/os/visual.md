# Diagrams of stdx.os

## Choose how to run a program

Select the function from what the program and the caller need.

```mermaid
flowchart TD
    A["Run a program"] --> B{"Must it see a terminal?"}
    B -->|yes| P["Pty.spawn"]
    B -->|no| C{"Use the output before the end?"}
    C -->|yes| S["runStreaming"]
    C -->|no| R["run"]
```

## A run with a limit

A signal from the terminal does not reach the group of the program, so `run`
handles it.

```mermaid
sequenceDiagram
    participant C as Caller
    participant R as run
    participant P as Process group
    C->>R: run(argv, options)
    R->>P: spawn in a new group
    loop each 5 ms
        R->>P: check time and memory
    end
    alt a limit is passed
        R->>P: SIGKILL to the group
        R-->>C: status timed_out or memory_exceeded
    else SIGINT, SIGTERM, SIGHUP or SIGQUIT comes
        R->>P: SIGKILL to the group
        R-->>C: the signal gets its earlier effect
    else the program ends
        R-->>C: status, output and times
    end
```
