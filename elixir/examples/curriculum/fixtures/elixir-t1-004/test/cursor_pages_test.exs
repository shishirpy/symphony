defmodule CursorPagesTest do
  use ExUnit.Case, async: true

  test "lazily emits items from every page" do
    parent = self()

    fetch_page = fn
      nil ->
        send(parent, {:fetched, nil})
        {[1, 2], "next"}

      "next" ->
        send(parent, {:fetched, "next"})
        {[3], nil}
    end

    stream = CursorPages.stream(fetch_page)
    refute_received {:fetched, _cursor}

    assert Enum.to_list(stream) == [1, 2, 3]
    assert_received {:fetched, nil}
    assert_received {:fetched, "next"}
  end

  test "stops after an empty final page" do
    assert CursorPages.stream(fn nil -> {[], nil} end) |> Enum.to_list() == []
  end
end
