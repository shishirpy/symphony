defmodule Lookup do
  @moduledoc "Boundary-safe map lookup."

  @spec fetch(map(), term()) :: {:ok, term()} | {:error, :invalid_key | :not_found}
  def fetch(values, key) when is_map(values) and is_binary(key) and key != "" do
    Map.fetch(values, key)
  end
end
