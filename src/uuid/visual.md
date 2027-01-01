# Diagrams of stdx.uuid

## The 128 bits of a version 7 ID

The time has the most significant bits, so a sort of the bytes is a sort by time.

```mermaid
packet
    0-31: "high: Unix time in ms"
    32-47: "high, continued"
    48-51: "7"
    52-63: "middle: part of ms"
    64-65: "var"
    66-95: "low: random"
    96-127: "low, continued"
```
