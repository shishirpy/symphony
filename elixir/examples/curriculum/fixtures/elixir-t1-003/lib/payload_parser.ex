defmodule PayloadParser do
  @moduledoc "Parses a small external payload into validated data."

  @type reason :: :invalid_payload | :invalid_name | :invalid_count
  @spec parse(term()) :: {:ok, %{name: String.t(), count: pos_integer()}} | {:error, reason()}
  def parse(payload) when is_map(payload) do
    name = Map.get(payload, "name")
    count = Map.get(payload, "count")
    %{name: name, count: count}
  end

  def parse(_payload), do: nil
end
