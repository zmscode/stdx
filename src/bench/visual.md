# Diagrams of stdx.bench

## The loop of one run

The harness finds the number of iterations, then takes the samples.

```mermaid
stateDiagram-v2
    [*] --> Before: run calls the function
    Before --> Calibrating: first loop call
    Calibrating --> Calibrating: sample too short, more iterations
    Calibrating --> Sampling: two long samples in a row
    Sampling --> Sampling: keep the sample
    Sampling --> Done: enough samples, or time_max
    Done --> [*]: loop returns false
```
