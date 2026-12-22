# Curriculum and experiential learning contract proposal

This page records the original recommended contracts for a CSV curriculum, verifier profiles, mutable runtime state, attempts, experiences, and learned insights. The v1 CSV and verifier contracts and an initial SQLite state/attempt/experience model are now implemented; see [Curriculum adapter implementation](curriculum-adapter-implementation.md). Any richer contracts below that are not described on that implementation page remain recommendations for design review.

Last verified: 2026-12-22

## Implementation status

Implemented: strict v1 CSV parsing and prerequisite validation, named YAML verifier profiles whose commands are argument arrays, local fixture preparation, SQLite-backed task/attempt/experience records, and experience recall. Not implemented: automatic extraction or consolidation of reusable cross-task insights. The implementation page is authoritative when this proposal differs from the shipped code.

## Curriculum CSV contract v1

```csv
version,id,title,instructions,topic,difficulty,tags,prerequisites,fixture,verify,max_attempts,timeout_seconds,enabled
1,elixir-001,Implement recursive map,"Implement MyEnum.map/2 without Enum.map/2.",language,beginner,"recursion;lists",,fixtures/elixir-001,elixir_basic,3,900,true
1,elixir-002,Build a GenServer counter,"Implement synchronous reads and asynchronous increments.",otp,intermediate,"genserver;processes",elixir-001,fixtures/elixir-002,elixir_otp,3,1200,true
1,elixir-003,Supervise the counter,"Add the counter to a supervision tree and prove restart behavior.",otp,advanced,"supervision;fault-tolerance","elixir-001;elixir-002",fixtures/elixir-003,elixir_otp,4,1500,true
```

Semicolons delimit values inside list fields because commas delimit CSV columns.

### Required fields

| Field | Contract |
| --- | --- |
| `version` | Integer contract version. Initial value is `1`. |
| `id` | Stable unique ID matching `^[a-z0-9][a-z0-9_-]{0,63}$`; never reuse it for another task. |
| `title` | Short human-readable title. |
| `instructions` | Complete task presented to the agent. |
| `topic` | Primary category such as `language`, `otp`, or `ecto`. |
| `difficulty` | `beginner`, `intermediate`, or `advanced`. |
| `fixture` | Curriculum-root-relative starter workspace directory. |
| `verify` | Name of a verifier profile, never an arbitrary shell command. |

### Optional fields

| Field | Default | Contract |
| --- | --- | --- |
| `tags` | Empty | Semicolon-separated concepts used for retrieval and reporting. |
| `prerequisites` | Empty | Semicolon-separated task IDs; every referenced task must pass first. |
| `max_attempts` | `3` | Positive integer before the task moves to `needs_review`. |
| `timeout_seconds` | `900` | Positive duration limit for one attempt. |
| `enabled` | `true` | Disabled rows do not dispatch. |

## Parsed task contract

```elixir
defmodule SymphonyElixir.Curriculum.Task do
  @enforce_keys [
    :id,
    :title,
    :instructions,
    :topic,
    :difficulty,
    :fixture,
    :verifier
  ]

  defstruct [
    :id,
    :title,
    :instructions,
    :topic,
    :difficulty,
    :fixture,
    :verifier,
    :timeout_seconds,
    tags: [],
    prerequisites: [],
    max_attempts: 3,
    enabled: true
  ]
end
```

Map a parsed task to the scheduler's current normalized structure in `elixir/lib/symphony_elixir/tracker/issue.ex`:

```elixir
%Tracker.Issue{
  id: task.id,
  identifier: task.id,
  title: task.title,
  description: task.instructions,
  priority: difficulty_priority(task.difficulty),
  state: runtime_state.status,
  labels: [task.topic | task.tags],
  blocked_by: unresolved_prerequisites(task),
  dispatchable: dispatchable?(task, runtime_state),
  native_ref: %{
    "curriculum_version" => task.version,
    "fixture" => task.fixture,
    "verifier" => task.verifier
  }
}
```

