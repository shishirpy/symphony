# Orchestrator workflow

This diagram shows how `SymphonyElixir.Orchestrator` polls the tracker, selects work, supervises agents, and handles completion, blocking, and retries.

```mermaid
flowchart TD
    Start([Orchestrator starts]) --> Init[Load runtime configuration]
    Init --> Cleanup[Clean workspaces for terminal issues]
    Cleanup --> ScheduleTick[Schedule immediate tick]

    ScheduleTick --> Tick[Receive tick]
    Tick --> RefreshConfig[Refresh mutable runtime configuration]
    RefreshConfig --> Polling[Mark poll cycle in progress]
    Polling --> RunCycle[Receive run_poll_cycle]

    RunCycle --> FetchCandidates[Fetch active tracker issues]
    FetchCandidates --> ReconcileRunning[Reconcile running issues]
    ReconcileRunning --> ReconcileBlocked[Reconcile blocked issues]
    ReconcileBlocked --> CheckStalled[Detect stalled Codex sessions]
    CheckStalled --> SelectCandidates[Sort and select candidates]

    SelectCandidates --> Eligible{Issue eligible?}
    Eligible -- No --> MoreCandidates{More candidates?}
    Eligible -- Yes --> Capacity{Capacity available?}
    Capacity -- No --> MoreCandidates
    Capacity -- Yes --> Revalidate[Refresh issue before dispatch]

    Revalidate --> StillEligible{Still active and routable?}
    StillEligible -- No --> MoreCandidates
    StillEligible -- Yes --> SelectWorker[Select local or SSH worker]
    SelectWorker --> SpawnTask[Start AgentRunner under Task.Supervisor]
    SpawnTask --> Claim[Claim issue and monitor task]

    Claim --> Workspace[Create or reuse issue workspace]
    Workspace --> BeforeHook[Run before_run hook]
    BeforeHook --> StartCodex[Start Codex app-server session]
    StartCodex --> RunTurn[Send thread/start and turn/start]

    RunTurn --> TurnOutcome{Codex turn outcome}
    TurnOutcome -- Completed --> RefreshIssue[Refresh issue from tracker]
    TurnOutcome -- Input or approval required --> Blocked[Stop task and record blocked issue]
    TurnOutcome -- Failed, exited, or timed out --> Retry[Schedule retry with backoff]

    RefreshIssue --> Continue{Still active and routable?}
    Continue -- Yes, below max turns --> RunTurn
    Continue -- No --> NormalExit[AgentRunner exits normally]
    Continue -- Yes, max turns reached --> NormalExit

    NormalExit --> Release[Remove running entry and release claim]
    Release --> MoreCandidates

    Retry --> RetryTimer[Wait for retry timer]
    RetryTimer --> RetryRefresh[Refresh issue]
    RetryRefresh --> RetryEligible{Still eligible?}
    RetryEligible -- Yes --> SelectWorker
    RetryEligible -- No --> Release

    Blocked --> FuturePoll[Recheck during a later poll]
    FuturePoll --> BlockedEligible{State changed?}
    BlockedEligible -- Active and routable --> Release
    BlockedEligible -- Terminal or missing --> CleanupBlocked[Release claim and clean workspace]
    BlockedEligible -- Still blocked --> FuturePoll

    MoreCandidates -- Yes --> Eligible
    MoreCandidates -- No --> FinishCycle[Finish poll cycle]
    FinishCycle --> Dashboard[Notify dashboard]
    Dashboard --> NextTick[Schedule next tick]
    NextTick --> Tick

    classDef polling fill:#e8f1ff,stroke:#3569a8,color:#17202a
    classDef worker fill:#e9f7ef,stroke:#27834a,color:#17202a
    classDef decision fill:#fff4d6,stroke:#9a6b00,color:#17202a
    classDef failure fill:#fdecec,stroke:#b33a3a,color:#17202a

    class Init,Cleanup,ScheduleTick,Tick,RefreshConfig,Polling,RunCycle,FetchCandidates,ReconcileRunning,ReconcileBlocked,CheckStalled,SelectCandidates,MoreCandidates,FinishCycle,Dashboard,NextTick polling
    class Revalidate,SelectWorker,SpawnTask,Claim,Workspace,BeforeHook,StartCodex,RunTurn,RefreshIssue,NormalExit,Release worker
    class Eligible,Capacity,StillEligible,TurnOutcome,Continue,RetryEligible,BlockedEligible decision
    class Blocked,Retry,RetryTimer,RetryRefresh,FuturePoll,CleanupBlocked failure
```

## Main ownership boundaries

- `Orchestrator` owns polling, claims, dispatch, reconciliation, blocking, retries, and concurrency limits.
- `AgentRunner` owns one issue attempt, including its workspace hooks and repeated Codex turns.
- `Codex.AppServer` owns the Codex subprocess and app-server protocol.
- The tracker remains the source of truth for whether an issue still needs work.
