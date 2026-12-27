# ADR 005: Match tmLanguage rules line by line

- Status: Accepted; expressions that Ruby rejects are covered by [ADR 006](006-published-grammars.md)
- Date: 2026-12-23

## Context

[ADR 004](004-tmlanguage-loader.md) interpreted rules against the whole source.
TextMate and its descendants pass an expression one line at a time, and
published grammars rely on it: `[^"]*` must stop at the end of the line, `\A`
must match once, and `\G` must match only after a `begin`. Most published
grammars also retokenize captures with their own patterns and were rejected.

The alternatives were to keep whole-source matching and rewrite expressions, or
to depend on an Oniguruma scanner and a TextMate runtime.

## Decision

Tokenize each line separately and carry only the stack of open `begin` rules
across lines. Compile an expression that contains `\A` or `\G` into variants
without the anchor for positions where it does not hold. Retokenize a capture
that has `patterns` within the captured text, bounded by the include depth.
Ignore a capture index that the expression does not define, as TextMate does.

## Consequences

- Grammars published for Go, Java, Rust, Python, SQL, Make, and R load and
  tokenize.
- A rule's next match on a line can be reused until the scan passes it, so cost
  no longer grows with the length of the source after the current position.
- An expression that was written to match across lines no longer does.
- Expressions must still be valid Ruby regular expressions. Oniguruma syntax
  that Ruby rejects, such as `\x{...}` and some look-behinds, fails at load time.
