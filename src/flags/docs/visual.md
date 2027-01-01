# Diagrams of stdx.flags

## A wrong command or flag name

With a near name, `Settings.closest` and `confirm` decide what occurs.

```mermaid
flowchart TD
    wrong["Typed --prot"] --> mode{"closest"}
    mode -->|".run"| confirm{"The flag has confirm?"}
    mode -->|".ask"| ask{"Can ask, and the answer is y or yes?"}
    confirm -->|"yes"| ask
    confirm -->|"no"| use["Use --port"]
    ask -->|"yes"| use
    ask -->|"no"| error["error.InvalidArguments, with a hint"]
    mode -->|".hint, the default"| error
```
