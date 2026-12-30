---
tracker:
  kind: curriculum
  active_states: [ready, in_progress]
  terminal_states: [passed, needs_review, disabled]
  provider:
    curriculum_path: ./curriculum.csv
    verifier_path: ./verifiers.yml
    trajectories_path: ./trajectories
    solutions_path: ./solutions
    state_path: ./.symphony/curriculum.db
polling:
  interval_ms: 1000
workspace:
  root: ./.symphony/workspaces
hooks:
  after_create: |
    set -e
    mix deps.get --only dev --check-locked
    git init -q
    git add .
    git -c user.name="Symphony Curriculum" -c user.email="curriculum@example.invalid" commit -qm "fixture baseline"
agent:
  max_concurrent_agents: 1
  max_turns: 10
codex:
  command: codex app-server
  approval_policy: never
  thread_sandbox: workspace-write
---

You are solving the Elixir curriculum task `{{ issue.identifier }}`.

{{ issue.description }}

Work only in the supplied fixture repository. Inspect the existing code and tests, implement the
smallest correct fix, and run these checks before finishing:
- mix format --check-formatted
- mix compile --warnings-as-errors --force
- mix credo --strict
- mix test
- mix dialyzer --format short

Fix reported issues while preserving the task requirements. Do not weaken tests, suppress warnings,
or change the tooling to bypass a check.

{% if attempt %}
This is follow-up attempt {{ attempt }}. Resume from the current workspace and use any verifier
feedback below to correct the implementation.
{% endif %}
