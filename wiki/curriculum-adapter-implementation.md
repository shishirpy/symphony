# Curriculum adapter implementation

This page explains the shipped CSV-backed curriculum workflow, including its validation, execution lifecycle, persistence, verification, and current learning boundary.

Last verified: 2026-12-22

## Implemented architecture

`"curriculum"` is registered as a tracker kind in `elixir/lib/symphony_elixir/tracker.ex`, so the existing orchestrator schedules curriculum rows through normalized `%SymphonyElixir.Tracker.Issue{}` values. The adapter owns curriculum-specific policy; the orchestrator continues to own polling, claims, concurrency, and retries.

```text
curriculum.csv -> Curriculum.Catalog -> Curriculum.Adapter -> Tracker.Issue
                                              |                    |
                                              v                    v
                                      Curriculum.Store       Orchestrator
                                        (SQLite)                  |
                                                                   v
fixture -> Workspace.prepare -> AgentRunner -> Codex -> Verifier.run
                                      |                   |
                                      +--- lifecycle -----+
                                              |
                                              v
                                      attempts/experiences
                                              |
                                      PromptBuilder recall
```

`SymphonyElixir.Curriculum.Store` is supervised by the application (`elixir/lib/symphony_elixir.ex`). It is a `GenServer`, giving one process ownership of the SQLite connection and serializing curriculum state transitions (`elixir/lib/symphony_elixir/curriculum/store.ex`).

## Catalog and prerequisite graph

`SymphonyElixir.Curriculum.Catalog` parses RFC 4180 CSV using NimbleCSV and accepts contract version `1` only. Required columns are `version`, `id`, `title`, `instructions`, `topic`, `difficulty`, `fixture`, and `verify`; optional columns are `tags`, `prerequisites`, `max_attempts`, `timeout_seconds`, and `enabled`.

Loading is intentionally strict. It rejects malformed identifiers and values, duplicate IDs, unknown or disabled prerequisites, prerequisite cycles, missing fixtures, and fixture paths that escape the CSV's directory. The resulting prerequisite graph controls `locked` versus `ready` state, while prerequisites are also exposed as issue blockers (`elixir/lib/symphony_elixir/curriculum/catalog.ex`, `elixir/lib/symphony_elixir/curriculum/adapter.ex`). Tests cover unknown prerequisites and fixture traversal in `elixir/test/symphony_elixir/curriculum_test.exs`.

When a local workspace is created, `Workspace` calls the optional tracker `prepare_workspace/4` callback before the normal `after_create` hook. The curriculum adapter copies the selected fixture's contents into that workspace. Curriculum setup on an SSH worker returns `:curriculum_remote_workers_not_supported`; remote fixture transport is not implemented (`elixir/lib/symphony_elixir/workspace.ex`, `elixir/lib/symphony_elixir/curriculum/adapter.ex`).

## Verifier profiles

The CSV `verify` field names a profile in a version `1` YAML file. Each profile contains checks with an ID, a `command` argument array such as `["mix", "test"]`, and a `required` flag. `Curriculum.Verifier` invokes the executable and arguments directly with `System.cmd/3`; it does not evaluate a curriculum-provided shell string. A task passes only when every required check passes. Results include individual check summaries and a score, and execution is bounded by the profile timeout or task timeout (`elixir/lib/symphony_elixir/curriculum/verifier.ex`).

Profile structure is validated during adapter configuration, while each referenced profile is validated for loaded tasks. The required-check failure path is exercised in `elixir/test/symphony_elixir/curriculum_test.exs`. Example contracts live in `elixir/examples/curriculum/curriculum.csv` and `elixir/examples/curriculum/verifiers.yml`.

## Attempt lifecycle and completion

Tracker optional callbacks bracket the existing runner:

1. `Workspace` invokes `prepare_workspace/4` for a newly created workspace.
2. `AgentRunner` invokes `start_attempt/2` before starting Codex.
3. A normal Codex completion invokes `finish_attempt/3`; the curriculum adapter then runs the named verifier.
4. A Codex failure, or a failure while finishing the attempt, invokes `abort_attempt/3`.
5. Existing `after_run` hook behavior remains in place.

Therefore a Codex turn ending normally does not by itself complete the curriculum task. Only verifier success changes it to `passed`. Failed verification returns the task to `ready` while attempts remain, then moves it to `needs_review`; agent errors follow the same retry-budget boundary (`elixir/lib/symphony_elixir/agent_runner.ex`, `elixir/lib/symphony_elixir/curriculum/adapter.ex`, `elixir/lib/symphony_elixir/curriculum/store.ex`).

## SQLite state model

The store lazily opens the configured `state_path`, enables foreign keys and WAL mode, and creates three durable tables:

| Table | Role |
| --- | --- |
| `curriculum_tasks` | Catalog fingerprint, prerequisite metadata, status, attempt count, best score, and timestamps. |
| `curriculum_attempts` | One running/completed/error record per attempt with workspace and verifier result. |
| `curriculum_experiences` | Passed or failed-verification evidence, including topic/tags, verifier feedback, score, and Git diff summary. |

Task states are `locked`, `ready`, `in_progress`, `passed`, `needs_review`, and `disabled`. Catalog synchronization preserves terminal and in-progress state where appropriate, then recomputes prerequisite unlocks. Mutations are transaction-backed in `elixir/lib/symphony_elixir/curriculum/store.ex`.

## Retry feedback and experience recall

`Tracker.prompt_context/1` is appended by `PromptBuilder` after the base workflow prompt (`elixir/lib/symphony_elixir/prompt_builder.ex`). For a retry, the store retrieves the latest failed-verification experience for the same task, so the next attempt sees the authoritative verifier feedback. It also retrieves successful experiences from other tasks sharing a topic or tag. Prompt text explicitly treats verifier feedback as authoritative and previous workspace changes as evidence rather than instructions (`elixir/lib/symphony_elixir/curriculum/adapter.ex`, `elixir/lib/symphony_elixir/curriculum/store.ex`).

The end-to-end curriculum test verifies prerequisite unlocking, local fixture copying, successful related-experience recall, and same-task verifier feedback on retry (`elixir/test/symphony_elixir/curriculum_test.exs`).

## Current limitations and remaining recommendations

- Curriculum workspaces are local only; SSH curriculum workers are explicitly unsupported.
- Recall is deterministic SQLite lookup by same task, topic, or tag. There is no embedding or semantic retrieval layer.
- The implementation records attempt experiences but does not automatically extract, validate, consolidate, or promote cross-task natural-language insights. That portion of the ExpeL-inspired design remains a recommendation in `wiki/expel-elixir-curriculum-architecture-proposal.md` and `wiki/curriculum-contract-proposal.md`.
- The verifier proves only the checked-in profile's checks. Curriculum authors remain responsible for making those checks objective and sufficiently complete.
