defmodule MyEnumTest do
  use ExUnit.Case, async: true

  test "maps an empty list" do
    assert MyEnum.map([], &(&1 * 2)) == []
  end

  test "maps every element while preserving order" do
    assert MyEnum.map([1, 2, 3], &(&1 * 2)) == [2, 4, 6]
    assert MyEnum.map([:a, :b], &Atom.to_string/1) == ["a", "b"]
  end

  test "uses the exercise's recursive implementation" do
    source = File.read!("lib/my_enum.ex")
    refute source =~ "Enum.map"
    refute source =~ "for "
  end
end
