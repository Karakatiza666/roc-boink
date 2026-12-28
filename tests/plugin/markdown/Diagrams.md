
## Diagrams

```mermaid
flowchart LR
  accTitle: Sign in
  accDescr: How a user signs in.
  A["{a} < b & #quot;c#quot;"] -->|yes| B{Choice}
```

```mermaid
sequenceDiagram
  Alice->>Bob: {hi} < & "you"
```

```mermaid
erDiagram
  CUSTOMER ||--o{ ORDER : places
```

```mermaid
classDiagram
  Animal <|-- Duck
```

```mermaid
stateDiagram-v2
  [*] --> Idle
```

```mermaid
xychart-beta
  accTitle: Cups sold
  x-axis ["{a} < b", "c & d"]
  bar [3, 5]
  line [2, 4]
```

```mermaid
pie showData
  title Pets
  "Cats" : 3
  "Dogs" : 1
```

```mermaid
gantt
  dateFormat YYYY-MM-DD
  section Build
  Pages : 2026-03-02, 4d
```

```mermaid
timeline
  title Flights
  1961 : Vostok 1
```

```text
flowchart LR
  A --> {b}
```
