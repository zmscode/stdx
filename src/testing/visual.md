# Diagrams of stdx.testing

## A GuardAllocator block of 100 bytes

With 4 KiB pages and 8-byte alignment, a write past the last 4 spare bytes stops the program.

```mermaid
block-beta
    columns 4
    a["unused<br/>0 to 3991"] b["your 100 bytes<br/>3992 to 4091"] c["spare<br/>4092 to 4095"] d["no access<br/>4096 to 8191"]
```
