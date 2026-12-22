defmodule SymphonyElixir.Curriculum.Verifier do
  @moduledoc """
  Runs named verifier profiles without evaluating curriculum-provided shell strings.
  """

  @type result :: %{
          schema_version: 1,
          task_id: String.t(),
          passed: boolean(),
          score: float(),
          checks: [map()],
          feedback: String.t(),
          finished_at: String.t()
        }

  @spec validate_profiles(Path.t()) :: :ok | {:error, term()}
  def validate_profiles(path) do
    with {:ok, _profiles} <- load_profiles(path), do: :ok
  end

  @spec validate_profile(Path.t(), String.t()) :: :ok | {:error, term()}
  def validate_profile(path, profile_name) do
    with {:ok, profiles} <- load_profiles(path),
         {:ok, profile} <- fetch_profile(profiles, profile_name),
         {:ok, _checks} <- validate_checks(profile["checks"]) do
      :ok
    end
  end

  @spec run(String.t(), String.t(), Path.t(), Path.t(), pos_integer()) ::
          {:ok, result()} | {:error, term()}
  def run(task_id, profile_name, profiles_path, workspace, task_timeout_seconds) do
    with {:ok, profiles} <- load_profiles(profiles_path),
         {:ok, profile} <- fetch_profile(profiles, profile_name),
         {:ok, checks} <- validate_checks(profile["checks"]),
         timeout_seconds <- profile["timeout_seconds"] || task_timeout_seconds,
         {:ok, timeout_ms} <- positive_timeout(timeout_seconds),
         results <- Enum.map(checks, &run_check(&1, workspace, timeout_ms)) do
      required_passed? = Enum.all?(results, &(!&1.required or &1.passed))
      score = score(results)
      feedback = feedback(results)

      {:ok,
       %{
         schema_version: 1,
         task_id: task_id,
         passed: required_passed?,
         score: score,
         checks: results,
         feedback: feedback,
         finished_at: DateTime.utc_now() |> DateTime.to_iso8601()
       }}
    end
  end

  defp load_profiles(path) do
    with {:ok, config} <- YamlElixir.read_from_file(path),
         1 <- config["version"],
         profiles when is_map(profiles) <- config["profiles"] do
      {:ok, profiles}
    else
      {:error, reason} -> {:error, {:verifier_profiles_unreadable, path, reason}}
      version when is_integer(version) -> {:error, {:unsupported_verifier_version, version}}
      _ -> {:error, {:invalid_verifier_profiles, path}}
    end
  end

  defp fetch_profile(profiles, name) do
    case Map.fetch(profiles, name) do
      {:ok, profile} when is_map(profile) -> {:ok, profile}
      _ -> {:error, {:unknown_verifier_profile, name}}
    end
  end

  defp validate_checks(checks) when is_list(checks) and checks != [] do
    if Enum.all?(checks, &valid_check?/1), do: {:ok, checks}, else: {:error, :invalid_verifier_check}
  end

  defp validate_checks(_checks), do: {:error, :missing_verifier_checks}

  defp valid_check?(%{"id" => id, "command" => [executable | args]}) do
    present_string?(id) and present_string?(executable) and Enum.all?(args, &is_binary/1)
  end

  defp valid_check?(_check), do: false

  defp positive_timeout(value) when is_integer(value) and value > 0, do: {:ok, value * 1_000}
  defp positive_timeout(value), do: {:error, {:invalid_verifier_timeout, value}}

  defp run_check(check, workspace, timeout_ms) do
    [executable | arguments] = check["command"]
    required = Map.get(check, "required", true)
    started = System.monotonic_time(:millisecond)

    task =
      Task.async(fn ->
        System.cmd(executable, arguments, cd: workspace, stderr_to_stdout: true)
      end)

    {exit_code, output, timed_out?} =
      case Task.yield(task, timeout_ms) do
        {:ok, {output, exit_code}} ->
          {exit_code, output, false}

        nil ->
          Task.shutdown(task, :brutal_kill)
          {nil, "Verifier check timed out.", true}
      end

    %{
      id: check["id"],
      passed: exit_code == 0,
      required: required,
      exit_code: exit_code,
      duration_ms: System.monotonic_time(:millisecond) - started,
      timed_out: timed_out?,
      output_summary: summarize(output)
    }
  rescue
    error ->
      %{
        id: check["id"],
        passed: false,
        required: Map.get(check, "required", true),
        exit_code: nil,
        duration_ms: 0,
        timed_out: false,
        output_summary: "Unable to run verifier: #{Exception.message(error)}"
      }
  end

  defp score([]), do: 0.0
  defp score(results), do: Enum.count(results, & &1.passed) / length(results)

  defp feedback(results) do
    failures = Enum.reject(results, & &1.passed)

    if failures == [] do
      "All verifier checks passed."
    else
      Enum.map_join(failures, "\n", &"#{&1.id}: #{&1.output_summary}")
    end
  end

  defp summarize(output) when is_binary(output) do
    output
    |> String.replace(~r/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/u, "")
    |> String.trim()
    |> String.slice(0, 4_000)
  end

  defp present_string?(value), do: is_binary(value) and String.trim(value) != ""
end
