# Diagrams of stdx.math

## Select a type for measurements

Start from the question that you have about your values.

```mermaid
flowchart TD
    q["What do you want to know?"]
    q -->|"Mean and spread"| s["Summary"]
    q -->|"Percentiles"| kept{"Do you keep all values?"}
    kept -->|"Yes"| ss["SampleSummary or percentileOfSorted"]
    kept -->|"No"| h["Histogram"]
    q -->|"The current level"| m["MovingAverage"]
    q -->|"The current rate"| r["RateCounter"]
    q -->|"The extreme of the last values"| se["SlidingExtreme"]
    q -->|"A random sample"| rs["Reservoir"]
    q -->|"The frequent items"| f{"All items, or one that you ask for?"}
    f -->|"The most frequent ones"| t["TopK"]
    f -->|"The count of one item"| c["CountMin"]
    q -->|"How many different items"| hll["HyperLogLog"]
    q -->|"A line through points"| l["LinearFit"]
```

## Compare two sets of values

The summaries are the only input, so you do not keep the values.

```mermaid
flowchart LR
    old["Old values"] -->|"add"| base["Summary"]
    new["New values"] -->|"add"| other["Summary"]
    base --> cmp["Comparison.of"]
    other --> cmp
    cmp --> n{"Each set has 2 values or more?"}
    n -->|"No"| u["unknown"]
    n -->|"Yes"| w{"Difference larger than the noise?"}
    w -->|"No"| same["within_noise"]
    w -->|"Yes"| dir["higher or lower"]
```

## Select a cast

The choice is between signed, unsigned and float types.

```mermaid
flowchart TD
    q["What must the result be?"]
    q -->|"The same number, or nothing"| e["stdx.math.exactCast"]
    q -->|"The nearest number that fits"| l["std.math.lossyCast"]
    q -->|"The same bits"| b["@bitCast"]
```
