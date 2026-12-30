defmodule SymphonyElixir.Curriculum.FailureClassifier do
  @moduledoc "Separates failed checks from execution errors for later analysis."

  @spec classify(map()) :: map()
  def classify(%{passed: true}), do: %{outcome: "passed", failure_category: nil, failure_type: nil}

  def classify(%{checks: checks}) do
    check = Enum.find(checks, &(&1.required and not &1.passed))
    {category, type} = check_failure(check)
    %{outcome: "failed_verification", failure_category: category, failure_type: type}
  end

  def classify(%{error: error}) do
    {category, type} = execution_failure(error)
    %{outcome: "agent_error", failure_category: category, failure_type: type}
  end

  defp check_failure(%{timed_out: true}), do: {"resource", "verifier_timeout"}
  defp check_failure(%{exit_code: nil}), do: {"verification", "check_unavailable"}

  defp check_failure(%{output_summary: output, id: id}) when id in ["format", "compile", "test"] do
    if output =~ ~r/SyntaxError|TokenMissingError|MismatchedDelimiterError/, do: {"code", "syntax_error"}, else: check_failure(%{id: id})
  end

  defp check_failure(%{id: "format"}), do: {"code", "formatting_failure"}
  defp check_failure(%{id: "compile"}), do: {"code", "compilation_error"}
  defp check_failure(%{id: "test"}), do: {"code", "test_failure"}
  defp check_failure(_), do: {"verification", "failed_check"}

  defp execution_failure(error) do
    cond do
      error =~ ~r/workspace_setup|workspace_hook|before_run/ -> {"environment", "workspace_error"}
      error =~ ~r/verifier|archive_failed/ -> {"verification", "verification_error"}
      error =~ ~r/rate.limit|usage.limit|too many requests|\b429\b/i -> {"infrastructure", "rate_limit"}
      error =~ ~r/port_exit, 127|enoent|bash_not_found/ -> {"infrastructure", "executable_unavailable"}
      error =~ ~r/network|econnrefused|econnreset|nxdomain/i -> {"infrastructure", "network_error"}
      error =~ ~r/stall|timeout|timed out/i -> {"resource", "timeout"}
      error =~ ~r/cancel|interrupted|shutdown/ -> {"agent", "interrupted"}
      error =~ "turn_failed" -> {"agent", "turn_failed"}
      error =~ ~r/worker_exit|port_exit/ -> {"agent", "crash"}
      true -> {"unknown", "unknown"}
    end
  end
end
