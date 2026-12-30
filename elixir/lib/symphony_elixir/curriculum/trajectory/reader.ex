defmodule SymphonyElixir.Curriculum.Trajectory.Reader do
  @moduledoc false

  @spec fetch(Path.t() | nil, String.t(), String.t() | nil) :: {:ok, map()} | {:error, term()}
  def fetch(nil, _, _), do: {:error, :trajectories_disabled}

  def fetch(root, task, run) do
    cond do
      not (is_binary(task) and task =~ ~r/\A[a-z0-9][a-z0-9_-]{0,63}\z/) -> {:error, :invalid_task_id}
      run != nil and not valid_run?(run) -> {:error, :invalid_run_id}
      true -> select(root, task, run)
    end
  rescue
    e in File.Error -> {:error, {:archive_io, e.reason}}
    _ in [Jason.DecodeError, KeyError, ArgumentError, MatchError] -> {:error, :invalid_archive}
  end

  defp valid_run?(run), do: is_binary(run) and run =~ ~r/\A[0-9a-f]{32}\z/

  defp select(root, task, run) do
    runs = if run, do: [run], else: Enum.filter(entries(root), &valid_run?/1)

    # Run IDs are random. Compare recorded timestamps, not directory names or copy times.
    candidates =
      for id <- runs,
          directory?(Path.join(root, id)),
          dir = Path.join([root, id, task]),
          directory?(dir) do
        manifest = json(dir, "trajectory.json")
        setup = entries(dir) |> Enum.filter(&Regex.match?(~r/^setup-\d+\.json$/, &1)) |> Enum.sort() |> Enum.map(&json(dir, &1))
        attempts = ordered_attempts(manifest, id, task)
        latest = (attempts ++ setup) |> Enum.map(&timestamp/1) |> Enum.max(fn -> 0 end)
        {latest, id, dir, manifest, attempts, setup}
      end

    case Enum.max(candidates, fn -> nil end) do
      nil ->
        {:error, :trajectory_not_found}

      {_, id, dir, manifest, attempts, setup} ->
        {successes, failures} = attempts |> Enum.map(&attempt(dir, &1)) |> Enum.split_with(&(&1.metadata["outcome"] == "passed"))

        {:ok,
         %{
           task_id: task,
           run_id: id,
           trajectory_id: "#{id}/#{task}",
           task: json(dir, "task.json"),
           initial_files: files(dir, "initial"),
           manifest: manifest,
           setup_errors: setup,
           failed_attempts: failures,
           successful_attempt: List.last(successes)
         }}
    end
  end

  defp ordered_attempts(nil, _, _), do: []

  defp ordered_attempts(%{"run_id" => id, "task_id" => task, "attempts" => attempts}, id, task) when is_list(attempts) do
    Enum.sort_by(attempts, fn
      %{"attempt" => n, "outcome" => outcome} when is_integer(n) and n > 0 and outcome in ["passed", "failed_verification", "agent_error"] -> n
      _ -> raise ArgumentError, "invalid attempt"
    end)
  end

  defp ordered_attempts(_, _, _), do: raise(ArgumentError, "invalid trajectory manifest")

  defp timestamp(%{"finished_at" => value}) when is_binary(value) do
    {:ok, time, _} = DateTime.from_iso8601(value)
    DateTime.to_unix(time, :microsecond)
  end

  defp timestamp(_), do: raise(ArgumentError, "invalid timestamp")

  defp attempt(dir, %{"attempt" => n} = metadata) when is_integer(n) and n > 0 do
    # Never use archive-provided paths to locate files.
    name = "attempt-" <> String.pad_leading(to_string(n), 3, "0")
    path = Path.join(dir, name)
    true = directory?(path)

    %{
      metadata: metadata,
      files: files(dir, name),
      changes_diff: read(path, "changes.diff"),
      incremental_diff: read(path, "incremental.diff"),
      verification: json(path, "verification.json"),
      error: json(path, "error.json"),
      patch_error: json(path, "patch_error.json"),
      snapshot_error: json(path, "snapshot_error.json")
    }
  end

  defp files(dir, name) do
    parent = Path.join(dir, name)
    project = Path.join(parent, "project")
    if directory?(parent) and directory?(project), do: collect(project, "", %{})
  end

  defp collect(dir, prefix, files) do
    Enum.reduce(File.ls!(dir), files, fn name, acc ->
      path = Path.join(dir, name)
      relative = Path.join(prefix, name)

      case File.lstat!(path).type do
        :regular -> Map.put(acc, relative, content(File.read!(path)))
        :directory -> collect(path, relative, acc)
        _ -> acc
      end
    end)
  end

  defp entries(dir) do
    case File.ls(dir) do
      {:ok, names} -> names
      {:error, :enoent} -> []
      {:error, reason} -> raise File.Error, reason: reason, action: "list", path: dir
    end
  end

  defp directory?(path), do: match?({:ok, %{type: :directory}}, File.lstat(path))

  defp json(dir, name) do
    case read(dir, name) do
      nil ->
        nil

      data when is_binary(data) ->
        record = Jason.decode!(data)
        true = is_map(record)
        record

      _ ->
        raise ArgumentError, "invalid JSON encoding"
    end
  end

  defp read(dir, name) do
    path = Path.join(dir, name)

    case File.lstat(path) do
      {:ok, %{type: :regular}} -> File.read!(path) |> content()
      {:error, :enoent} -> nil
      _ -> raise ArgumentError, "invalid archive file"
    end
  end

  defp content(bytes) do
    if String.valid?(bytes), do: bytes, else: %{encoding: "base64", data: Base.encode64(bytes)}
  end
end
