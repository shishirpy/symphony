defmodule Mix.Tasks.Curriculum.Review do
  @moduledoc "Print saved solution diffs for the local curriculum example."
  use Mix.Task

  alias SymphonyElixir.Curriculum.Review

  @shortdoc "Print saved solution diffs"
  @requirements ["compile"]

  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run([]), do: Review.review(Path.expand("examples/curriculum"))
end
