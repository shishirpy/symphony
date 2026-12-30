defmodule Mix.Tasks.Curriculum.Status do
  @moduledoc "Show curriculum progress for the local curriculum example."
  use Mix.Task

  alias SymphonyElixir.Curriculum.Review

  @shortdoc "Show curriculum progress"
  @requirements ["compile"]

  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run([]), do: Review.status(Path.expand("examples/curriculum"))
end
