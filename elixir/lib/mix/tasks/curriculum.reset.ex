defmodule Mix.Tasks.Curriculum.Reset do
  use Mix.Task

  @shortdoc "Back up curriculum state for a fresh run"
  @requirements ["compile"]

  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run([]), do: SymphonyElixir.Curriculum.Review.reset(Path.expand("examples/curriculum"))
end
