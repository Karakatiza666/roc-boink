---
title: Guide
draft: false
---

# Guide {#guide}

## Forms

| Form | Gives | Note |
|:-----|:-----:|-----:|
| `*a*` | *emphasis* | inline |
| `{e}` | a hole | prose |
| a \| b | a pipe | escaped |

## Code

```roc
main = |_| { x: 1 }
```

## Code

A second heading with the same text gets the id `code-1`.

## Diagrams

```mermaid
flowchart LR
  accTitle: From a page to HTML
  md[Guide.md] --> plugin[Plugin] --> boink[boink] --> page[Page]
```

```mermaid
sequenceDiagram
  User->>Page: click
  Page-->>User: update
```
