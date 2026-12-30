defmodule Mix.Tasks.Curriculum.Status do
  use Mix.Task

  @shortdoc "Show curriculum progress"
  @requirements ["compile"]

  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run([]), do: SymphonyElixir.Curriculum.Review.status(Path.expand("examples/curriculum"))
end
