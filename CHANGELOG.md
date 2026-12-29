# Changelog

## Unreleased

- Find the folds again after an edit that replaces every line. They stayed those of the old text.

## 0.3.2 — 2026-12-28

- Load published tmLanguage grammars as VS Code does, with the same token types: `while` rules, repositories at any level,
  injections, matched text in scope names, and Oniguruma expressions that Ruby rejects or reads differently. Unknown keys
  are ignored, and a rule that makes no progress ends the work on its line instead of raising.
- Add `grammars:` and `injections:` to `Antares::Grammar.load_tmlanguage`, for grammars that refer to other languages.
- Give text in an inner capture the type of the capture around it, and end a capture that reaches beyond its match where it ends.
- Highlight 227 of 234 lexers incrementally, up from 106, among them C, C++, C#, CSS, Go, Java, JavaScript, Markdown, Ruby,
  and TypeScript. Expressions that can read far ahead, such as those for block comments, are tried again after an edit.
- Highlight whole JavaScript and TypeScript files in about an eighth of the time.
- Stop soon after an edit inside indented code. Many lexers take a line break and the indentation after it as one token,
  which left no place to stop or start in such lines.
- Return UTF-8 tokens for edited documents that hold only ASCII. They were binary.
- Read the surroundings of a line when the way to it from the top of the document takes too long, instead of returning plain text.

## 0.3.1 — 2026-12-24

- Retokenize tmLanguage captures with their own `patterns`, accept `0`/`1` for `applyEndPatternLast` and includes of the grammar's own scope, and ignore capture indexes the expression lacks. Published grammars such as Go, Java, Rust, Python, and SQL now load.
- Match tmLanguage expressions one line at a time, with TextMate's meaning of `\A` and `\G`, and let scopes without a token type inherit the enclosing one.
- Fix stale tokens after a deletion at the top of a document is undone, and after an edit that changes how the rule ending the previous line matches.
- Fix window tokens that depended on the order in which lines were read, and a timeout that could interrupt the caller after highlighting returned.
- Certify lexers with a checkpoint at every line and more distant-closure probes. Nine lexers become incremental; Elixir, JavaScript, Lua, Markdown, PowerShell, TypeScript, and 18 others whose rules look past the edited line now use window mode.
- Share one scan between neighbouring lines in window mode, and stop rebuilding per-line caches on each edit.
- Skip the Rouge rules that cannot match the next character, without changing any token. An edit in a JavaScript or TypeScript file takes about a fifth less time to show.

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
