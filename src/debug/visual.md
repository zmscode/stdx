# Diagrams of stdx.debug

## Which check to use

Choose by who can break the fact, and by when you know it.

```mermaid
flowchart TD
    first{"Is the failure a bug?"}
    first -->|"no, such as a bad config"| fatal["fatal"]
    first -->|"yes"| known{"Known at compile time?"}
    known -->|"yes"| comptime_check["assertComptime"]
    known -->|"no"| who{"Who can break it?"}
    who -->|"the caller of a library"| guard["guard"]
    who -->|"only the library"| internal["internalAssert"]
    who -->|"any code of your program"| assert_check["assert"]
```
