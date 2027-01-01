# Diagrams of stdx.heap

## Which allocator to use

Start with the question that you have about memory.

```mermaid
flowchart TD
    question{"What do you need?"}
    question -->|"allocate short-lived items"| size{"Is there a fixed limit?"}
    question -->|"reuse blocks of a few sizes"| pool["SizeClassPool"]
    question -->|"watch or limit a program"| watch{"What must you know?"}
    question -->|"keep text by key"| dict["Dict"]
    size -->|"yes, a buffer"| scope["ScopeArenaAllocator"]
    size -->|"no"| bump["BumpArenaAllocator"]
    watch -->|"peak or budget"| counting["CountingAllocator"]
    watch -->|"which lines, how long"| stats["StatsAllocator"]
    watch -->|"no allocation after setup"| startup["StartupAllocator"]
```

## The states of a StartupAllocator

The state tells which requests the allocator permits.

```mermaid
stateDiagram-v2
    [*] --> open: init
    open --> locked: lock
    locked --> closing: unlock
    note right of open
        alloc, resize, remap and free are permitted
    end note
    note right of locked
        memory requests fail, a free is a bug
    end note
    note right of closing
        only free is permitted
    end note
```

## A Ref after its scope ends

A `Ref` keeps the number of its scope, so it finds an ended scope.

```mermaid
sequenceDiagram
    participant code as Your code
    participant arena as ScopeArenaAllocator
    code->>arena: scope()
    arena-->>code: Scope
    code->>arena: allocator().dupe(name)
    code->>arena: ref(name)
    arena-->>code: Ref
    code->>arena: scope.end()
    code->>arena: ref.get()
    arena-->>code: null
```
