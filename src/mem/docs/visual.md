# Diagrams of stdx.mem

## The life of a SlotMap slot

The generation is odd while the slot holds a value, so an old handle does not match.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> unused: init
    unused --> live: add, generation 1
    live --> free: remove, even
    free --> live: add, odd
    live --> retired: remove at the last generation
```
