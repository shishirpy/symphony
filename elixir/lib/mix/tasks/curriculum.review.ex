defmodule Mix.Tasks.Curriculum.Review do
  use Mix.Task

  @shortdoc "Print saved solution diffs"
  @requirements ["compile"]

  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run([]), do: SymphonyElixir.Curriculum.Review.review(Path.expand("examples/curriculum"))
end
