# Repository agent instructions

## Wiki agent

Use a `wiki-agent` to preserve durable knowledge discovered while working in this repository.

Delegate to the wiki agent whenever GPT makes a non-trivial discovery that is reusable in later sessions. Examples include:

- Architecture, subsystem boundaries, and lifecycle behavior
- Important invariants and the reasons behind them
- Integration contracts and provider-specific behavior
- Failure modes, debugging findings, and recurring pitfalls
- Operational procedures that are not obvious from a single command or file

Do not create wiki entries for routine command output, transient task status, facts that are obvious from one file, unsupported speculation, or secrets.

The wiki agent must:

1. Verify the discovery against relevant code, tests, configuration, existing documentation, and Git history when useful.
2. Search the wiki before writing and update an existing page when it already covers the subject.
3. Store focused Markdown pages under the repository-root `wiki/` directory. This repository-specific location overrides the wiki agent's default `doc/` location.
4. Maintain `wiki/README.md` as the index and link every durable page with a one-line description.
5. Cite repository-relative files, symbols, tests, and short commit hashes where they materially support a claim.
6. Distinguish implemented behavior, current limitations, and proposals.
7. Add or update `Last verified: YYYY-MM-DD` only after checking the page against the repository.
8. Keep edits narrow and avoid changing application code while acting solely as the wiki agent.

When code or design changes invalidate stored knowledge, update the affected wiki page in the same task.
