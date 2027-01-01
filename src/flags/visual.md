# Diagrams of stdx.flags

## A wrong command or flag name

`Settings.closest` and `confirm` decide what occurs.

```mermaid
flowchart TD
    A["Wrong name"] --> B{"Is a name near?"}
    B -- no --> E["error.InvalidArguments"]
    B -- yes --> C{"closest"}
    C -- ".hint" --> H["error.InvalidArguments, with a hint"]
    C -- ".run" --> D{"confirm?"}
    D -- no --> U["Use the name, and write a note"]
    C -- ".ask" --> F{"Can it ask?"}
    D -- yes --> F
    F -- no --> H
    F -- yes --> G{"Answer is y or yes?"}
    G -- yes --> V["Use the name"]
    G -- no --> H
```
