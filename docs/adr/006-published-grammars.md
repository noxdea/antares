# ADR 006: Interpret published grammars as VS Code does

- Status: Accepted
- Date: 2026-12-27

## Context

[ADR 004](004-tmlanguage-loader.md) rejected every key and construct outside a
small model. Published grammars carry keys for their own tools, refer to other
grammars, and are written for Oniguruma, so most of them did not load at all.

The alternatives were to bind Oniguruma and port a TextMate runtime, to ask
users to edit grammars, or to follow VS Code's rules on Ruby's own engine.

## Decision

Follow the behavior of `vscode-textmate`, including what it ignores: keys it does
not act on, includes it cannot find, and rules that make no progress. Resolve
another grammar only through paths that the caller provides, and read it when
the text first needs it.

Rewrite Oniguruma syntax that Ruby lacks. Named groups become numbered ones,
because Ruby would stop numbering the others. A look-behind of varying length
becomes a list of alternatives, or, at the start of an expression, a separate
check of the text before the match. An expression without an equivalent never
matches; the rest of its grammar stays usable.

## Consequences

- A grammar can be used as published, and results can be compared with VS Code.
- A missing grammar no longer raises, so a wrong scope name shows only as text
  without highlighting.
- An unlimited repetition in a look-behind inside an expression is tried up to a
  fixed number of times.
- Malformed grammars and the limits of ADR 004 still raise.
