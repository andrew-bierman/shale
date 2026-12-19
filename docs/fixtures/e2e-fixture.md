# Shale E2E Fixture

Deterministic fixture for end-to-end rendering and Quick Look verification.

## Feature Matrix

| Surface | Capability | Status |
| --- | --- | --- |
| Editor | Source editing | Ready |
| Preview | Rich Markdown | Ready |
| Quick Look | Thumbnail & Preview | Ready |

## Code Sample

```swift
struct ShaleFixture {
    let title: String = "Shale E2E Fixture"

    func summary() -> String {
        "\(title) ready"
    }
}
```

## Checklist

- [ ] Verify unchecked task rendering in Preview
- [x] Verify completed task contrast

## Callout

> [!NOTE]
> Local deterministic fixture content requires no network access.

## Diagram

```mermaid
flowchart LR
    Source[Markdown Source] --> Parse[ShaleCore]
    Parse --> Preview[Preview Pane]
```
