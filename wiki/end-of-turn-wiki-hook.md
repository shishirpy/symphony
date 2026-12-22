# End of turn wiki hook

This page explains how Symphony asks Codex to review each completed root turn for durable repository knowledge without creating an infinite continuation loop.

Last verified: 2026-12-22

## Implemented behavior

The trusted project hook configuration registers a `Stop` command hook in [`.codex/hooks.json`](../.codex/hooks.json). Codex invokes the command when the main agent is ready to end a turn. The command resolves its script from the Git root so it remains stable when Codex starts in a repository subdirectory.

The handler in [`.codex/hooks/wiki_after_turn.py`](../.codex/hooks/wiki_after_turn.py) reads the hook event as JSON from standard input and returns one of two responses:

1. On the initial `Stop`, it returns `decision: "block"` with a continuation prompt. The prompt tells the main agent to apply the root [`AGENTS.md`](../AGENTS.md) policy and spawn a `wiki-agent` only when the completed turn produced durable, non-trivial knowledge.
2. When `stop_hook_active` is `true`, it returns `continue: true` without another review request. This guard prevents the continuation created by the hook from recursively creating more continuations.

The continuation does not write wiki content itself. It gives the main agent a final review pass with the context of the completed turn. The main agent then delegates verification and writing to `wiki-agent` when the discovery meets the criteria in [`AGENTS.md`](../AGENTS.md).

## Why the hook uses a command continuation

The current Codex lifecycle-hook contract accepts `agent` and `prompt` handler declarations syntactically but skips them at runtime. A project hook therefore cannot directly launch `wiki-agent` as an agent handler.

The implemented workaround uses the supported `Stop` command handler to request a continuation. That continuation can use the normal agent delegation mechanism with the full turn context. The repository implementation of this decision is visible in:

- [`.codex/hooks.json`](../.codex/hooks.json), which declares a command handler rather than an agent handler.
- [`.codex/hooks/wiki_after_turn.py`](../.codex/hooks/wiki_after_turn.py), whose `REVIEW_PROMPT` requests conditional delegation to `wiki-agent`.
- [`AGENTS.md`](../AGENTS.md), which defines qualifying discoveries, evidence standards, and the repository-specific `wiki/` destination.

Because hook capabilities are part of Codex rather than Symphony, recheck the current official Codex Hooks documentation before replacing this workaround with a direct agent handler.

## Operational requirements

- Project-local hooks load only for a trusted repository. After adding or changing the hook, review and trust it through the Codex hook interface.
- The command requires `python3` and `git` on the local Codex host.
- The hook is designed for local Codex lifecycle hooks. It is not a Symphony workspace hook from `WORKFLOW.md`.
- A wiki review runs after every root turn, but `wiki-agent` should run only when the turn contains knowledge that qualifies under [`AGENTS.md`](../AGENTS.md).
- The hook timeout is ten seconds. The command only emits a small JSON response; actual wiki work happens in the subsequent continuation and is not constrained by that command timeout.

## Failure modes

| Symptom | Likely cause | Check |
| --- | --- | --- |
| No review occurs after a turn | The project hook has not been trusted or hooks are disabled | Inspect the Codex hook interface and confirm [`.codex/hooks.json`](../.codex/hooks.json) is loaded |
| Hook reports a command failure | `python3`, `git`, or the repository path is unavailable | Run the command from [`.codex/hooks.json`](../.codex/hooks.json) from the active working directory |
| Every review creates another review | The `stop_hook_active` guard was removed or its event shape changed | Check `main()` in [`.codex/hooks/wiki_after_turn.py`](../.codex/hooks/wiki_after_turn.py) |
| Trivial turns create wiki pages | The continuation or root policy was weakened | Compare `REVIEW_PROMPT` with the qualifying criteria in [`AGENTS.md`](../AGENTS.md) |

## Validation

Validate changes to this hook in three parts:

1. Parse [`.codex/hooks.json`](../.codex/hooks.json) as JSON.
2. Pass a `Stop` event with `stop_hook_active: false` to the script and confirm it returns a blocking continuation decision.
3. Pass a `Stop` event with `stop_hook_active: true` and confirm it returns `{"continue": true}`.

Finally, start a trusted Codex session in the repository and confirm the hook appears in the hook interface. Static script tests do not prove that the client loaded or trusted the project hook.
