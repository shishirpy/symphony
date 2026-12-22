# ExpeL Elixir curriculum agent architecture proposal

This page records the broader design proposal for making Symphony a self-improving Elixir developer agent whose work comes from a CSV curriculum rather than an external issue tracker. The initial curriculum execution slice is now implemented; see [Curriculum adapter implementation](curriculum-adapter-implementation.md). Sections below remain recommendations unless explicitly identified as implemented.

Last verified: 2026-12-22

## Proposal status

**Status:** Partially implemented. CSV scheduling, SQLite attempt state, objective verification, verifier-grounded retry feedback, and related-success recall are shipped. Automatic cross-task insight extraction and the complete ExpeL learning loop remain proposals.

The proposal adapts the ideas from [ExpeL](https://arxiv.org/abs/2308.10144) and its [official implementation](https://github.com/LeapLabTHU/ExpeL): retain successful trajectories, learn natural-language insights from verified successes and failures, and retrieve relevant experience for later tasks without changing model weights.

## Existing boundaries to preserve

Current Symphony already has useful seams for this design:

- `elixir/lib/symphony_elixir/tracker.ex` defines an adapter boundary that returns normalized work items and isolates provider-specific behavior.
- `elixir/lib/symphony_elixir/tracker/issue.ex` supplies the scheduler's stable issue representation, including state, labels, blockers, and dispatchability.
- `elixir/lib/symphony_elixir/orchestrator.ex` owns polling, claims, concurrency, reconciliation, retries, and task supervision.
- `elixir/lib/symphony_elixir/agent_runner.ex` owns one work attempt: workspace setup, hooks, a Codex app-server session, repeated turns, and tracker refresh.
- `elixir/lib/symphony_elixir/prompt_builder.ex` renders the first-turn prompt from normalized issue data.
- `elixir/lib/symphony_elixir/config/schema.ex` validates tracker and runtime configuration.

The proposal keeps scheduler policy in `Orchestrator`. Curriculum and experiential-learning policy should live behind the tracker boundary and around execution and prompt construction, not inside the scheduler.

## Recommended architecture

```text
curriculum.csv
      |
      v
Curriculum tracker adapter --------> SQLite curriculum state
      |                                  |
      | normalized Tracker.Issue         | attempts and status
      v                                  |
Symphony Orchestrator <------------------+
      |
      v
AgentRunner
      |
      +--> retrieve relevant insights and successful examples
      |
      v
PromptBuilder --> Codex App Server --> workspace changes
                                      |
                                      v
                               objective verifier
                                /            \
                         verified pass    verified failure
                              |                |
                              +-------> experience store
                                            |
                                            v
                                      insight extractor
                                            |
                                            v
                                      insight store
```

### Source-of-truth boundaries

| Concern | Recommended source of truth |
| --- | --- |
| Task definitions and prerequisite graph | Version-controlled curriculum CSV |
| Mutable task state and attempt counters | SQLite sidecar database |
| Whether an attempt succeeded | Objective verifier result |
| Raw evidence from an attempt | Immutable artifacts and normalized experience records |
| Reusable learned guidance | Evidence-backed insight store |
| Scheduling, claims, and concurrency | Existing Symphony orchestrator |

A Codex `turn/completed` message means only that a turn ended normally. It must not mark a curriculum task as passed. Current `AgentRunner` refreshes tracker state after a normal turn (`continue_with_issue?/2` in `elixir/lib/symphony_elixir/agent_runner.ex`); the proposed curriculum adapter should expose verifier-derived state through that same boundary.

## Proposed components

```text
elixir/lib/symphony_elixir/curriculum/
|-- adapter.ex
|-- task.ex
|-- store.ex
|-- verifier.ex
|-- experience_store.ex
|-- experience_retriever.ex
`-- insight_extractor.ex
```

### Curriculum adapter

Add `tracker.kind: curriculum` to the adapter registry in `elixir/lib/symphony_elixir/tracker.ex`. The adapter should implement the existing tracker callbacks and convert eligible rows into `%SymphonyElixir.Tracker.Issue{}` records.

Prerequisites become `blocked_by`; topic and tags become labels; the stable CSV task ID becomes both `id` and `identifier`. `dispatchable` should be true only when the row is enabled, its prerequisites have passed, and mutable state allows another attempt.

### Curriculum state store

Treat the CSV as an immutable catalog during a run. Store task state, attempt counters, scores, timestamps, and errors in SQLite. Rewriting the CSV from concurrent worker completions risks lost updates and mixes author intent with runtime data.

### Objective verifier

Run named, version-controlled verifier profiles after an attempt. Required checks determine pass or failure; scores remain informational. Infrastructure failures must be recorded separately from learning failures so the agent does not learn from a broken test runner.

### Experience store

Record each verified attempt as an immutable experience containing task metadata, retrieved insight IDs, outcome, bounded summaries, reflection, and references to prompt, diff, trajectory, and verifier artifacts. Prefer a normalized event format over depending on the raw Codex protocol transcript.

### Reflection and insight extraction

On a verified failure, produce a task-specific reflection describing the cause and the next attempt. Do not immediately promote one reflection into global guidance.

Periodically compare a failed attempt followed by a success, several successes in the same topic, or evidence that contradicts an existing insight. The extractor should propose explicit `add`, `edit`, `upvote`, `downvote`, or `retire` operations with experience IDs as evidence.

### Experience retrieval

Before the first turn, retrieve a small set of:

- Active insights matching topic and tags
- One or two similar successful trajectories
- The immediately preceding reflection when retrying the same task

Begin with deterministic topic, tag, difficulty, and prerequisite matching. Add embeddings only when curriculum scale makes them necessary. Keep retrieved context small enough that it does not crowd out the exercise.

## Recommended attempt lifecycle

```text
ready task
    |
    v
create isolated workspace from fixture
    |
    v
retrieve insights and relevant successes
    |
    v
render prompt and run Codex turns
    |
    v
run verifier profile
    |
    +-- pass --> store successful experience --> mark task passed
    |
    +-- fail --> store failed experience --> reflect
                                              |
                                   attempts remain?
                                      /       \
                                    yes       no
                                     |         |
                                   ready   needs_review
```

## Training and evaluation separation

Maintain separate training and evaluation curriculum files and state stores. Training attempts may update experiences and insights. Evaluation attempts must use a frozen insight snapshot and must not update learning state until the evaluation result has been recorded.

Recommended layout:

```text
curriculum/
|-- train.csv
|-- evaluation.csv
|-- verifiers.yml
|-- fixtures/
`-- private-tests/
```

This boundary is necessary to measure whether accumulated experience improves performance rather than leaking evaluation answers into future prompts.

## Recommended implementation phases

1. **CSV tracker:** parse tasks, validate prerequisites, dispatch ready rows, and persist state.
2. **Objective verification:** run named verifier profiles and derive task state only from structured results.
3. **Same-task reflection:** feed verifier-backed failure analysis into retries.
4. **Experience storage:** retain normalized attempts, diffs, verifier results, and reflections.
5. **Cross-task insights:** extract evidence-backed reusable lessons.
6. **Retrieval:** augment prompts with a bounded set of relevant insights and successful examples.
7. **Evaluation discipline:** freeze learning state and report held-out curriculum performance.

## Design decisions requiring review

- Whether SQLite should be accessed directly by the adapter or through a dedicated supervised process
- Whether verification belongs inside `AgentRunner` or in a curriculum-specific execution service invoked by it
- How private tests are mounted without exposing them to Codex
- Which Codex events are stable enough for the normalized trajectory format
- How insight promotion, contradiction, and retirement thresholds are governed
- Whether evaluation runs share workspaces, dependency caches, or model settings with training runs
