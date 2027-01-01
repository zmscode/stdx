# Diagrams of stdx.debug

## Which check to use

Choose by who can break the fact, and by when you know it.

```mermaid
flowchart TD
    bug{"Is the failure a bug?"}
    bug -->|"no: bad config"| fatal["fatal"]
    bug -->|"yes"| known{"Known at compile time?"}
    known -->|"yes"| ct["assertComptime"]
    known -->|"no"| who{"Who can break it?"}
    who -->|"caller of a library"| guard["guard"]
    who -->|"only the library"| internal["internalAssert"]
    who -->|"any of your code"| check["assert"]
```
