# Diagrams of stdx.Io

## A write to a full BoundedWriter

The settings of the writer decide what occurs at `size_max`.

```mermaid
flowchart TD
    write["A write"] --> fits{"Fits below size_max?"}
    fits -->|"yes"| add["Add all the bytes"]
    fits -->|"no"| how{"Which function?"}
    how -->|"printOrFlush, writeAllOrFlush"| send["Send the text to the destination, then add"]
    send -->|"one write is longer than size_max"| error["error.LimitExceeded"]
    how -->|"writeJson, writeZon"| error
    how -->|"others"| full{"on_full"}
    full -->|".fail"| error
    full -->|".truncate"| cut["Add what fits, end with '...', drop later writes"]
```

## One call of Watcher.next

The watcher compares the files with its last look, then gives one change at a time.

```mermaid
sequenceDiagram
    participant P as Your program
    participant W as Watcher
    participant F as Folders
    P->>W: next(limit)
    loop Until a change or the limit
        W->>F: Read each watched path
        F-->>W: Size, time, kind and identity
        W->>W: Compare with the last look
        opt No change
            W->>W: Sleep for one interval or less
        end
    end
    W-->>P: Change, or null at the limit
```

## Which question function

The kind of answer selects the function. All questions go to stderr.

```mermaid
flowchart TD
    start{"What answer?"} -->|"yes or no"| confirm["confirm"]
    start -->|"a line of text"| ask["ask"]
    start -->|"a secret"| password["password"]
    start -->|"items of a list"| terminal{"Is a terminal certain?"}
    terminal -->|"no, answer by number"| choose["choose"]
    terminal -->|"yes, one item"| select["select"]
    terminal -->|"yes, some items"| many["selectMany"]
```
