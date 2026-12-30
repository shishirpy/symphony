defmodule SymphonyElixir.Curriculum.Snapshot do
  @moduledoc "Copies source trees and generates applicable binary Git patches without relying on a workspace index."

  @spec capture(Path.t(), Path.t(), Path.t(), Path.t() | nil) :: :ok
  def capture(tmp, workspace, baseline, previous) do
    copy_project(workspace, Path.join(tmp, "b"))

    try do
      patch(tmp, baseline, "changes.diff")
      if previous, do: patch(tmp, previous, "incremental.diff")
      :ok
    after
      File.rm_rf(Path.join(tmp, "a"))
      File.rename!(Path.join(tmp, "b"), Path.join(tmp, "project"))
    end
  end

  defp patch(tmp, source, name) do
    copy_project(source, Path.join(tmp, "a"))
    {diff, code} = System.cmd("git", ~w(diff --no-index --no-prefix --binary a b), cd: tmp)
    unless code in [0, 1], do: raise("git diff failed with status #{code}")
    File.rm_rf!(Path.join(tmp, "a"))
    File.write!(Path.join(tmp, name), diff)
  end

  @spec copy_project(Path.t(), Path.t()) :: :ok
  def copy_project(source, target) do
    File.mkdir!(target)

    for name <- File.ls!(source), name not in ~w(.git _build deps .elixir_ls) do
      from = Path.join(source, name)
      to = Path.join(target, name)
      if File.lstat!(from).type == :directory, do: copy_project(from, to), else: File.cp_r!(from, to)
    end

    :ok
  end
end
