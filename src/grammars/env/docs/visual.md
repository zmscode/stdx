# Diagrams of stdx.grammars.env

## The value of one field

`load` does this for each field. The environment wins over the `.env` file.

```mermaid
flowchart TD
    set{"Variable set?"}
    set -->|"yes"| empty{"Empty, and not a text field?"}
    empty -->|"no"| parse["Parse the text"]
    set -->|"no"| fallback{"Default or optional?"}
    empty -->|"yes"| fallback
    fallback -->|"yes"| def["Default, or null"]
    fallback -->|"no, not set"| missing["error.MissingVariable"]
    fallback -->|"no, empty"| parse
```
