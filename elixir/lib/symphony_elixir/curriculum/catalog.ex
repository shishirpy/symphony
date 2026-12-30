defmodule SymphonyElixir.Curriculum.Catalog do
  @moduledoc """
  Loads and validates the version 1 curriculum CSV contract.
  """

  alias NimbleCSV.RFC4180, as: CSV
  alias SymphonyElixir.Curriculum.Task

  @required_headers ~w(version id title instructions topic difficulty fixture verify)
  @id_pattern ~r/^[a-z0-9][a-z0-9_-]{0,63}$/

  @spec load(Path.t()) :: {:ok, [Task.t()]} | {:error, term()}
  def load(path) when is_binary(path) do
    with {:ok, content} <- File.read(path),
         {:ok, rows} <- parse_rows(content),
         {:ok, tasks} <- build_tasks(rows, Path.dirname(path)),
         :ok <- validate_graph(tasks) do
      {:ok, tasks}
    else
      {:error, reason} -> {:error, {:invalid_curriculum, path, reason}}
    end
  end

  defp parse_rows(content) do
    case CSV.parse_string(content, skip_headers: false) do
      [] ->
        {:error, :empty_csv}

      [headers | rows] ->
        normalized_headers = Enum.map(headers, &String.trim/1)
        missing = @required_headers -- normalized_headers

        cond do
          missing != [] -> {:error, {:missing_headers, missing}}
          length(Enum.uniq(normalized_headers)) != length(normalized_headers) -> {:error, :duplicate_headers}
          true -> rows_to_maps(normalized_headers, rows)
        end
    end
  rescue
    error -> {:error, {:csv_parse_failed, Exception.message(error)}}
  end

  defp rows_to_maps(headers, rows) do
    rows
    |> Enum.with_index(2)
    |> Enum.reduce_while({:ok, []}, fn {row, row_number}, {:ok, acc} ->
      if length(row) == length(headers) do
        values = Enum.map(row, &:binary.copy/1)
        {:cont, {:ok, [{row_number, Map.new(Enum.zip(headers, values))} | acc]}}
      else
        {:halt, {:error, {:column_count, row_number, length(headers), length(row)}}}
      end
    end)
    |> case do
      {:ok, mapped} -> {:ok, Enum.reverse(mapped)}
      error -> error
    end
  end

  defp build_tasks(rows, root) do
    rows
    |> Enum.reduce_while({:ok, []}, fn {row_number, row}, {:ok, acc} ->
      case build_task(row, root) do
        {:ok, task} -> {:cont, {:ok, [task | acc]}}
        {:error, reason} -> {:halt, {:error, {:row, row_number, reason}}}
      end
    end)
    |> case do
      {:ok, tasks} -> validate_unique_ids(Enum.reverse(tasks))
      error -> error
    end
  end

  defp build_task(row, root) do
    with {:ok, version} <- positive_integer(row["version"], :version),
         :ok <- supported_version(version),
         {:ok, id} <- valid_id(row["id"]),
         {:ok, title} <- required_string(row["title"], :title),
         {:ok, instructions} <- required_string(row["instructions"], :instructions),
         {:ok, topic} <- required_string(row["topic"], :topic),
         {:ok, difficulty} <- difficulty(row["difficulty"]),
         {:ok, fixture} <- fixture_path(root, row["fixture"]),
         {:ok, verifier} <- required_string(row["verify"], :verify),
         {:ok, max_attempts} <- optional_positive_integer(row["max_attempts"], 3, :max_attempts),
         {:ok, timeout_seconds} <- optional_positive_integer(row["timeout_seconds"], 900, :timeout_seconds),
         {:ok, enabled} <- optional_boolean(row["enabled"], true) do
      {:ok,
       %Task{
         version: version,
         id: id,
         title: title,
         instructions: instructions,
         topic: topic,
         difficulty: difficulty,
         tags: split_list(row["tags"]),
         prerequisites: split_list(row["prerequisites"]),
         fixture: fixture,
         verifier: verifier,
         max_attempts: max_attempts,
         timeout_seconds: timeout_seconds,
         enabled: enabled
       }}
    end
  end

  defp supported_version(1), do: :ok
  defp supported_version(version), do: {:error, {:unsupported_version, version}}

  defp valid_id(value) do
    with {:ok, id} <- required_string(value, :id),
         true <- Regex.match?(@id_pattern, id) do
      {:ok, id}
    else
      false -> {:error, {:invalid_id, value}}
      error -> error
    end
  end

  defp required_string(value, field) when is_binary(value) do
    case String.trim(value) do
      "" -> {:error, {:blank, field}}
      string -> {:ok, string}
    end
  end

  defp required_string(_value, field), do: {:error, {:blank, field}}

  defp difficulty(value) when is_binary(value) do
    case String.downcase(String.trim(value)) do
      "beginner" -> {:ok, :beginner}
      "intermediate" -> {:ok, :intermediate}
      "advanced" -> {:ok, :advanced}
      other -> {:error, {:invalid_difficulty, other}}
    end
  end

  defp positive_integer(value, field) do
    case Integer.parse(to_string(value || "")) do
      {integer, ""} when integer > 0 -> {:ok, integer}
      _ -> {:error, {:invalid_positive_integer, field, value}}
    end
  end

  defp optional_positive_integer(value, default, _field) when value in [nil, ""], do: {:ok, default}
  defp optional_positive_integer(value, _default, field), do: positive_integer(value, field)

  defp optional_boolean(value, default) when value in [nil, ""], do: {:ok, default}

  defp optional_boolean(value, _default) when is_binary(value) do
    case String.downcase(String.trim(value)) do
      "true" -> {:ok, true}
      "false" -> {:ok, false}
      other -> {:error, {:invalid_boolean, other}}
    end
  end

  defp fixture_path(root, value) do
    with {:ok, relative} <- required_string(value, :fixture) do
      expanded_root = Path.expand(root)
      expanded = Path.expand(relative, expanded_root)

      cond do
        not String.starts_with?(expanded <> "/", expanded_root <> "/") ->
          {:error, {:fixture_outside_curriculum_root, relative}}

        not File.dir?(expanded) ->
          {:error, {:missing_fixture, expanded}}

        true ->
          {:ok, expanded}
      end
    end
  end

  defp split_list(nil), do: []

  defp split_list(value) do
    value
    |> String.split(";", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  defp validate_unique_ids(tasks) do
    duplicates =
      tasks
      |> Enum.frequencies_by(& &1.id)
      |> Enum.filter(fn {_id, count} -> count > 1 end)
      |> Enum.map(&elem(&1, 0))

    if duplicates == [], do: {:ok, tasks}, else: {:error, {:duplicate_ids, duplicates}}
  end

  defp validate_graph(tasks) do
    task_by_id = Map.new(tasks, &{&1.id, &1})

    with :ok <- validate_prerequisites(tasks, task_by_id) do
      detect_cycles(tasks, task_by_id)
    end
  end

  defp validate_prerequisites(tasks, task_by_id) do
    unknown =
      for task <- tasks,
          prerequisite <- task.prerequisites,
          not Map.has_key?(task_by_id, prerequisite),
          do: {task.id, prerequisite}

    disabled =
      for task <- tasks,
          prerequisite <- task.prerequisites,
          prerequisite_task = Map.get(task_by_id, prerequisite),
          not is_nil(prerequisite_task) and not prerequisite_task.enabled,
          do: {task.id, prerequisite}

    cond do
      unknown != [] -> {:error, {:unknown_prerequisites, unknown}}
      disabled != [] -> {:error, {:disabled_prerequisites, disabled}}
      true -> :ok
    end
  end

  defp detect_cycles(tasks, task_by_id) do
    Enum.reduce_while(tasks, :ok, fn task, :ok ->
      case visit(task.id, task_by_id, %{}, MapSet.new()) do
        {:ok, _visited} -> {:cont, :ok}
        {:error, cycle} -> {:halt, {:error, {:prerequisite_cycle, cycle}}}
      end
    end)
  end

  @spec visit(String.t(), %{String.t() => Task.t()}, %{String.t() => true}, MapSet.t(String.t())) ::
          {:ok, MapSet.t(String.t())} | {:error, [String.t()]}
  defp visit(id, task_by_id, visiting, visited) do
    cond do
      Map.has_key?(visiting, id) ->
        {:error, Enum.sort(Map.keys(visiting))}

      MapSet.member?(visited, id) ->
        {:ok, visited}

      true ->
        visit_prerequisites(id, task_by_id, visiting, visited)
    end
  end

  defp visit_prerequisites(id, task_by_id, visiting, visited) do
    task = Map.fetch!(task_by_id, id)
    visiting = Map.put(visiting, id, true)

    Enum.reduce_while(task.prerequisites, {:ok, visited}, fn prerequisite, {:ok, acc} ->
      case visit(prerequisite, task_by_id, visiting, acc) do
        {:ok, next} -> {:cont, {:ok, next}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, next} -> {:ok, MapSet.put(next, id)}
      error -> error
    end
  end
end
