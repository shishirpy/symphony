defmodule Mix.Tasks.Curriculum.Export do
  use Mix.Task

  @shortdoc "Recover missing solution archives"
  @requirements ["compile"]

  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run([]), do: SymphonyElixir.Curriculum.Review.export(Path.expand("examples/curriculum"))
end
