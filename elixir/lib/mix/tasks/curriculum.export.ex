defmodule Mix.Tasks.Curriculum.Export do
  @moduledoc "Recover missing solution archives for the local curriculum example."
  use Mix.Task

  alias SymphonyElixir.Curriculum.Review

  @shortdoc "Recover missing solution archives"
  @requirements ["compile"]

  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run([]), do: Review.export(Path.expand("examples/curriculum"))
end
