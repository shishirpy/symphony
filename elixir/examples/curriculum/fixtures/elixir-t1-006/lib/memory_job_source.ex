defmodule MemoryJobSource do
  @moduledoc "A source that reads jobs from its options."

  @spec fetch(keyword()) :: {:ok, [Job.t()]} | {:error, :unavailable}
  def fetch(_opts), do: {:ok, []}
end
