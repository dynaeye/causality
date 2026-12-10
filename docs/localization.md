# Localization status

A checklist for the Chinese strings that are hardcoded in Swift instead of living in
`Localizable.strings`. It exists so a change to the localization work can be checked
against a fixed starting point.

## How to use it

```bash
python3 scripts/localization-report.py                        # current state
python3 scripts/localization-report.py --baseline docs/localization-baseline.json
```

The second command diffs the current state against the checked-in baseline and prints
three lists: literals that moved into the string table, literals that are still
hardcoded, and literals that became hardcoded since the baseline. Regenerate the
baseline with:

```bash
python3 scripts/localization-report.py --write-baseline docs/localization-baseline.json
```

`docs/localization-baseline.json` holds every literal with the file and line it came
from, so the full list survives past this page.

## The script had a bug — read this before trusting an old count

The first version of the report matched the string table with

```python
KEY_LINE = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=')
```

Without `re.MULTILINE`, `^` only matches the start of the whole file, so the script read
**one** key instead of 1206. Every table entry was therefore treated as "not in the
table", and the count came out as 1175 instead of 145. The locale parity check was
comparing empty sets and reporting "OK" for the wrong reason.

Fixed on 2026-11-20: `re.MULTILINE` added, placeholders normalized before the
comparison (so a Swift literal that interpolates a value matches a table key that
spells out `%lld` or `%@`), literals no longer stripped of surrounding whitespace, and
the CLI target added to the scan.

| | Before the fix | After |
| --- | --- | --- |
| Literals reported | 1175 | 75 |
| MCP scope left | 56 | 0 |
| Doc-quoted labels still hardcoded | 34 | 0 |

The pre-fix baseline is kept at
`docs/localization-baseline-prefix.json` for reference.
The number 1175 should not be quoted anywhere.

## Current state

| Area | Literals | What they are |
| --- | --- | --- |
| `core-model` | 40 | The audit rule catalogue, exported Markdown headings, importer aliases, a few punctuation fragments |
| `core-fixtures` | 19 | Benchmark fixture sample data |
| `app-ui` | 14 | Console log lines, the brand wordmark, the language names, a few punctuation fragments |
| `cli` | 2 | A storyboard header the CLI matches on, and one indentation character |

**MCP scope: 0.** `CLISettingsView.swift` and `CLITool.swift` no longer hardcode any
user-visible string — every label there goes through `InterfaceLanguage.label(...)` and
has an entry in the table. The three `工具` menu items in `CausalityApp.swift` are in
the table as well.

**The four locales are in step.** `zh-Hans`, `en`, `ja` and `zh-Hant` carry the same
1308 keys in both the app bundle and the core package, and the parity check compares
them. `scripts/check.sh` now fails the build on a key-set difference, a placeholder
difference, a duplicate key, or a mismatched bracket.

**Labels the documentation quotes: 0 hardcoded.** Every `「…」` in the Chinese
documents now names a string that lives in the table.

## What was changed

### Model and operation messages (58 keys)

`EditError.description`, the operation runner's resolve failures, the operation script
decoder, the project validator, the package loader and the migration notice all went
through `CoreText.text` / `CoreText.format`. The keys were missing from the table, so
an English or Japanese user got Chinese sentences from the command line and from the
app's load warnings.

The interpolation was converted to the printf form the table uses, so `\(id)` became
`%@` and the lookup matches. Identifiers are passed as `String(describing:)`, which
keeps the rendered text byte-for-byte the same as before.

### The command-line interface (50 keys)

`causal` printed its usage, its error messages and its progress lines in Chinese even
with `--lang en`. The help text was one multi-line literal; it is now assembled from
per-line table keys, so each line can be translated on its own.

The language table is now installed before the help text prints — `causal --help
--lang en` used to print the Chinese help regardless, because the language was
installed after the first branch.

The placeholders follow the wording in `docs/cli.md`: `<storyboard.md>` for the import
input and `<package.causal>` for the project package.

### The table itself

The authority is `Packages/CausalityCore/Sources/CausalityCore/Resources/<lang>.lproj/Localizable.strings`.
`scripts/sync-strings.sh` copies it to `Sources/Causality/<lang>.lproj/`, and both
copies are identical. New keys go into the core copy, then the script is run.

## What is left, and how much of it matters

40 literals, counted per file. Every row adds up to that total.

| Where | Literals | Verdict |
| --- | --- | --- |
| `Fixtures/BenchmarkFixture.swift` | 19 | Intentional — benchmark sample data |
| `App/ProjectSession.swift` | 7 | Intentional — `print("[export] …")` and `assertionFailure` text, developer-facing |
| `Import/MarkdownLibrary.swift` | 3 | Intentional — the exclusion words `脉络` / `弧线` / `参考`. The alias words themselves are table keys now, so `## Roles` / `## Locations` / `## World` work |
| `Theme/InterfaceLanguage.swift` | 3 | Intentional — each language is named in its own script |
| `Import/ProseMarkdown.swift` | 1 | The sentence-terminator set used to cut the first line |
| `Views/BrandWordmark.swift` | 2 | Intentional — `因` / `果` |
| `CausalCLI/CLILanguage.swift` | 1 | The Traditional Chinese header the CLI matches to detect `zh-Hant` |
| `CausalCLI/ThreadCommand.swift` | 1 | An indentation character |
| `Export/BranchSynopsis.swift` | 1 | The sentence-terminator set for summaries |
| `Import/StoryboardMarkdown.swift` | 1 | The comma set the timing splitter accepts |
| `App/AISettingsStore.swift` | 1 | A chunking separator |

`NarrativeAudit.rules` was deleted in this pass: the array had no reference anywhere
in the repository, so its 21 rule descriptions never reached a screen and never could.

