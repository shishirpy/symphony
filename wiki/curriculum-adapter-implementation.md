# Curriculum adapter implementation

This page explains the shipped CSV-backed curriculum workflow, including its validation, execution lifecycle, persistence, verification, and current learning boundary.

Last verified: 2026-12-31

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

## Runnable tier-one example

`elixir/examples/curriculum/` is the canonical end-to-end curriculum example. Its seven independent Mix fixtures form one prerequisite chain. Tasks `elixir-t1-001` through `elixir-t1-004` cover lookup boundaries, recursive list mapping, validated `with` parsing, and lazy cursor pagination. Tasks `elixir-t1-005` through `elixir-t1-007` cover validated struct construction, a typed behaviour with an in-memory adapter, and deterministic aggregation. Each workspace is copied from that task's own fixture (`elixir/examples/curriculum/curriculum.csv`, `elixir/examples/curriculum/fixtures/`, `Curriculum.Adapter.prepare_workspace/4`).

Only `elixir-t1-001` is ready in a fresh run. If an existing run has already passed `elixir-t1-004`, catalog synchronization makes `elixir-t1-005` ready using the stored pass. The next two tasks unlock in order as their prerequisites pass (`Curriculum.Store.sync_tasks/1` and `update_readiness/4` in `elixir/lib/symphony_elixir/curriculum/store.ex`).

Run the example from a source checkout under `elixir/` with the Mix launcher:

```sh
mise exec -- mix symphony \
  --i-understand-that-this-will-be-running-without-the-usual-guardrails \
  ./examples/curriculum/WORKFLOW.md
```

`Mix.Tasks.Symphony` compiles the project and delegates its arguments to `SymphonyElixir.CLI`, so
native dependencies remain available from their normal Mix build paths
(`elixir/lib/mix/tasks/symphony.ex`). The long acknowledgement flag is mandatory:
`SymphonyElixir.CLI.evaluate/2` rejects both default-workflow and explicit-workflow startup unless it
is present (`elixir/lib/symphony_elixir/cli.ex`).

Do not use the development escript produced by `mix build` for the curriculum adapter. That escript
does not package Exqlite's native NIF; the first SQLite connection consequently fails with an
undefined `Exqlite.Sqlite3NIF.open` call. The Mix launcher is the supported source-checkout path for
curriculum runs. Packaged Burrito releases are a separate distribution path and are intended to
embed the runtime and native dependencies (`elixir/mix.exs`).

The example workflow keeps SQLite state and copied workspaces under `elixir/examples/curriculum/.symphony/`, limits execution to one agent so the chain advances in order, and initializes each copied fixture as a Git repository. The Git baseline is important because stored experiences otherwise cannot include a useful workspace diff. (`elixir/examples/curriculum/WORKFLOW.md`).

Each fixture declares Credo and Dialyxir as development-only dependencies with `runtime: false` and its own lockfile (`elixir/examples/curriculum/fixtures/*/mix.exs` and `mix.lock`). The workflow's `after_create` hook runs `mix deps.get --only dev --check-locked` before committing the Git baseline. A dependency fetch failure therefore occurs during workspace setup, before verification.

The prompt asks the agent to run the same five checks that `elixir/examples/curriculum/verifiers.yml` independently requires under `elixir_basic`. The verifier runs all five in order, allowing 180 seconds per command.

```sh
mix format --check-formatted
mix compile --warnings-as-errors --force
mix credo --strict
mix test
mix dialyzer --format short
```

Forced compilation rechecks source even after the agent has built the project. A failing check feeds the ordinary verification feedback, retry and trajectory paths. The verifier retains individual check results in `verification.json`. There is no separate lint insight store.

`test "checked-in tier-one curriculum is a runnable prerequisite chain"` validates that the checked-in catalog loads, all fixtures exist, all verifier profiles resolve, and the prerequisite chain is intact (`elixir/test/symphony_elixir/curriculum_test.exs`).

## Reviewing solutions after workspace cleanup

The example enables `tracker.provider.solutions_path: ./solutions` in `elixir/examples/curriculum/WORKFLOW.md`. Relative paths resolve from the workflow directory. Omit this setting to disable automatic archives. In `elixir/lib/symphony_elixir/curriculum/adapter.ex`, `Adapter.finish_attempt/3` calls `Review.archive/4` after verification and before `Store.finish_attempt/3`. Archive errors propagate to the runner's abort path and can consume a retry even if all checks passed.

For both passed and failed checks, `elixir/lib/symphony_elixir/curriculum/review.ex` saves `project/`, `changes.diff` and `verification.json` under `<solutions_path>/<task>/<finish-time>/`. It compares the copied workspace with the fixture, including staged and new files, excluding `.git`, `_build`, `deps` and `.elixir_ls`. Agent errors before verification produce no solution archive. See the separate trajectory records below.

From `elixir/`, use `mix curriculum.status` for current SQLite state and `mix curriculum.review` for archived feedback and diffs. Stop Symphony before `mix curriculum.reset`, which moves the runtime directory to `.symphony-backup-<timestamp>/` and leaves solutions intact. These Mix tasks target the checked-in example layout under `examples/curriculum/` (`elixir/lib/mix/tasks/curriculum.*.ex`). The corresponding Make targets use a hyphen, as in `make curriculum-review` (`elixir/Makefile`).

