# Diagrams of stdx.uuid

## Which function makes the ID

The source of the time and the bytes, and the need for order, select the function.

```mermaid
flowchart TD
    order{"Must IDs sort by time?"} -->|"yes"| fixed7{"Fixed time and bytes?"}
    order -->|"no"| fixed4{"Fixed bytes?"}
    fixed7 -->|"yes, such as in a test"| v7["v7(unix_ns, bytes)"]
    fixed7 -->|"no"| g7["generateV7(io)"]
    fixed4 -->|"yes"| v4["v4(bytes)"]
    fixed4 -->|"no"| g4["generateV4(io)"]
```

## The 128 bits of a version 7 ID

The most significant bits come first, so a sort of the bytes is a sort by time.

```mermaid
flowchart LR
    high["48 bits: Unix time in ms"] --> ver["4 bits: version 7"]
    ver --> middle["12 bits: fraction of the ms"]
    middle --> variant["2 bits: variant"]
    variant --> low["62 bits: random"]
```
