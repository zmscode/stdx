# Diagrams of stdx.env

## Where a value comes from

`load` does this for each field of your struct.

```mermaid
flowchart TD
    A["Variable in the environment?"] -->|yes| V["Use its value"]
    A -->|no| B["Variable in the .env file?"]
    B -->|yes| V
    B -->|no| D["Use the default or null, else error.MissingVariable"]
    V --> E{"Empty, and the field is not text?"}
    E -->|yes| D2["Use the default or null, else parse the empty text"]
    E -->|no| P["Parse with the type of the field, else error.InvalidValue"]
```