For earlier runs, use `mix curriculum.export` before resetting. It reconstructs missing snapshots from current fixtures and stored patches, marking them with `RECONSTRUCTED.txt`. Recovery is limited because `Curriculum.Store.workspace_diff/1` stores at most 20,000 characters of Git status and unstaged diff, omitting staged and untracked file contents.

## Per-task trajectories

The example enables `tracker.provider.trajectories_path: ./trajectories` relative to `WORKFLOW.md`. Omit it to disable capture independently of `solutions_path`. The singleton `curriculum_run` row identifies one run across restarts. Resetting the example moves the database aside, so the next database gets a new run ID while existing trajectories remain on disk. The review commands still target solution archives.

Under `<trajectories_path>/<run-id>/<task-id>/`, `task.json` preserves instructions and `initial/project/` preserves the starting fixture. `trajectory.json` indexes attempts in numerical order. Each numbered directory (`attempt-001/`, `attempt-002/`, …) contains the following evidence.

- `metadata.json` with IDs, timing, outcome, evidence availability and failure classification.
- `verification.json` for a verifier result or `error.json` for an execution error. An agent error does not establish that the code failed tests.
- When code is available, `project/` and a cumulative `changes.diff` against the initial fixture. `incremental.diff` compares against the previous attempt's project, or the initial project for attempt one. An empty patch means unchanged files. A missing previous snapshot prevents incremental comparison.

Workspace setup failures precede attempt allocation and can produce `setup-*.json` without consuming a numbered attempt. A failed `before_run` hook aborts an already allocated attempt. The orchestrator can report an unfinished worker exit when it has a workspace path (`elixir/lib/symphony_elixir/agent_runner.ex`, `elixir/lib/symphony_elixir/orchestrator.ex`). Tests in `elixir/test/symphony_elixir/curriculum_trajectory_test.exs` exercise interrupted attempts, unchanged patches, retry exhaustion and patch application after cleanup.

`Curriculum.Trajectory` publishes attempt directories before SQLite finalization. A capture error during finalization is logged and recorded as `capture_error`. On a later attempt start, recovery can close a still-running record as interrupted, subject to the retry budget. `Curriculum.FailureClassifier` uses the first failed required check or execution error patterns to assign a category and type. Treat these as diagnostic hints. See `elixir/lib/symphony_elixir/curriculum/{adapter,trajectory,snapshot,failure_classifier,store}.ex`. The later phases in `elixir/docs/curriculum-trajectories.md` describe proposed event capture, comparison commands, dataset exports and analysis.

### Reading an archived trajectory

`SymphonyElixir.Curriculum.Trajectory.fetch/2` reads the configured archive directly from disk. To inspect an offline copy from `elixir/` without starting a workflow or connecting to SQLite, pass the directory containing the run directories.

```elixir
alias SymphonyElixir.Curriculum.Trajectory
root = "examples/curriculum/trajectories"
{:ok, history} = Trajectory.fetch("elixir-t1-001", root: root)
Trajectory.fetch("elixir-t1-001", root: root, run_id: history.run_id)
```

By default, the reader selects the run with the latest recorded attempt or setup error for that task. Run IDs are random. Pass `run_id:` for reproducible selection across resets. The result includes the initial files, task, manifest, setup errors, ordered failed attempts and the last successful attempt (or `nil`). Each attempt exposes metadata, files by relative path, patches and available diagnostics. Missing artifacts return `nil`, while an unchanged patch is an empty string. The reader skips symlinks in projects and wraps non-UTF-8 file contents in a Base64 map. Disabled capture without an explicit root returns `{:error, :trajectories_disabled}`. A missing trajectory returns `{:error, :trajectory_not_found}` (see `elixir/lib/symphony_elixir/curriculum/trajectory/reader.ex`).

## Attempt lifecycle and completion

Tracker optional callbacks bracket the existing runner:

1. `Workspace` invokes `prepare_workspace/4` for a newly created workspace.
2. `AgentRunner` invokes `start_attempt/2` before starting Codex.
3. A normal Codex completion invokes `finish_attempt/3`; the curriculum adapter then runs the named verifier.
4. A Codex failure, or a failure while finishing the attempt, invokes `abort_attempt/3`.
5. Existing `after_run` hook behavior remains in place.

Therefore a Codex turn ending normally does not by itself complete the curriculum task. Only verifier success changes it to `passed`. Failed verification returns the task to `ready` while attempts remain, then moves it to `needs_review`; agent errors follow the same retry-budget boundary (`elixir/lib/symphony_elixir/agent_runner.ex`, `elixir/lib/symphony_elixir/curriculum/adapter.ex`, `elixir/lib/symphony_elixir/curriculum/store.ex`).

## SQLite state model

The store lazily opens the configured `state_path`, enables foreign keys and WAL mode, and creates four durable tables:

| Table | Role |
| --- | --- |
| `curriculum_run` | Persistent run identifier for this database. |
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
