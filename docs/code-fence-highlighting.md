# Code fence highlighting

Vellum pins HighlightSwift 1.2.0, which bundles highlight.js 11.12.0. The
adapter chooses a grammar from the declared fence tag and keeps the original
code body available separately from the styled text. An absent or unknown tag,
an engine error, or a canceled request returns the original plain text.

The adapter exposes 23 distinct grammars. Tags and aliases are case insensitive.

| Fence tag | Additional aliases | Bundled grammar |
| --- | --- | --- |
| `swift` | — | `swift` |
| `python` | `py` | `python` |
| `typescript` | `ts` | `typescript` |
| `javascript` | `js` | `javascript` |
| `rust` | `rs` | `rust` |
| `go` | — | `go` |
| `json` | — | `json` |
| `yaml` | `yml` | `yaml` |
| `toml` | — | `ini` |
| `bash` | `sh` | `bash` |
| `sql` | — | `sql` |
| `html` | `xml` | `xml` |
| `css` | — | `css` |
| `markdown` | `md` | `markdown` |
| `c` | — | `c` |
| `cpp` | `c++` | `cpp` |
| `java` | — | `java` |
| `kotlin` | `kt` | `kotlin` |
| `ruby` | `rb` | `ruby` |
| `diff` | — | `diff` |
| `shell` | `console`, `shellsession` | `shell` |
| `lua` | — | `lua` |
| `csharp` | `cs`, `c#` | `csharp` |

The Bash grammar covers shell scripts. Use the Shell grammar for transcripts
that include a prompt and command output. The TOML tag uses the bundled INI
grammar, which supports TOML syntax.

Upstream notices are in [docs/licenses](licenses/).
