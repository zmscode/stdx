# Diagrams of stdx.colour

## From text to a terminal cell

The depth of the terminal selects the last step.

```mermaid
flowchart TD
    text["Text, such as #ff880080"] -->|"Rgba.parse"| rgba["Rgba"]
    text6["Text, such as #ff8800"] -->|"Rgb.parse"| rgb["Rgb"]
    rgba -->|"over a background"| rgb
    rgb --> depth{"Colours of the terminal"}
    depth -->|"24-bit"| true["Use the Rgb"]
    depth -->|"256"| indexed["toIndexed"]
    depth -->|"16"| basic["toBasic: BasicColour"]
```
