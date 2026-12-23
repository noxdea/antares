# Changelog

## Unreleased

- Fix stale tokens after a deletion at the top of a document is undone, and after an edit that changes how the rule ending the previous line matches.
- Certify lexers with a checkpoint at every line and more distant-closure probes. Nine lexers become incremental; Elixir, JavaScript, Lua, Markdown, PowerShell, TypeScript, and 18 others whose rules look past the edited line now use window mode.

## 0.3.0 — 2026-09-25

- Add a CodeEditor highlighter adapter that maps Rouge scopes to theme syntax tokens.

## 0.2.2 — 2026-09-21

- Add a deterministic syntax-highlighting demo image and regeneration task.

## 0.2.1 — 2026-09-16

- Keep expanding-selection columns within CRLF line content.

## 0.2.0 — 2026-09-15

- Add edit-aware bracket matching and depth information.
- Add fold regions for brackets, indentation, consecutive comments, and region markers.
- Add sticky contexts and expanding selection ranges.
- Add language-specific structure provider registration without a parser dependency.
- Add bounded JSON and XML plist tmLanguage loading with Rouge-compatible output.

## 0.1.0 — 2026-09-10

- Initial release.
