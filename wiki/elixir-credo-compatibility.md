# Elixir and Credo compatibility

Use this note to distinguish a tokenizer crash from strict lint findings.

Last verified: 2026-12-30

On Elixir 1.20.4 with OTP 29, the previously locked Credo 1.7.16 raised `FunctionClauseError` in `Credo.Code.Token.position/1` when the spacing check encountered a seven-element sigil token. The `~w(...)` list in `elixir/test/symphony_elixir/curriculum_test.exs` triggered this path. Check `elixir --version` first. The repository selects Elixir 1.19.5 with OTP 28 in `elixir/mise.toml`. From `elixir/`, use `mise exec -- mix lint` to run with the configured toolchain.

Upgrading Credo to 1.7.19 in `elixir/mix.lock` resolved the crash on Elixir 1.20.4 and OTP 29, exposing 33 strict lint findings. Subsequent refactoring cleared all 33. Both checks in the `lint` alias in `elixir/mix.exs` passed (`specs.check` and `credo --strict`). Compiler warnings can still appear independently of those checks.
