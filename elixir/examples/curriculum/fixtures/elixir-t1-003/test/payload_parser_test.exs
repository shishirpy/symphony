defmodule PayloadParserTest do
  use ExUnit.Case, async: true

  test "parses a valid payload" do
    assert PayloadParser.parse(%{"name" => "jobs", "count" => "3"}) ==
             {:ok, %{name: "jobs", count: 3}}
  end

  test "rejects invalid payload shapes" do
    assert PayloadParser.parse(nil) == {:error, :invalid_payload}
    assert PayloadParser.parse([]) == {:error, :invalid_payload}
  end

  test "rejects blank or missing names" do
    assert PayloadParser.parse(%{"name" => "", "count" => "1"}) == {:error, :invalid_name}
    assert PayloadParser.parse(%{"count" => "1"}) == {:error, :invalid_name}
  end

  test "rejects non-positive and malformed counts" do
    assert PayloadParser.parse(%{"name" => "jobs", "count" => "0"}) == {:error, :invalid_count}
    assert PayloadParser.parse(%{"name" => "jobs", "count" => "many"}) == {:error, :invalid_count}
  end
end
