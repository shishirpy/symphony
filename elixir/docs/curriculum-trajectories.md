# Curriculum trajectory plan

A run groups tasks across restarts until reset. A trajectory groups one task's ordered attempts within a run. Preserve the evidence before a retry can overwrite it. Keep infrastructure failures distinct from incorrect solutions.

## Implementation sequence

1. Capture failed executions as well as verified attempts. Save partial code, errors, verification results when available and unchanged attempts before reuse or cleanup. Record setup failures where metadata exists. Recover interrupted attempts from surviving workspaces when possible.
2. Persist a run ID, task trajectory ID, ordered attempt IDs, original instructions and initial project. Keep searchable attempt metadata in SQLite and source snapshots outside disposable state. Preserve existing review archives and commands.
3. Generate cumulative and incremental Git patches. Classify code, agent, infrastructure, resource, environment, verification and unknown failures. Preserve diagnostics and mark absent evidence explicitly.
4. Add redacted rendered prompts, observable tool events, timing and usage data. Exclude private reasoning and secrets.
5. Add trajectory listing, failure filtering and attempt comparison commands.
6. Export quality-checked JSONL for supervised learning, repair, preferences and evaluation. Exclude infrastructure errors from negative code examples. Split related attempts together to avoid evaluation leakage.
7. Analyze recovery rates, repeated mistakes, costs and learning outcomes.

## Storage and lifecycle

Use trajectories/<run>/<task>/ with task.json, initial/project/, trajectory.json and attempt-001/, attempt-002/ and so on. Each attempt should expose project/, changes.diff, incremental.diff, metadata.json and applicable verification.json or error.json. Reuse existing solution storage when possible. Keep reset backups separate. Archive locally and ignore generated data in Git.

Start tracking before execution. On normal completion run verification. On errors capture the last available state. Finalize each attempt once, then retry or finish according to the existing budget. A missing workspace or an abrupt machine failure may leave only metadata. Avoid inventing missing code or treating a missing verifier result as a failed test.

## Acceptance checks

Exercise an agent failure, failed verification and eventual pass in the same workspace. Check previous versions after cleanup, apply both patch types, verify unchanged attempts, preserve the retry limit and isolate runs across reset. Cover failures before execution, interrupted workers, older archives and disabled capture. Use temporary projects for destructive tests.

## Delivered in phases 1–3

Enable `tracker.provider.trajectories_path` relative to the workflow file. The example uses
`./trajectories`. A singleton SQLite run ID and the validated task ID identify the directory.
A random attempt ID links each manifest entry to `curriculum_attempts.id`. The attempt's
`verifier_result_json` stores the trajectory metadata alongside the result or error.
Existing review archives and historical runs are left intact. Capture starts with new attempts.

For a timeout followed by a failed test and then a pass, inspect these files in order.

| Artifact | Use |
| --- | --- |
| `task.json`, `initial/project/` | Read the exercise and original fixture |
| `attempt-001/error.json`, `attempt-001/project/` | Inspect the timeout and any partial implementation |
| `attempt-002/verification.json`, `attempt-002/incremental.diff` | Inspect failed checks and edits since the timeout |
| `attempt-003/changes.diff`, `attempt-003/project/` | Compare the passing solution with the original |
| `trajectory.json` | Join these attempts by ID, time, score, failure type and snapshot path |

The manifest's final outcome stays null until success or exhaustion. Pre-attempt setup failures
are stored separately because they do not consume the retry budget. If a previous snapshot is
unavailable, the incremental patch is omitted. If patch generation fails after copying the code,
the project is retained with a diagnostic. Snapshot and database writes are separate operations.
A forced shutdown may interrupt either one. Recovery runs on redispatch and requires surviving
local state. Keep generated directories private and audit them for sensitive information.

## Later use

For phase 4, store sanitized prompts and observable actions as ordered events keyed by attempt
and turn. Record tool outcomes and token usage where available. For phase 5, support filtering
by task, run and failure category, then compare two snapshots without editing either.

For phase 6, pair the original task with a verified solution for supervised examples, or combine
failed source and diagnostic feedback with a subsequent correction for repair examples. Record
the verifier profile and test coverage limitations. A preference pair needs comparable inputs
and evidence of quality. Phase 7 can measure time to recovery, repeated failure types and cost
per passing solution. These future steps need separate validation before using captured data.
