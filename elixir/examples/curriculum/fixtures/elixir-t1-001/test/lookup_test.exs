defmodule LookupTest do
  use ExUnit.Case, async: true

  test "returns values for string and atom keys" do
    assert Lookup.fetch(%{"name" => "Ada"}, "name") == {:ok, "Ada"}
    assert Lookup.fetch(%{name: "Ada"}, :name) == {:ok, "Ada"}
  end

  test "rejects nil and empty keys" do
    assert Lookup.fetch(%{}, nil) == {:error, :invalid_key}
    assert Lookup.fetch(%{}, "") == {:error, :invalid_key}
  end

  test "reports a missing valid key" do
    assert Lookup.fetch(%{}, :name) == {:error, :not_found}
  end
end
