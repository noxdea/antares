# Architecture decision records

This directory records durable implementation decisions that have credible
alternatives and affect compatibility, data, runtime behavior, or component
boundaries.

Operational workflow and release policy belong in their authoritative project
documentation. Commands, field formats, test evidence, benchmark results, and
migration steps should also remain with the documents that define them.

- [ADR template](template.md)
- [ADR 001: Certify Rouge state snapshots empirically](001-rouge-snapshots.md)
- [ADR 002: Derive editor structure from Rouge tokens](002-derive-structure-from-rouge.md)
- [ADR 003: Select language structure providers by lexer tag](003-language-structure-providers.md)
- [ADR 004: Interpret a bounded tmLanguage subset](004-tmlanguage-loader.md)
- [ADR 005: Match tmLanguage rules line by line](005-tmlanguage-line-matching.md)
- [ADR 006: Interpret published grammars as VS Code does](006-published-grammars.md)
