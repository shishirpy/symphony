# What to automate and what to learn in the curriculum

Automate checks that can reliably decide whether an implementation meets a requirement. Reserve learning for decisions that depend on the task's contract, context or trade-offs.

Last verified: 2026-12-30

## What Symphony does today

The example's `elixir_basic` profile in `elixir/examples/curriculum/verifiers.yml` requires all five commands in order.

| Command | What it checks |
| --- | --- |
| `mix format --check-formatted` | Consistent formatting |
| `mix compile --warnings-as-errors --force` | Compilation and warnings on a fresh compile |
| `mix credo --strict` | Configured lint and refactoring rules |
| `mix test` | Behavior covered by fixture tests |
| `mix dialyzer --format short` | Static analysis findings, including incompatible types |

The verifier runs all checks. Retry feedback includes failed checks and their output summaries. The trajectory preserves per-check results alongside the attempt's code and patches when available. The first required failure determines the summary classification, so inspect `verification.json` before attributing a failure to one cause. A missing executable or timeout gives no evidence that the implementation is wrong.

The [curriculum adapter](curriculum-adapter-implementation.md) retrieves prior feedback and related successful changes. It does not promote lint messages into learned rules. See `elixir/lib/symphony_elixir/curriculum/verifier.ex`, `failure_classifier.ex` in the same directory and the retry and missing-verifier tests in `elixir/test/symphony_elixir/curriculum_trajectory_test.exs`.

## Example of a decision that needs judgment

Credo's `RedundantWithClauseResult` check can flag a final match that simply returns the matched value. Consider this illustrative parser.

```elixir
with {:ok, raw} <- fetch_count(payload),
     {:ok, count} <- parse_count(raw) do
  {:ok, count}
end
```

Without an `else`, a failed match returns the unmatched value. Returning the final call directly preserves both success and failure here.

```elixir
with {:ok, raw} <- fetch_count(payload) do
  parse_count(raw)
end
```

Now suppose the original `with` has an `else` that maps `:error` to `{:error, :invalid_count}`. If `parse_count/1` returns `:error`, moving it into the body bypasses that mapping. Test the malformed input before accepting the rewrite. The parser exercise in `elixir/examples/curriculum/fixtures/elixir-t1-003/test/payload_parser_test.exs` requires a specific error for a malformed count.

## Recommended learning policy

Keep the diagnostic, before-and-after code, test evidence and verifier outcome together. Leave repeatable syntax and style detection to the tools. When a missing edge case has a clear expected result, encode it as a regression test.

For [future insight extraction](expel-elixir-curriculum-architecture-proposal.md), compare failures with passing repairs across tasks. Look for a decision that generalizes, such as checking which failures an error handler must translate before moving a call. Record the conditions, counterexamples and supporting attempt IDs. A single passing rewrite is insufficient evidence for a blanket rule to remove final matches.
