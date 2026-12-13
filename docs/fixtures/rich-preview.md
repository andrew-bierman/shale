# Vellum Preview fixture

An inline fraction $\frac{a}{b}$ stays in this sentence alongside $12.50, \$20 and `$literal$`.

```mermaid
flowchart LR
    Draft --> Review --> Publish
```

The diagram belongs between the two paragraphs.

$$
\sum_{j=1}^{n} j = \frac{n(n+1)}{2}
$$

- [ ] Toggle this task in Preview.
- Prose and the inline expression $x^2 + y^2$ stay in order.

> [!NOTE]
> The source file is still editable Markdown.

```swift
let label = "$leave this literal$"
```

## Wide content

```mermaid
flowchart LR
    A[Draft requirements] --> B[Collect supporting evidence] --> C[Verify the final revision] --> D[Record and publish the results]
```

$$\frac{abcdefghijklm+abcdefghijklm+abcdefghijklm+abcdefghijklm}{abcdefghijklm+abcdefghijklm+abcdefghijklm}$$

## Local fallback

```mermaid
flowchart
    A[unfinished label
```

The unsupported expression $\includegraphics{https://example.invalid/preview.png}$ stays readable.

```mermaid
flowchart LR
    A --> B
    click A "https://example.invalid/"
```

![Remote image alt text](https://example.invalid/preview.png)

An unfinished $expression stays literal. The local expression $e^{i\pi}+1=0$ still renders.

[Ordinary Markdown link](https://www.swift.org/)
