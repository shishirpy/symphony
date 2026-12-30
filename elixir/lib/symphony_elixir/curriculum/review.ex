defmodule SymphonyElixir.Curriculum.Review do
  @moduledoc "Archives verified workspaces and reads curriculum results without starting the orchestrator."

  alias Exqlite.Sqlite3
  alias SymphonyElixir.Curriculum.{Catalog, Task, Verifier}

  @spec archive(Path.t() | nil, Task.t(), Path.t(), Verifier.result()) :: :ok | {:error, term()}
  def archive(nil, _, _, _), do: :ok

  def archive(solutions, task, workspace, result) do
    if Enum.any?([task.fixture, workspace], &List.starts_with?(Path.split(solutions), Path.split(&1))) do
      raise ArgumentError, "solutions_path must be outside the fixture and workspace"
    end

    save(solutions, task, result.finished_at, result, fn tmp ->
      copy_project(task.fixture, Path.join(tmp, "a"))
      copy_project(workspace, Path.join(tmp, "b"))
      {diff, code} = System.cmd("git", ~w(diff --no-index --no-prefix --binary a b), cd: tmp)
      unless code in [0, 1], do: raise("git diff failed with status #{code}")
      File.rm_rf!(Path.join(tmp, "a"))
      File.rename!(Path.join(tmp, "b"), Path.join(tmp, "project"))
      File.write!(Path.join(tmp, "changes.diff"), diff)
    end)
  rescue
    error -> {:error, {:archive_failed, Exception.message(error)}}
  end

  defp save(solutions, task, timestamp, result, build) do
    {:ok, _, _} = DateTime.from_iso8601(timestamp)
    parent = Path.join(solutions, task.id)
    destination = Path.join(parent, String.replace(timestamp, ":", "-"))

    unless File.regular?(Path.join(destination, "verification.json")) do
      tmp = Path.join(parent, ".tmp-" <> Base.url_encode64(:crypto.strong_rand_bytes(12)))
      File.mkdir_p!(parent)
      File.mkdir!(tmp)

      try do
        build.(tmp)
        File.write!(Path.join(tmp, "verification.json"), Jason.encode!(result, pretty: true) <> "\n")
        File.rename!(tmp, destination)
      after
        File.rm_rf(tmp)
      end
    end

    :ok
  end

  defp copy_project(source, target) do
    File.mkdir!(target)

    for name <- File.ls!(source), name not in ~w(.git _build deps .elixir_ls) do
      from = Path.join(source, name)
      to = Path.join(target, name)
      if File.lstat!(from).type == :directory, do: copy_project(from, to), else: File.cp_r!(from, to)
    end
  end

  @spec review(Path.t()) :: :ok
  def review(root) do
    reports = Path.wildcard(Path.join(root, "solutions/*/*/verification.json"))
    if reports == [], do: IO.puts("No saved solutions. Try make curriculum-export.")

    Enum.each(reports, fn report ->
      dir = Path.dirname(report)
      result = Jason.decode!(File.read!(report))
      IO.puts("#{dir} #{result["feedback"]}")
      IO.puts(File.read!(Path.join(dir, "changes.diff")))
    end)
  end

  @spec reset(Path.t()) :: :ok
  def reset(root) do
    state = Path.join(root, ".symphony")

    if File.exists?(state) do
      backup = state <> "-backup-#{System.system_time(:nanosecond)}"
      File.rename!(state, backup)
      IO.puts("Previous state saved in #{backup}")
    end

    :ok
  end

  @spec status(Path.t()) :: :ok
  def status(root) do
    sql = "SELECT task_id,status,attempt_count,max_attempts,best_score,last_error FROM curriculum_tasks ORDER BY task_id"
    IO.puts("Task\tState\tAttempts\tBest score\tLast error")

    Enum.each(rows(root, sql), fn [task, state, count, limit, score, error] ->
      IO.puts("#{task}\t#{state}\t#{count}/#{limit}\t#{score}\t#{error}")
    end)
  end

  @spec export(Path.t()) :: :ok
  def export(root) do
    sql = """
    SELECT a.task_id, a.finished_at, a.verifier_result_json, e.diff_summary
    FROM curriculum_attempts a JOIN curriculum_experiences e ON e.attempt_id=a.id
    """

    {:ok, tasks} = Catalog.load(Path.join(root, "curriculum.csv"))
    catalog = Map.new(tasks, &{&1.id, &1})

    Enum.each(rows(root, sql), fn [id, finished, json, summary] ->
      task = Map.fetch!(catalog, id)

      save(Path.join(root, "solutions"), task, finished, Jason.decode!(json), fn tmp ->
        reconstruct(tmp, task, summary)
        IO.puts("Recovered #{id} at #{finished}")
      end)
    end)
  end

  defp reconstruct(tmp, task, summary) do
    if String.length(summary) >= 20_000, do: raise("Possibly truncated diff for #{task.id}")

    start =
      case :binary.match(summary, "diff --git ") do
        :nomatch -> raise "No recoverable Git patch for #{task.id}"
        {offset, _} -> offset
      end

    patch = Path.join(tmp, "changes.diff")
    File.write!(patch, binary_part(summary, start, byte_size(summary) - start))
    project = Path.join(tmp, "project")
    copy_project(task.fixture, project)
    # Prevent Git from silently skipping paths inside the outer checkout.
    opts = [cd: project, env: [{"GIT_CEILING_DIRECTORIES", tmp}], stderr_to_stdout: true]
    {output, code} = System.cmd("git", ["apply", "--no-index", patch], opts)
    if code != 0, do: raise("Cannot recover #{task.id}: #{output}")
    File.write!(Path.join(tmp, "RECONSTRUCTED.txt"), "Recovered from current fixture and SQLite diff. Staged or untracked changes may be missing.\n")
  end

  defp rows(root, sql) do
    db = Path.join(root, ".symphony/curriculum.db")

    if File.regular?(db) do
      {:ok, conn} = Sqlite3.open(db, mode: :readonly)

      try do
        {:ok, statement} = Sqlite3.prepare(conn, sql)

        try do
          {:ok, rows} = Sqlite3.fetch_all(conn, statement)
          rows
        after
          Sqlite3.release(conn, statement)
        end
      after
        Sqlite3.close(conn)
      end
    else
      IO.puts("No curriculum runs yet.")
      []
    end
  end
end
