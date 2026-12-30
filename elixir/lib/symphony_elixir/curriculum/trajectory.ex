defmodule SymphonyElixir.Curriculum.Trajectory do
  @moduledoc "Publishes immutable attempt directories and an ordered per-task index."
  require Logger
  alias SymphonyElixir.Curriculum.{FailureClassifier, Snapshot, Store, Task}

  @doc """
  Loads a task's latest archived trajectory, including source files and diagnostics.

  Pass `run_id:` to select a particular run or `root:` to read an offline
  trajectories directory without a running workflow. No database is needed.
  """
  @spec fetch(String.t(), keyword()) :: {:ok, map()} | {:error, term()}
  def fetch(task_id, opts \\ []) do
    root = Keyword.get_lazy(opts, :root, &SymphonyElixir.Curriculum.Adapter.trajectories_path/0)
    __MODULE__.Reader.fetch(root, task_id, Keyword.get(opts, :run_id))
  end

  @spec setup_error(Path.t() | nil, String.t(), term()) :: :ok | {:error, term()}
  def setup_error(nil, _, _), do: :ok

  def setup_error(root, id, reason) do
    with {:ok, ctx} <- Store.attempt_context(id) do
      dir = Path.join(root, ctx.trajectory_id)
      File.mkdir_p!(dir)
      report = %{error: inspect(reason, limit: 50, printable_limit: 4000), finished_at: DateTime.utc_now() |> DateTime.to_iso8601(), code_available: false, task_id: id, run_id: ctx.run_id}
      json(dir, "setup-#{System.system_time(:nanosecond)}.json", Map.merge(report, FailureClassifier.classify(report)))
    end
  rescue
    error -> {:error, Exception.message(error)}
  end

  @spec begin(Path.t() | nil, Task.t(), Path.t()) :: :ok | {:error, term()}
  def begin(nil, _, _), do: :ok

  def begin(root, task, workspace) do
    with {:ok, context} <- Store.attempt_context(task.id) do
      initialize(root, task, workspace, context)
    end
  rescue
    error ->
      reason = {:archive_failed, Exception.message(error)}
      abort(root, task, reason, nil)
      {:error, reason}
  end

  defp initialize(root, task, workspace, context) do
    if Enum.any?([task.fixture, workspace], &List.starts_with?(Path.split(root), Path.split(&1))) do
      raise ArgumentError, "trajectories_path must be outside the fixture and workspace"
    end

    dir = Path.join(root, context.trajectory_id)
    File.mkdir_p!(dir)
    unless File.exists?(Path.join(dir, "task.json")), do: json(dir, "task.json", Map.from_struct(task) |> Map.delete(:fixture))
    publish(dir, "initial", fn tmp -> Snapshot.copy_project(task.fixture, Path.join(tmp, "project")) end)
  end

  @spec recover(Path.t() | nil, Task.t(), Path.t() | nil) :: :ok | {:error, term()}
  def recover(nil, _, _), do: :ok

  def recover(root, task, workspace) do
    with {:ok, ctx} <- Store.attempt_context(task.id), true <- is_binary(ctx.attempt_id), :ok <- abort(root, task, :interrupted, workspace) do
      if ctx.attempt >= task.max_attempts, do: {:error, :attempt_budget_exhausted}, else: :ok
    else
      false -> :ok
      error -> error
    end
  end

  @spec abort(Path.t() | nil, Task.t(), term(), Path.t() | nil) :: :ok | {:error, term()}
  def abort(root, task, reason, workspace) do
    case Store.attempt_context(task.id) do
      {:ok, %{attempt_id: nil}} ->
        :ok

      {:ok, ctx} ->
        report = %{error: inspect(reason, limit: 50, printable_limit: 4000), finished_at: DateTime.utc_now() |> DateTime.to_iso8601()}
        ctx = if ctx.workspace == workspace, do: ctx, else: %{ctx | workspace: nil}
        Store.abort_attempt(task, capture(root, task, ctx, report))

      error ->
        error
    end
  end

  @spec record(Path.t() | nil, Task.t(), map()) :: map()
  def record(root, task, result) do
    {:ok, ctx} = Store.attempt_context(task.id)
    capture(root, task, ctx, result)
  end

  defp capture(nil, _, _, result), do: result

  defp capture(root, task, ctx, result) do
    dir = Path.join(root, ctx.trajectory_id)
    name = attempt_name(ctx.attempt)
    available = is_binary(ctx.workspace) and File.dir?(ctx.workspace)

    metadata =
      ctx
      |> Map.delete(:workspace)
      |> Map.merge(FailureClassifier.classify(result))
      |> Map.merge(%{schema_version: 1, finished_at: result.finished_at, score: result[:score], snapshot: name, code_available: available})

    publish(dir, name, fn tmp ->
      metadata =
        if available do
          initial = Path.join(dir, "initial/project")
          previous = if ctx.attempt == 1, do: initial, else: Path.join([dir, attempt_name(ctx.attempt - 1), "project"])
          capture_project(tmp, ctx.workspace, initial, previous, metadata)
        else
          metadata
        end

      if result[:error], do: json(tmp, "error.json", result), else: json(tmp, "verification.json", result)
      json(tmp, "metadata.json", metadata)
    end)

    index(dir, task, ctx)
    saved = Path.join([dir, name, "metadata.json"]) |> File.read!() |> Jason.decode!()
    Map.put(result, :trajectory, saved)
  rescue
    error ->
      Logger.error("Trajectory capture failed for #{task.id}: #{Exception.message(error)}")
      Map.put(result, :capture_error, Exception.message(error))
  end

  defp capture_project(tmp, workspace, initial, previous, metadata) do
    Snapshot.capture(tmp, workspace, initial, if(File.dir?(previous), do: previous))
    metadata
  rescue
    error ->
      available = File.dir?(Path.join(tmp, "project"))
      File.rm_rf(Path.join(tmp, "b"))
      message = Exception.message(error)
      Logger.warning("Incomplete trajectory for #{metadata.task_id}: #{message}")
      json(tmp, if(available, do: "patch_error.json", else: "snapshot_error.json"), %{error: message})
      Map.merge(metadata, %{code_available: available, capture_error: message})
  end

  defp attempt_name(n), do: "attempt-" <> String.pad_leading(to_string(n), 3, "0")

  defp index(dir, task, ctx) do
    attempts = Path.wildcard(Path.join(dir, "attempt-*/metadata.json")) |> Enum.map(&Jason.decode!(File.read!(&1))) |> Enum.sort_by(& &1["attempt"])
    latest = List.last(attempts)
    outcome = if latest["outcome"] == "passed" or ctx.attempt >= task.max_attempts, do: latest["outcome"]

    manifest =
      Map.take(ctx, [:task_id, :trajectory_id, :run_id])
      |> Map.merge(%{schema_version: 1, total_attempts: length(attempts), max_attempts: task.max_attempts, final_outcome: outcome, attempts: attempts})

    json(dir, "trajectory.json", manifest)
  end

  defp publish(dir, name, write) do
    target = Path.join(dir, name)

    unless File.dir?(target) do
      tmp = Path.join(dir, ".tmp-" <> Base.url_encode64(:crypto.strong_rand_bytes(12)))
      File.mkdir!(tmp)

      try do
        write.(tmp)
        File.rename!(tmp, target)
      after
        File.rm_rf(tmp)
      end
    end

    :ok
  end

  defp json(dir, name, data) do
    dest = Path.join(dir, name)
    File.write!(dest <> ".tmp", Jason.encode!(data, pretty: true) <> "\n")
    File.rename!(dest <> ".tmp", dest)
  end
end
