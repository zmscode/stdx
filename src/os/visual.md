# Diagrams of stdx.os

## A run with a limit

A signal from the terminal does not reach the group of the program, so `run` handles it.

```mermaid
sequenceDiagram
    participant C as Caller
    participant R as run
    participant P as Process group
    C->>R: run(argv, options)
    R->>P: spawn in a new group
    loop every 5 ms
        R->>P: check time and memory
    end
    alt a limit is passed
        R->>P: SIGKILL
        R-->>C: timed_out or memory_exceeded
    else SIGINT, SIGTERM, SIGHUP or SIGQUIT
        R->>P: SIGKILL
        R->>C: raise the signal again
    else the program ends
        R-->>C: status, output and times
    end
```