Recommended priority mapping is beginner `1`, intermediate `2`, and advanced `3`, so foundational ready tasks sort before advanced ones under the current orchestrator priority behavior.

## Verifier profile contract

CSV rows name a checked-in profile instead of embedding shell commands:

```yaml
version: 1

profiles:
  elixir_basic:
    timeout_seconds: 120
    checks:
      - id: format
        command: ["mix", "format", "--check-formatted"]
        required: true
      - id: compile
        command: ["mix", "compile", "--warnings-as-errors"]
        required: true
      - id: test
        command: ["mix", "test"]
        required: true

  elixir_otp:
    timeout_seconds: 180
    checks:
      - id: format
        command: ["mix", "format", "--check-formatted"]
        required: true
      - id: compile
        command: ["mix", "compile", "--warnings-as-errors"]
        required: true
      - id: test
        command: ["mix", "test", "--include", "curriculum"]
        required: true
      - id: credo
        command: ["mix", "credo", "--strict"]
        required: false
        weight: 0.1
```

Named profiles keep executable policy version-controlled and reviewable. Commands should be argument arrays rather than shell strings to avoid interpolation and shell metacharacters from curriculum input.

### Structured verifier result

```json
{
  "schema_version": 1,
  "task_id": "elixir-002",
  "attempt_id": "elixir-002-0002",
  "passed": false,
  "score": 0.75,
  "checks": [
    {
      "id": "test",
      "passed": false,
      "required": true,
      "exit_code": 2,
      "duration_ms": 1842,
      "output_summary": "Two handle_cast tests failed."
    }
  ],
  "feedback": "Implement asynchronous increment handling with handle_cast/2.",
  "finished_at": "2026-12-22T18:30:00Z"
}
```

`passed` is true only when every required check passes. `score` cannot override a required failure. Store full command output as an artifact and bound `output_summary` before placing it in a prompt. Verifier crashes are infrastructure errors, not failed learning attempts.

## Fixture contract

Each fixture should be a complete, independently runnable Elixir project that can be copied into an empty workspace. Dependencies must be locked; tests should avoid undeclared external services; fixtures must contain no credentials; and verification must not mutate the source fixture.

Keep authoritative tests outside the agent-visible workspace when stronger evaluation is required:

