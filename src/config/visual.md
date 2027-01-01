# Diagrams of stdx.config

## Which value wins

A later step replaces the value of an earlier step.

```mermaid
flowchart LR
    A["Defaults of the type"] --> B["config.zon"] --> C["Flags, with override"] --> D["apply"]
    D --> E["stdx.log"]
    D --> F["stdx.Io.Terminal"]
    C --> G["Your own code"]
```
