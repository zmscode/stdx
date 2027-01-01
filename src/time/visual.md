# Diagrams of stdx.time

## Conversions between numbers, values and text

Each arrow is one function. There is no arrow from RFC 3339 text to a value.

```mermaid
flowchart LR
    text["Text YYYY-MM-DD"] -->|"Date.parse"| date["Date"]
    date -->|"format"| text
    day["Days from 1970-01-01"] -->|"Date.fromEpochDay"| date
    date -->|"toEpochDay"| day
    nanos["Nanoseconds after midnight"] -->|"Time.fromDayNanosecond"| time["Time"]
    time -->|"format"| clock["Text hh:mm:ss"]
    stamp["std.Io.Timestamp"] -->|"writeRfc3339"| rfc["RFC 3339 text in UTC"]
```
