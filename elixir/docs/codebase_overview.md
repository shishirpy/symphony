# Symphony Elixir codebase overview

Symphony Elixir is an OTP service that turns tracker issues into autonomous Codex work sessions. It reads runtime policy from `WORKFLOW.md`, polls a configured issue tracker, creates an isolated workspace for each selected issue, runs Codex in app-server mode, and reports progress through terminal and web dashboards.

The central design boundary is:

- `SymphonyElixir.Orchestrator` owns scheduling policy and worker lifecycle.
- `SymphonyElixir.AgentRunner` performs one scheduled unit of work.

Everything else either supplies these modules with configuration and issues, provides execution infrastructure, or presents their state.

## Runtime flow

```text
WORKFLOW.md
    |
    v
Workflow -> WorkflowStore -> Config.Schema -> Config
                                             |
Tracker API -> Tracker adapter -> Orchestrator
                                      |
                                      v
                                 AgentRunner
                                      |
                         +------------+------------+
                         |                         |
                         v                         v
                     Workspace              Codex App Server
                                                   |
                                                   v
                                         Provider-native tools

Orchestrator state -> terminal dashboard / Phoenix LiveView / JSON API
```

A normal polling cycle follows this sequence:

1. Reload the runtime configuration if `WORKFLOW.md` changed.
2. Fetch candidate issues from the configured tracker.
3. Reconcile running and blocked issues with their current tracker state.
4. Stop work that is no longer eligible and clean up terminal workspaces.
5. Sort eligible candidates and apply concurrency limits.
6. Claim selected issues and start an `AgentRunner` task for each one.
7. Record Codex events, completion, blocking conditions, and retry state.

## Application startup

`SymphonyElixir.Application` in `lib/symphony_elixir.ex` is the OTP application entry point. Its runtime supervisor starts:

- `Phoenix.PubSub`
- `SymphonyElixir.WorkflowStore`
- `SymphonyElixir.AgentRuntimeSupervisor`
- `SymphonyElixir.HttpServer`
- `SymphonyElixir.StatusDashboard`

`AgentRuntimeSupervisor` owns a `Task.Supervisor` and the `Orchestrator`. It uses a `:one_for_all` strategy so the scheduling authority and its task supervisor restart together.

The CLI in `lib/symphony_elixir/cli.ex` selects the workflow path, log directory, and optional HTTP port before starting the application. The default workflow path is `./WORKFLOW.md`.

## Configuration

Configuration passes through four layers:

```text
WORKFLOW.md -> Workflow -> WorkflowStore -> Config.Schema -> Config
```

### Workflow

`SymphonyElixir.Workflow` reads `WORKFLOW.md` and splits it into two parts:

- YAML front matter containing structured runtime settings
- A Markdown body containing the Codex prompt template

The loaded value has the conceptual shape:

```elixir
%{
  config: parsed_yaml,
  prompt_template: markdown_body
}
```

### WorkflowStore

`SymphonyElixir.WorkflowStore` is a `GenServer` that caches the last valid workflow and parsed settings. It checks the file every second and reloads it when the path, modification time, size, or content hash changes.

Startup fails if the initial workflow is invalid. After startup, a bad reload is logged and the process retains the last known good configuration. This lets the service continue running while an invalid edit is corrected.

### Config.Schema

`SymphonyElixir.Config.Schema` uses embedded Ecto schemas to cast, normalize, default, and validate the YAML configuration. Its nested schemas represent sections such as:

- `tracker`
- `polling`
- `workspace`
- `worker`
- `agent`
- `codex`
- `hooks`
- `server`
- `observability`

This is the primary place to add or validate a new `WORKFLOW.md` setting.

### Config

`SymphonyElixir.Config` is the public configuration facade. Most runtime code should read configuration through this module instead of reading environment variables directly.

```elixir
Config.settings()
# => {:ok, %Config.Schema{...}} | {:error, reason}

Config.settings!()
# => %Config.Schema{} or raises ArgumentError
```

`Config.settings/0` delegates to `WorkflowStore.settings/0`. Runtime modules generally use `settings!/0` because application startup has already established a valid configuration.

## Tracker abstraction

`SymphonyElixir.Tracker` defines the common adapter contract:

```elixir
fetch_issues_by_states/1
fetch_issues_by_ids/1
agent_tool_specs/0
execute_agent_tool/3
secret_environment_names/1
validate_config/1
```

The repository includes adapters for Linear, GitHub Issues, GitLab, Jira Cloud, Asana, and an in-memory test tracker. Each provider converts its native response into `SymphonyElixir.Tracker.Issue`.

Important normalized issue fields include:

```elixir
%Issue{
  id: "stable-provider-identity",
  identifier: "ABC-123",
  title: "Issue title",
  state: "In Progress",
  priority: 1,
  labels: [],
  blocked_by: [],
  dispatchable: true
}
```

The adapter decides whether an issue is dispatchable according to provider-specific rules. The orchestrator later applies generic state, label, claim, retry, and concurrency rules.

## Orchestrator

`SymphonyElixir.Orchestrator` is the core scheduling `GenServer`. Its state tracks:

```elixir
%State{
  running: %{},
  claimed: MapSet.new(),
  completed: MapSet.new(),
  blocked: %{},
  retry_attempts: %{},
  codex_totals: %{},
  codex_rate_limits: nil
}
```

