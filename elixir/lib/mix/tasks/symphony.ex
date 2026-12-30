defmodule Mix.Tasks.Symphony do
  @moduledoc """
  Runs Symphony from a source checkout with native dependencies available.

      mix symphony --i-understand-that-this-will-be-running-without-the-usual-guardrails WORKFLOW.md

  """

  use Mix.Task

  @shortdoc "Runs Symphony from a source checkout"
  @requirements ["compile"]

  @impl Mix.Task
  @spec run([String.t()]) :: no_return()
  def run(args) do
    SymphonyElixir.CLI.main(args)
  end
end
