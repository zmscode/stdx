# Diagrams of stdx.heap

## Which allocator to use

Start with what you need from memory.

```mermaid
flowchart LR
    need{"What do you need?"}
    need -->|"short-lived items"| limit{"Fixed limit?"}
    limit -->|"yes, a buffer"| scope["ScopeArenaAllocator"]
    limit -->|"no"| bump["BumpArenaAllocator"]
    need -->|"blocks of a few sizes"| pool["SizeClassPool"]
    need -->|"text by key"| dict["Dict"]
    need -->|"control of a program"| watch{"Which control?"}
    watch -->|"peak or budget"| counting["CountingAllocator"]
    watch -->|"lines and lifetimes"| stats["StatsAllocator"]
    watch -->|"nothing after setup"| startup["StartupAllocator"]
```
