# Elixir curriculum for coding agents

The agent learns by implementing code in isolated Mix projects, checking its
assumptions with experiments, and applying what worked to a different problem.
The runnable catalog starts with language fundamentals. The follow-on tracks
below describe the next fixtures to build and the evidence each should produce.

## Runnable track

Each passing exercise unlocks the next. The existing workflow runs formatting,
warning-free compilation, Credo, ExUnit, and Dialyzer.

| Exercise | Implementation task | Evidence |
| --- | --- | --- |
| `elixir-t1-001` | Repair a map lookup at its API boundary. | Distinguish invalid keys, missing keys, and values under atom or string keys. |
| `elixir-t1-002` | Implement list mapping using recursion. | Handle the empty list and preserve order for a populated list. |
| `elixir-t1-003` | Validate a payload with `with`. | Preserve the documented error tuple for each invalid field. |
| `elixir-t1-004` | Read cursor pages lazily with `Stream.resource/3`. | Avoid eager fetches and emit the final page before ending the stream. |
| `elixir-t1-005` | Construct a validated job struct. | Distinguish a missing priority from an explicitly invalid one and preserve validation order. |
| `elixir-t1-006` | Declare a job-source behaviour and implement an in-memory adapter. | Satisfy the required callback and its success and failure contracts. |
| `elixir-t1-007` | Aggregate completed jobs by owner. | Filter, count, and resolve ties deterministically across input orderings. |

From the `elixir/` directory, run `make curriculum` and use
`make curriculum-status` and `make curriculum-review` to inspect attempts.
See the [runner instructions](../../README.md) for toolchain setup, verifier
requirements, and archived trajectories.

## Follow-on tracks

Use small, independently runnable fixtures. Within a track, unlock exercises
in the order shown. The OTP and integration tracks follow the language track.
Concurrency follows OTP. Distribution follows OTP and concurrency. Web and
persistence follow integration. Performance follows integration and concurrency.
Metaprogramming follows the language track and can run alongside OTP.
Each track's transfer example belongs in the evaluation set.

| Track | Practice sequence | Required evidence | Held-out transfer task |
| --- | --- | --- | --- |
| OTP lifecycle | Build a process with request/reply messages and references. Convert it to a GenServer with an explicit state owner. Supervise it and exercise restart behavior. | Correlate replies with their requests, observe state via the public API, and monitor the original PID before proving its replacement can answer a call. | Repair a supervised session registry that loses track of a restarted child. |
| Concurrency | Build a bounded parallel mapper. Handle timeout and exit results. Add cancellation to a batch operation. | Coordinate workers with messages, assert the maximum number in flight, preserve input/result association, and verify worker cleanup. | Fetch batches from a fake provider where one request exits and another exceeds its deadline. |
| Integration and observability | Parse a fake HTTP response into a domain result. Retry explicitly retryable failures with an injected clock or delay function. Emit telemetry for success and failure. | Verify request counts, retry budget, terminal error mapping, and telemetry metadata without network calls or real delays. | Implement cursor-based ingestion against an unfamiliar response format while retaining the original failure cause. |
| Ecto and persistence | Write a changeset, translate a unique constraint failure, then implement a multi-step transaction with a forced failure. | Assert changeset errors, check that a retry preserves one logical record, and verify rollback from a separate query. Use an isolated test database. | Repair an import that creates a parent record even when a child insert fails. |
| Phoenix and LiveView | Build a filtered list with a public route, then add an asynchronous refresh. | Verify empty and error states, URL/filter consistency, and stale-result handling through the public page interface. | Fix a search view whose older response overwrites the latest results. |
| Distribution | Run two local nodes, monitor a remote worker, and define the behavior of in-flight requests after a disconnect. | Exercise the connected and disconnected cases and verify recovery with a bounded deadline. | Restore service after a worker rejoins under a new PID while old requests are still outstanding. |
| Performance | Profile an eager transformation. Implement a streaming or single-pass alternative. Compare equivalent implementations on small, large, and skewed inputs. | Preserve outputs and report the input generator, versions, elapsed time, and a relevant memory measure. Use deterministic consumption or operation counts for automated gates. | Reduce peak memory in a pipeline that reads unevenly sized pages. |
| Metaprogramming | Implement the base API with functions. Add a small macro only for a requirement that needs compile-time expansion. | Verify expansion, variable hygiene, and a useful compile-time error for invalid input. | Repair a DSL macro that captures a variable from the caller. |

### Capstone

Build a supervised import service with a replaceable source behaviour. Read
cursor pages lazily, validate incoming records, and persist results with a
bounded concurrency limit. Provide a status report and emit telemetry for
completed and failed imports. Supply a fake source and test database so an
evaluator can reproduce each failure.

Acceptance scenarios cover successful import, repeat submission, malformed
records, a timeout during a later page, and restart while work is in progress.
Tests should prove which records persist and which can be retried.

## Exercise and evaluation design

1. **Train.** Give the agent a behavior contract, starter code, and tests. Ask
   it to reproduce a failing case, implement the smallest fix, and run the
   verifiers. When an exercise teaches a particular technique, include an
   observable reason to use it, such as partial consumption for a lazy stream.
2. **Review.** Use the saved trajectory to compare the first attempt with the
   passing repair. A candidate skill should capture the situation, the
   decision that fixed it, the targeted verification, and a counterexample
   that limits when the advice applies.
3. **Measure transfer.** Keep held-out fixtures, tests, and prior results
   outside the training workspace and its recalled experiences. Run the same
   model on the same held-out tasks with identical prompts and budgets. Vary
   only whether the agent receives the candidate skill. Record pass rate,
   first-attempt pass rate, retry count, time, and tokens when recorded. Track
   tool and environment failures separately from behavior failures.
4. **Promote on evidence.** Keep a skill when it improves held-out outcomes
   across at least two distinct scenarios and preserves the existing expected
   behaviors. Record the task IDs, verifier results, and toolchain versions
   used to make that decision. Prioritize the next fixture using missed
   behaviors and recurring failure categories from completed evaluations.

The current runner records verifier results, trajectories, and prior
experiences for the runnable track. Held-out comparisons and skill promotion
are curriculum authoring and review procedures.
