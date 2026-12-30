defmodule Mix.Tasks.Curriculum.Reset do
  @moduledoc "Back up curriculum state for a fresh run for the local curriculum example."
  use Mix.Task

  alias SymphonyElixir.Curriculum.Review

  @shortdoc "Back up curriculum state for a fresh run"
  @requirements ["compile"]

  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run([]), do: Review.reset(Path.expand("examples/curriculum"))
end
