# Diagrams of stdx.log

## Where a record goes

`logFn` filters, formats, then writes under the lock on stderr.

```mermaid
flowchart TD
    A["std.log call"] --> B{"Level passes?"}
    B -- no --> X["Drop"]
    B -- yes --> C["Format the message on the stack"]
    C --> D["Lock stderr"]
    D --> E{"Stream"}
    E -- ".stderr" --> F["stderr, and the file if there is one"]
    E -- ".stdout" --> G["stdout, and the file if there is one"]
    E -- ".file" --> H{"File got it?"}
    H -- no --> I["stdout"]
    H -- yes --> J["File only"]
```
