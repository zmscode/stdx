# Diagrams of stdx.vcs

## How copyFiles gets the files

A temporary repository reads the objects of yours, and turns
`export-ignore` off. Your repository does not change.

```mermaid
flowchart LR
    R["Your git data"] -->|"objects, by alternates"| T["Temporary bare repository"]
    A["Attributes: not export-ignore, not export-subst"] --> T
    T -->|"git archive, as tar"| X["std.tar.extract"]
    X --> D["Destination folder"]
```