## Fixed in the 2026-11-20 second pass

| Defect | Where | Fix |
| --- | --- | --- |
| Angle bracket closed with a square bracket: `<project.causal]` | 17 orphan keys per locale, plus 26 `en`, 32 `ja` and 18 `zh-Hant` values | Orphans deleted, values rewritten; `causal --help --lang en` printed a command line that could not be pasted |
| Same defect on `<匯出.json]` in two `zh-Hant` entries | `zh-Hant.lproj` | Rewritten |
| Japanese help kept the English placeholders `project` and `output` while neighbouring lines used `パッケージ` | 19 `ja` usage lines | Rewritten to `パッケージ` / `出力` |
| English help named the same argument two ways: `<package.causal>` on five commands, `<project.causal>` on ten | 9 `en` usage keys, `docs/cli.md` | Unified on `<project.causal>`; Chinese and Japanese were already single-term |
| Full-width spaces left in four English values (`Ending · %@　　12 cards`) | `en.lproj` | Replaced with ASCII spaces. The `《…》` around the reading-copy title stays: it marks a work title regardless of script, and a test pins it. |
| Finder showed the document kind as `因果项目` in every language | `InfoPlist.strings` | `CFBundleTypeName` added for all four locales (`Causality Project`, `因果プロジェクト`, `因果專案`, `因果项目`) |
| `SceneType.boss` answered with the bare English word `Boss`, so no table had it and every language showed `Boss` while the Chinese README documented 首领 | `Model/Entities.swift`, 4 tables | Back to the Chinese key 首领 with `首领` / `Boss` / `ボス` / `首領`. The settings tab label `Agent` stays a bare technical label, like `MCP` |
| English and Japanese documents could not use their own headers: `## Roles` became a chapter | `Import/MarkdownLibrary.swift` aliases had no values outside Chinese | Keys `角色` / `场所` / `事实` / `世界观` now carry `Roles` / `Locations` / `Facts` / `World`, `キャラクター` / `場所` / `事実` / `世界観`, and the Traditional forms |
| 12 keys no code referenced any more (48 translated entries) | all four tables | Dropped |
| `万` and `%@%@字` still answered in Chinese from the English table, unreachable only because `WordCountText` skips `en` | `en.lproj` | `K` and `%@%@ words` |
| Exported Markdown, outlines, branch synopses and reading copies were Chinese even with `--lang en` | `Export/*`, `CausalCLI/main.swift`, `MCPServer.swift`, `PlayCommand.swift` | Call sites now pass `CoreText.text` / a `label:` closure; headings, `：`, `、`, `｜`, `（）` and the sentence terminator are table keys, so an English export reads `- Cast: Ann, Bob` |
| The English plural table repeated the ideographic spaces the `.strings` values had already dropped | `en.lproj/Localizable.stringsdict` | Four `NSStringLocalizedFormatKey` entries rewritten |
| Seven icon-only buttons had no label for VoiceOver | `CanvasPane.swift`, `MindMapGraphView.swift` | `accessibilityLabel` on zoom in / zoom out / reset / fit, plus the two zoom buttons that had no tooltip either |
| `（%@）` answered with `(%@)`, so the English outline printed `door(Condition:` | `en.lproj` | Leading space restored |
| Imported prose and storyboards fell back to Chinese titles: `第一章`, `开场` | `Import/ProseMarkdown.swift` | Both go through `CoreText.localize`; the keys now carry `Chapter One` / `Opening` / `開幕` / `開場` |
| Japanese help called the file `パッケージ` while the rest of the table says `プロジェクト` | 24 `ja` usage lines | Unified on `プロジェクト.causal` |
| `InfoPlist.strings` had no guard: a locale missing a key falls back to the Chinese base value | `scripts/check.sh` | Fourth static check compares the four key sets |
| Nothing in CI would have caught the bracket defect | `scripts/check.sh` | Fails on a mismatched bracket, a placeholder difference, a duplicate key, a key-set difference, or a `--help --lang` first line that is not in the requested language |

## Other findings

| Finding | Status |
| --- | --- |
| `Localizable.stringsdict` exists only under `en.lproj`. `ja` and `zh-Hant` have no plural table. | By design — `scripts/sync-strings.sh` only copies a stringsdict when the language has one, and Chinese, Japanese and Traditional Chinese have a single plural form. |
| The app bundle and the core package ship the same table. | By design — the core copy is the authority and the script keeps the app copy identical. |

## Document accuracy issues found while checking

These were wrong in the documentation and have been fixed:

| Issue | Fix |
| --- | --- |
| `SECURITY.md` said the project was at 0.x | Now says 1.0.0 (`ac41958`) |
| The Chinese README called the storyboard view 章节故事板 and the menu path 「故事 › 视图 › 章节故事板」. The app's name is 故事板 | Fixed (`55eae04`) |
| The Chinese README quoted a key prompt that does not exist in the app: 「未配置 API key」. The real string is 「这个提供商还没有配置 API key。」 | Fixed (`9ba120a`) |
| The English README quoted "No API key configured for …"; the shipped English string is "Set an API key for this provider." | Fixed (`9ba120a`) |
| `CONTRIBUTING.md` and `SECURITY.md` had no English version while the rest of the repository is English-first | Both now have English originals with `.zh-Hans.md` alongside (`59e6ba3`, `d832078`) |
| The Chinese README repeated the `docs/cli.zh-Hans.md` pointer that section 7.6 already gives | Removed (`ac41958`) |

## Next steps

1. Decide whether `NarrativeAudit.rules` should be localized or dropped.
2. Decide whether the exported Markdown should follow the CLI's `--lang` instead of
   always writing Chinese.
3. Re-run the report against the baseline after each change.
