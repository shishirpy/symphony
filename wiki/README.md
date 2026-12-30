# Symphony repository wiki

This directory preserves non-obvious, reusable knowledge about Symphony for future contributors and GPT sessions. It complements the product and implementation documentation; it does not replace `README.md`, `SPEC.md`, or subsystem documentation.

Last verified: 2026-12-30

## Wiki pages

- [Curriculum adapter implementation](curriculum-adapter-implementation.md) - Documents the shipped CSV curriculum, runnable tier-one example, SQLite lifecycle state, objective verification, solution review, task trajectories, and experience recall path.
- [Curriculum automation and learning](curriculum-automation-and-learning.md) - Separates automated verification from decisions worth learning, using a `with` refactor and error handling example.
- [Curriculum and experiential learning contract proposal](curriculum-contract-proposal.md) - Proposes versioned CSV, verifier, state, attempt, experience, and insight contracts for review.
- [Elixir and Credo compatibility](elixir-credo-compatibility.md) - Explains the sigil tokenizer crash on Elixir 1.20.4 and how to distinguish it from strict lint findings.
- [End of turn wiki hook](end-of-turn-wiki-hook.md) - Explains how the guarded Codex `Stop` hook triggers conditional wiki maintenance after a turn.
- [ExpeL Elixir curriculum agent architecture proposal](expel-elixir-curriculum-architecture-proposal.md) - Proposes how to adapt Symphony into a CSV-driven, ExpeL-inspired Elixir developer agent.

## What belongs here

Add a focused page when repository work establishes durable knowledge about architecture, invariants, design rationale, integration contracts, operational procedures, failure modes, debugging findings, or recurring pitfalls.

Do not record transient task status, routine command output, obvious facts visible in one file, speculation, credentials, tokens, personal data, or unrestricted tool output.

## Page requirements

Each page must:

- Start with a descriptive title and a short purpose statement.
- Include `Last verified: YYYY-MM-DD`.
- Cite repository-relative files, symbols, tests, and short commit hashes when they support a claim.
- Separate implemented behavior from limitations and proposals.
- Be linked from the **Wiki pages** section above with a one-line description.

Prefer stable kebab-case names such as `orchestrator-lifecycle.md` or `provider-adapters.md`. Update an existing page instead of creating overlapping documentation.
