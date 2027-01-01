# Diagrams of stdx.zon

## Which part to use

The choice depends on who owns the layout of the file.

```mermaid
flowchart TD
    start{"What do you do with the file?"}
    start -->|"Load it into a struct"| read["read or readIfExists"]
    start -->|"Make a default that a person will edit"| template["writeTemplate"]
    start -->|"Change one value and keep the comments"| document["Document"]
    start -->|"Add records over time"| list["ListFile"]
    start -->|"Replace all of a file that the program owns"| write["write"]
```

## The life of a `Document`

Each edit checks the new text before it takes the place of the old text.

```mermaid
flowchart LR
    open["open or init"] --> held["Text and syntax tree"]
    held --> edit["set, setRaw, append, remove"]
    edit --> check{"Is the new text valid ZON?"}
    check -->|yes| held
    check -->|"no: error, nothing changes"| held
    held --> save["save: replaces the file in one step"]
    held --> done["deinit"]
```