```text
curriculum/
|-- train.csv
|-- evaluation.csv
|-- verifiers.yml
|-- fixtures/
`-- private-tests/
```

The verifier may mount or copy private tests only after the Codex turn.

## Mutable runtime state contract

Store mutable state separately from the CSV:

```sql
CREATE TABLE curriculum_tasks (
  task_id TEXT PRIMARY KEY,
  curriculum_version INTEGER NOT NULL,
  curriculum_fingerprint TEXT NOT NULL,
  status TEXT NOT NULL,
  attempt_count INTEGER NOT NULL DEFAULT 0,
  best_score REAL,
  last_error TEXT,
  started_at TEXT,
  completed_at TEXT,
  updated_at TEXT NOT NULL
);
```

Allowed states:

```text
locked
ready
in_progress
passed
needs_review
disabled
```

Recommended transitions:

```text
locked -- prerequisites pass --> ready
ready -- agent starts --> in_progress
in_progress -- verifier passes --> passed
in_progress -- verifier fails and attempts remain --> ready
in_progress -- attempts exhausted --> needs_review
any non-running state -- enabled=false --> disabled
```

`needs_review` is preferable to a final `failed` state because a human may need to correct a fixture, verifier, or curriculum definition and requeue it.

## Attempt contract

Every run creates an immutable attempt:

```sql
CREATE TABLE curriculum_attempts (
  id TEXT PRIMARY KEY,
  task_id TEXT NOT NULL,
  attempt_number INTEGER NOT NULL,
  status TEXT NOT NULL,
  workspace_path TEXT,
  codex_thread_id TEXT,
  codex_turn_count INTEGER NOT NULL DEFAULT 0,
  retrieved_insight_ids TEXT NOT NULL DEFAULT '[]',
  started_at TEXT NOT NULL,
  finished_at TEXT,
  verifier_result TEXT,
  reflection TEXT,
  FOREIGN KEY (task_id) REFERENCES curriculum_tasks(task_id),
  UNIQUE (task_id, attempt_number)
);
```

Attempt statuses are `running`, `passed`, `failed_verification`, `agent_error`, `timed_out`, `blocked`, and `cancelled`.

## Experience contract

Only verifier-backed attempts should become learning experiences:

```json
{
  "schema_version": 1,
  "experience_id": "exp_elixir-002_0002",
  "task_id": "elixir-002",
  "attempt_id": "elixir-002-0002",
  "task_fingerprint": "sha256:...",
  "topic": "otp",
  "difficulty": "intermediate",
  "tags": ["genserver", "processes"],
  "outcome": "failed_verification",
  "score": 0.75,
  "prompt_artifact": "artifacts/prompts/elixir-002-0002.md",
  "diff_artifact": "artifacts/diffs/elixir-002-0002.patch",
  "verifier_artifact": "artifacts/verifiers/elixir-002-0002.json",
  "trajectory_artifact": "artifacts/trajectories/elixir-002-0002.jsonl",
  "reflection": {
    "cause": "The implementation handled calls but omitted casts.",
    "next_attempt": "Add handle_cast/2 and test asynchronous state updates.",
    "candidate_insights": [
      "Model each GenServer operation as call, cast, or info before implementing callbacks."
    ]
  },
  "created_at": "2026-12-22T18:30:00Z"
}
```

Large prompts, transcripts, diffs, and verifier logs belong in immutable artifacts referenced by the record, not embedded in the database.

## Insight contract

```json
{
  "schema_version": 1,
  "id": "ins_01J...",
  "text": "Classify each GenServer operation as call, cast, or info before implementing its callbacks.",
  "topics": ["otp"],
  "tags": ["genserver", "callbacks"],
  "status": "candidate",
  "confidence": 0.55,
  "positive_evidence": ["exp_elixir-002_0002"],
  "negative_evidence": [],
  "created_at": "2026-12-22T18:35:00Z",
  "updated_at": "2026-12-22T18:35:00Z"
}
```

Recommended promotion policy:

- One experience creates a `candidate` insight.
- Supporting evidence from two independent tasks may promote it to `active`.
- Contradictory evidence lowers confidence or retires the insight.
- Retrieval excludes low-confidence and retired insights.
- Human-authored insights carry an explicit `source: human` marker.

## Curriculum validation contract

Reject the curriculum before scheduling when:

- Required columns are missing.
- IDs are duplicated or malformed.
- A prerequisite references an unknown or disabled task.
- The prerequisite graph contains a cycle.
- A fixture escapes the configured curriculum root or is missing.
- A verifier profile is unknown.
- Numeric fields are invalid.
- The contract version is unsupported.

Report all discovered row errors together rather than failing one row at a time.

## Proposed workflow configuration

```yaml
tracker:
  kind: curriculum
  active_states:
    - ready
    - in_progress
  terminal_states:
    - passed
    - needs_review
  provider:
    curriculum_path: ./curriculum/train.csv
    verifier_path: ./curriculum/verifiers.yml
    state_path: ./.symphony/curriculum.db
    artifacts_root: ./.symphony/artifacts

workspace:
  root: ~/.symphony/elixir-curriculum-workspaces

agent:
  max_concurrent_agents: 2
  max_turns: 3
  max_retry_backoff_ms: 60000

codex:
  command: codex app-server
```

The exact fixture-copy mechanism remains a design decision. It must respect the current workspace path-safety and hook boundaries in `elixir/lib/symphony_elixir/workspace.ex` and must not rely on untrusted CSV fields as shell fragments.
