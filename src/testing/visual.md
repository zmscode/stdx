# Diagrams of stdx.testing

## What check does

`check` records the choices of each run. After a failure, it edits that list.

```mermaid
sequenceDiagram
    participant check
    participant gen as Gen
    participant body as testOne
    loop each run, until one fails
        check->>gen: a new seed
        check->>body: run
        body->>gen: ask for values
        gen-->>body: values, and one choice for each
    end
    loop while the list gets shorter or lower
        check->>body: replay the edited choices
        body-->>check: the same error, or not
    end
    check->>body: replay the short list and print the values
```

## The pages of one GuardAllocator block

The block ends at a page with no access. `free` removes access to all its pages.

```mermaid
flowchart LR
    subgraph live["Live block"]
        direction LR
        gap["unused start of first page"] --- data["your bytes"] --- guard["page with no access"]
    end
    subgraph freed["After free"]
        direction LR
        closed["all pages have no access, addresses stay taken"]
    end
    live -->|"free"| freed
```