The orchestrator is responsible for:

- Polling the tracker on the configured interval
- Reconciling running and blocked issues with tracker state
- Applying global, per-state, and per-host concurrency limits
- Sorting candidates by priority and creation time
- Selecting local or SSH workers
- Starting and monitoring agent tasks
- Detecting stalled sessions
- Scheduling retries with backoff
- Stopping work for terminal or ineligible issues
- Cleaning up terminal issue workspaces
- Aggregating Codex usage and rate-limit data

Workers communicate with it through process messages such as:

```elixir
{:worker_runtime_info, issue_id, runtime_info}
{:codex_worker_update, issue_id, update}
{:DOWN, ref, :process, pid, reason}
{:retry_issue, issue_id, retry_token}
```

Scheduling, claim ownership, retries, and reconciliation should remain centralized here because these behaviors share mutable runtime state.

## Agent execution

`SymphonyElixir.AgentRunner` executes one tracker issue on one selected worker. Its lifecycle is:

```text
Select worker
    |
Create or reuse workspace
    |
Run before_run hook
    |
Start Codex session
    |
Run Codex turn
    |
Refresh issue from tracker
    |
Continue if still active and routable
    |
Stop session
    |
Run after_run hook
```

The first Codex turn receives the rendered workflow prompt. After a normal turn completes, the runner fetches the issue again. If it remains active and routable, the same Codex thread receives a continuation turn. This repeats up to `agent.max_turns`.

The orchestrator owns retries and worker placement. A single `AgentRunner` lifetime does not move between hosts.

## Workspace lifecycle

`SymphonyElixir.Workspace` manages one isolated directory per issue. It handles:

- Safe workspace keys derived from issue identifiers
- Local and remote SSH workspaces
- Workspace path-boundary validation
- `after_create`, `before_run`, `after_run`, and `before_remove` hooks
- Cleanup after failed creation
- Cleanup for terminal issues

A key safety invariant is that Codex runs inside the configured workspace root, never inside the Symphony source repository.

A Git-backed workflow commonly uses an `after_create` hook to populate a new workspace:

```yaml
workspace:
  root: ~/code/workspaces

hooks:
  after_create: |
    git clone git@github.com:org/repository.git .
```

## Codex integration

`SymphonyElixir.Codex.AppServer` starts `codex app-server` as a local or SSH subprocess and communicates with it through newline-delimited JSON over an Erlang port.

The protocol flow is approximately:

```text
Start codex app-server
    |
initialize
    |
thread/start
    |
turn/start
    |
stream notifications
    |
turn/completed, turn/failed, or input required
```

The module handles:

- Process launch and shutdown
- Thread and turn creation
- Streaming events
- Silence timeouts
- Token usage and rate-limit updates
- Approval requests
- User-input and MCP elicitation requests
- Dynamic tool calls
- Malformed output and process exits

`SymphonyElixir.Codex.DynamicTool` connects provider-native tools to a Codex session. For example, the Linear adapter can expose `linear_graphql`. Symphony executes these calls on the host and removes declared tracker-token variables from the Codex child environment.

## Prompt rendering

`SymphonyElixir.PromptBuilder` renders the Markdown body of `WORKFLOW.md` with Solid templates. Issue data is available to the template:

```liquid
Work on {{ issue.identifier }}.

Title: {{ issue.title }}
Description: {{ issue.description }}
```

If the Markdown body is blank, `SymphonyElixir.Config` supplies a default prompt containing the issue identifier, title, and description.

## Observability

`SymphonyElixir.StatusDashboard` renders terminal status. The modules under `lib/symphony_elixir_web` implement the Phoenix LiveView dashboard and JSON API.

The observable runtime state includes:

- Running, blocked, and retrying issues
- Worker hosts and workspace paths
- Codex session identifiers and turn counts
- Latest Codex activity
- Token totals and throughput
- Account rate limits
- Tracker polling status

The HTTP API includes:

```text
GET  /api/v1/state
GET  /api/v1/:issue_identifier
POST /api/v1/refresh
```

## Module responsibility map

| Change | Primary module |
| --- | --- |
| Add or validate configuration | `Config.Schema`, then `Config` if a public accessor is needed |
| Change workflow loading or reload behavior | `Workflow` and `WorkflowStore` |
| Change scheduling, claims, retries, or concurrency | `Orchestrator` |
| Change one issue's execution lifecycle | `AgentRunner` |
| Change workspace creation, hooks, or cleanup | `Workspace` |
| Change Codex protocol behavior | `Codex.AppServer` |
| Add a tracker provider | New adapter, client, and agent tool; register it in `Tracker` |
| Change prompt variables or rendering | `PromptBuilder` |
| Change terminal presentation | `StatusDashboard` |
| Change the web dashboard or API | `symphony_elixir_web` |

## Tests and validation

Tests live under `test/`. The repository favors focused tests of real OTP processes and observable behavior. For a narrow change, run the relevant test file while iterating. Before handoff, the main quality gate is:

```bash
make all
```

Public functions in `lib/` require adjacent `@spec` declarations unless they implement callbacks. Behavioral or configuration changes should also update the relevant README, `WORKFLOW.md`, or root `SPEC.md` when appropriate.
