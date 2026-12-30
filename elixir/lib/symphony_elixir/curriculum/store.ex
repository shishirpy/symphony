defmodule SymphonyElixir.Curriculum.Store do
  @moduledoc """
  Serializes curriculum state and experience writes through one SQLite owner.
  """

  use GenServer

  alias Exqlite.Basic
  alias SymphonyElixir.Config
  alias SymphonyElixir.Curriculum.Task

  defmodule State do
    @moduledoc false
    defstruct [:path, :connection]
  end

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @spec sync_tasks([Task.t()]) :: :ok | {:error, term()}
  def sync_tasks(tasks), do: GenServer.call(__MODULE__, {:sync_tasks, tasks}, 30_000)

  @spec task_states() :: {:ok, map()} | {:error, term()}
  def task_states, do: GenServer.call(__MODULE__, :task_states)

  @spec start_attempt(Task.t(), Path.t()) :: {:ok, String.t()} | {:error, term()}
  def start_attempt(task, workspace), do: GenServer.call(__MODULE__, {:start_attempt, task, workspace})

  @spec finish_attempt(Task.t(), Path.t(), map()) :: :ok | {:error, term()}
  def finish_attempt(task, workspace, verifier_result) do
    GenServer.call(__MODULE__, {:finish_attempt, task, workspace, verifier_result}, 30_000)
  end

  @spec attempt_context(String.t()) :: {:ok, map()} | {:error, term()}
  def attempt_context(id), do: GenServer.call(__MODULE__, {:attempt_context, id})

  @spec abort_attempt(Task.t(), map()) :: :ok | {:error, term()}
  def abort_attempt(task, report) do
    GenServer.call(__MODULE__, {:abort_attempt, task, report})
  end

  @spec relevant_experiences(Task.t(), non_neg_integer()) :: {:ok, [map()]} | {:error, term()}
  def relevant_experiences(task, limit \\ 2) do
    GenServer.call(__MODULE__, {:relevant_experiences, task, limit})
  end

  @impl true
  def init(_opts), do: {:ok, %State{}}

  @impl true
  def handle_call(message, _from, state) do
    case ensure_connection(state) do
      {:ok, connected} ->
        {reply, updated} = handle_connected_call(message, connected)
        {:reply, reply, updated}

      {:error, reason} ->
        {:reply, {:error, reason}, state}
    end
  end

  @impl true
  def terminate(_reason, %State{connection: nil}), do: :ok
  def terminate(_reason, %State{connection: connection}), do: Basic.close(connection)

  defp handle_connected_call({:sync_tasks, tasks}, state) do
    reply = transaction(state.connection, fn -> do_sync_tasks(state.connection, tasks) end)
    {reply, state}
  end

  defp handle_connected_call(:task_states, state) do
    reply =
      query(state.connection, "SELECT task_id, status, attempt_count, best_score, last_error FROM curriculum_tasks")
      |> map_rows(fn [id, status, attempts, score, error] ->
        {id, %{status: status, attempt_count: attempts, best_score: score, last_error: error}}
      end)
      |> then(fn
        {:ok, entries} -> {:ok, Map.new(entries)}
        error -> error
      end)

    {reply, state}
  end

  defp handle_connected_call({:attempt_context, id}, state) do
    sql = """
    SELECT r.id, t.attempt_count, a.id, a.started_at, a.workspace_path
    FROM curriculum_tasks t CROSS JOIN curriculum_run r
    LEFT JOIN curriculum_attempts a ON a.task_id=t.task_id AND a.status='running'
    WHERE t.task_id=?1 ORDER BY a.started_at DESC LIMIT 1
    """

    reply =
      case query(state.connection, sql, [id]) do
        {:ok, [[run, number, attempt, started, workspace]]} ->
          {:ok,
           %{
             run_id: run,
             task_id: id,
             trajectory_id: "#{run}/#{id}",
             attempt: number,
             attempt_id: attempt,
             started_at: started,
             workspace: workspace
           }}

        {:ok, []} ->
          {:error, :unknown_task}

        error ->
          error
      end

    {reply, state}
  end

  defp handle_connected_call({:start_attempt, task, workspace}, state) do
    attempt_id = "#{task.id}-#{:crypto.strong_rand_bytes(16) |> Base.encode16(case: :lower)}"
    now = DateTime.utc_now() |> DateTime.to_iso8601()

    reply =
      transaction(state.connection, fn ->
        with :ok <-
               execute(state.connection, "UPDATE curriculum_tasks SET status = 'in_progress', attempt_count = attempt_count + 1, started_at = ?1, updated_at = ?1 WHERE task_id = ?2", [now, task.id]),
             :ok <-
               execute(state.connection, "INSERT INTO curriculum_attempts (id, task_id, status, workspace_path, started_at) VALUES (?1, ?2, 'running', ?3, ?4)", [attempt_id, task.id, workspace, now]) do
          {:ok, attempt_id}
        end
      end)

    {reply, state}
  end

  defp handle_connected_call({:finish_attempt, task, workspace, result}, state) do
    connection = state.connection
    reply = transaction(connection, fn -> finish_attempt_transaction(connection, task, workspace, result) end)
    {reply, state}
  end

  defp handle_connected_call({:abort_attempt, task, report}, state) do
    now = report.finished_at
    inspected_reason = report.error

    reply =
      transaction(state.connection, fn ->
        with {:ok, [[attempt_id]]} <-
               query(
                 state.connection,
                 "SELECT id FROM curriculum_attempts WHERE task_id = ?1 AND status = 'running' ORDER BY started_at DESC LIMIT 1",
                 [task.id]
               ),
             {:ok, [[attempt_count]]} <-
               query(
                 state.connection,
                 "SELECT attempt_count FROM curriculum_tasks WHERE task_id = ?1",
                 [task.id]
               ),
             next_status = failure_status(task, attempt_count),
             :ok <-
               execute(
                 state.connection,
                 "UPDATE curriculum_attempts SET status = 'agent_error', finished_at = ?1, verifier_result_json = ?2 WHERE id = ?3",
                 [now, Jason.encode!(report), attempt_id]
               ),
             :ok <-
               execute(
                 state.connection,
                 "UPDATE curriculum_tasks SET status = ?1, last_error = ?2, updated_at = ?3 WHERE task_id = ?4",
                 [next_status, inspected_reason, now, task.id]
               ) do
          :ok
        else
          {:ok, []} -> :ok
          error -> error
        end
      end)

    {reply, state}
  end

  defp handle_connected_call({:relevant_experiences, task, limit}, state) do
    reply =
      query(
        state.connection,
        "SELECT task_id, title, topic, tags_json, outcome, verifier_feedback, diff_summary FROM curriculum_experiences WHERE (task_id = ?1 AND outcome = 'failed_verification') OR (outcome = 'passed' AND task_id != ?1 AND (topic = ?2 OR tags_json LIKE ?3)) ORDER BY CASE WHEN task_id = ?1 THEN 0 ELSE 1 END, created_at DESC LIMIT ?4",
        [task.id, task.topic, "%#{List.first(task.tags) || "__no_tag__"}%", limit]
      )
      |> map_rows(fn [task_id, title, topic, tags_json, outcome, feedback, diff_summary] ->
        %{
          task_id: task_id,
          title: title,
          topic: topic,
          tags: decode_json_list(tags_json),
          outcome: outcome,
          feedback: feedback,
          diff_summary: diff_summary
        }
      end)

    {reply, state}
  end

  defp failure_status(task, count) when count >= task.max_attempts, do: "needs_review"
  defp failure_status(_, _), do: "ready"

  defp ensure_connection(%State{} = state) do
    with {:ok, path} <- configured_path() do
      if state.path == path and not is_nil(state.connection) do
        {:ok, state}
      else
        open_connection(state.connection, path)
      end
    end
  end

  defp open_connection(previous, path) do
    if previous, do: Basic.close(previous)
    File.mkdir_p!(Path.dirname(path))

    with {:ok, connection} <- Basic.open(path),
         :ok <- migrate(connection) do
      {:ok, %State{path: path, connection: connection}}
    end
  end

  defp configured_path do
    settings = Config.settings!().tracker

    case settings.provider["state_path"] do
      path when is_binary(path) and path != "" -> {:ok, expand_from_workflow(path)}
      _ -> {:error, :missing_curriculum_state_path}
    end
  end

  defp migrate(connection) do
    statements = [
      "PRAGMA journal_mode = WAL",
      "PRAGMA foreign_keys = ON",
      "CREATE TABLE IF NOT EXISTS curriculum_run (singleton INTEGER PRIMARY KEY CHECK(singleton=1), id TEXT NOT NULL)",
      "INSERT OR IGNORE INTO curriculum_run VALUES (1, lower(hex(randomblob(16))))",
      "CREATE TABLE IF NOT EXISTS curriculum_tasks (task_id TEXT PRIMARY KEY, curriculum_version INTEGER NOT NULL, curriculum_fingerprint TEXT NOT NULL, title TEXT NOT NULL, topic TEXT NOT NULL, tags_json TEXT NOT NULL, prerequisites_json TEXT NOT NULL, max_attempts INTEGER NOT NULL, status TEXT NOT NULL, attempt_count INTEGER NOT NULL DEFAULT 0, best_score REAL, last_error TEXT, started_at TEXT, completed_at TEXT, updated_at TEXT NOT NULL)",
      "CREATE TABLE IF NOT EXISTS curriculum_attempts (id TEXT PRIMARY KEY, task_id TEXT NOT NULL, status TEXT NOT NULL, workspace_path TEXT, started_at TEXT NOT NULL, finished_at TEXT, verifier_result_json TEXT, FOREIGN KEY(task_id) REFERENCES curriculum_tasks(task_id))",
      "CREATE TABLE IF NOT EXISTS curriculum_experiences (id TEXT PRIMARY KEY, task_id TEXT NOT NULL, attempt_id TEXT NOT NULL, title TEXT NOT NULL, topic TEXT NOT NULL, tags_json TEXT NOT NULL, outcome TEXT NOT NULL, score REAL, verifier_feedback TEXT, diff_summary TEXT, created_at TEXT NOT NULL, FOREIGN KEY(task_id) REFERENCES curriculum_tasks(task_id), FOREIGN KEY(attempt_id) REFERENCES curriculum_attempts(id))",
      "CREATE INDEX IF NOT EXISTS curriculum_experiences_topic_idx ON curriculum_experiences(topic, outcome, created_at)"
    ]

    Enum.reduce_while(statements, :ok, fn statement, :ok ->
      case execute(connection, statement) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp do_sync_tasks(connection, tasks) do
    now = DateTime.utc_now() |> DateTime.to_iso8601()

    with :ok <- upsert_tasks(connection, tasks, now),
         {:ok, rows} <- query(connection, "SELECT task_id, status FROM curriculum_tasks") do
      states = Map.new(rows, fn [id, status] -> {id, status} end)
      update_readiness(connection, tasks, states, now)
    end
  end

  defp initial_status(%{enabled: false}), do: "disabled"
  defp initial_status(%{prerequisites: []}), do: "ready"
  defp initial_status(_), do: "locked"

  defp upsert_tasks(connection, tasks, now) do
    Enum.reduce_while(tasks, :ok, fn task, :ok ->
      fingerprint = :crypto.hash(:sha256, :erlang.term_to_binary(task)) |> Base.encode16(case: :lower)
      initial_status = initial_status(task)

      params = [task.id, task.version, fingerprint, task.title, task.topic, Jason.encode!(task.tags), Jason.encode!(task.prerequisites), task.max_attempts, initial_status, now]

      sql =
        "INSERT INTO curriculum_tasks (task_id, curriculum_version, curriculum_fingerprint, title, topic, tags_json, prerequisites_json, max_attempts, status, updated_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10) ON CONFLICT(task_id) DO UPDATE SET curriculum_version = excluded.curriculum_version, curriculum_fingerprint = excluded.curriculum_fingerprint, title = excluded.title, topic = excluded.topic, tags_json = excluded.tags_json, prerequisites_json = excluded.prerequisites_json, max_attempts = excluded.max_attempts, status = CASE WHEN curriculum_tasks.status IN ('passed', 'in_progress', 'needs_review') THEN curriculum_tasks.status ELSE excluded.status END, updated_at = excluded.updated_at"

      case execute(connection, sql, params) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp update_readiness(connection, tasks, states, now) do
    Enum.reduce_while(tasks, :ok, fn task, :ok ->
      current = Map.get(states, task.id)
      prerequisites_passed? = Enum.all?(task.prerequisites, &(Map.get(states, &1) == "passed"))

      next =
        cond do
          not task.enabled -> "disabled"
          current in ["passed", "in_progress", "needs_review"] -> current
          prerequisites_passed? -> "ready"
          true -> "locked"
        end

      case execute(connection, "UPDATE curriculum_tasks SET status = ?1, updated_at = ?2 WHERE task_id = ?3", [next, now, task.id]) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp finish_attempt_transaction(connection, task, workspace, result) do
    now = result.finished_at

    with {:ok, [[attempt_id]]} <- query(connection, "SELECT id FROM curriculum_attempts WHERE task_id = ?1 AND status = 'running' ORDER BY started_at DESC LIMIT 1", [task.id]),
         {:ok, [[attempt_count]]} <- query(connection, "SELECT attempt_count FROM curriculum_tasks WHERE task_id = ?1", [task.id]) do
      passed? = result.passed
      outcome = if passed?, do: "passed", else: "failed_verification"
      next_status = if passed?, do: "passed", else: failure_status(task, attempt_count)
      feedback = result.feedback || ""
      score = result.score
      diff_summary = workspace_diff(workspace)
      experience_id = "exp-#{attempt_id}"

      with :ok <- execute(connection, "UPDATE curriculum_attempts SET status = ?1, finished_at = ?2, verifier_result_json = ?3 WHERE id = ?4", [outcome, now, Jason.encode!(result), attempt_id]),
           :ok <-
             execute(
               connection,
               "UPDATE curriculum_tasks SET status = ?1, best_score = CASE WHEN best_score IS NULL OR ?2 > best_score THEN ?2 ELSE best_score END, last_error = ?3, completed_at = CASE WHEN ?1 = 'passed' THEN ?4 ELSE completed_at END, updated_at = ?4 WHERE task_id = ?5",
               [next_status, score, if(passed?, do: nil, else: feedback), now, task.id]
             ) do
        execute(
          connection,
          "INSERT INTO curriculum_experiences (id, task_id, attempt_id, title, topic, tags_json, outcome, score, verifier_feedback, diff_summary, created_at) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
          [experience_id, task.id, attempt_id, task.title, task.topic, Jason.encode!(task.tags), outcome, score, feedback, diff_summary, now]
        )
      end
    else
      {:ok, []} -> {:error, {:missing_running_attempt, task.id}}
      error -> error
    end
  end

  defp transaction(connection, function) do
    with :ok <- execute(connection, "BEGIN IMMEDIATE") do
      case function.() do
        :ok = result ->
          commit(connection, result)

        {:ok, _} = result ->
          commit(connection, result)

        {:error, _} = error ->
          execute(connection, "ROLLBACK")
          error
      end
    end
  rescue
    error ->
      execute(connection, "ROLLBACK")
      {:error, error}
  end

  defp commit(connection, result) do
    case execute(connection, "COMMIT") do
      :ok -> result
      {:error, _} = error -> error
    end
  end

  defp execute(connection, statement, params \\ []) do
    case Basic.exec(connection, statement, params) do
      {:ok, _query, _result, _connection} -> :ok
      {:error, reason, _connection} -> {:error, reason}
    end
  end

  defp query(connection, statement, params \\ []) do
    connection
    |> Basic.exec(statement, params)
    |> Basic.rows()
    |> case do
      {:ok, rows, _columns} -> {:ok, rows || []}
      {:error, reason} -> {:error, reason}
    end
  end

  defp map_rows({:ok, rows}, mapper), do: {:ok, Enum.map(rows, mapper)}
  defp map_rows(error, _mapper), do: error

  defp decode_json_list(value) when is_binary(value) do
    case Jason.decode(value) do
      {:ok, list} when is_list(list) -> list
      _ -> []
    end
  end

  defp workspace_diff(workspace) do
    with {status, 0} <- System.cmd("git", ["status", "--short"], cd: workspace, stderr_to_stdout: true),
         {diff, 0} <- System.cmd("git", ["diff", "--", "."], cd: workspace, stderr_to_stdout: true) do
      String.slice("Files changed:\n#{status}\n\n#{diff}", 0, 20_000)
    else
      _ -> "Workspace is not a Git repository; no diff was captured."
    end
  rescue
    _ -> "Unable to capture the workspace diff."
  end

  defp expand_from_workflow(path) do
    if Path.type(path) == :absolute do
      Path.expand(path)
    else
      workflow_dir = SymphonyElixir.Workflow.workflow_file_path() |> Path.dirname()
      Path.expand(path, workflow_dir)
    end
  end
end
