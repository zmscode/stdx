# Diagrams of stdx.mem

## The life of a slot

Each change of a slot changes its generation. An old handle then does not match.

```mermaid
stateDiagram-v2
    [*] --> unused: init
    unused --> live: add (generation 1)
    live --> free: remove (generation + 1, even)
    free --> live: add (generation + 1, odd)
    live --> retired: remove (no generation left)
```
