defmodule JobTest do
  use ExUnit.Case, async: true

  test "defaults the priority only when it is omitted" do
    assert Job.new(%{id: "job-1"}) == {:ok, %Job{id: "job-1", priority: :normal}}
  end

  test "accepts each supported priority and ignores unrelated keys" do
    for priority <- [:low, :normal, :high] do
      assert Job.new(%{id: "job-1", priority: priority, extra: true}) ==
               {:ok, %Job{id: "job-1", priority: priority}}
    end
  end

  test "rejects missing and invalid identifiers before validating priority" do
    assert Job.new(%{"id" => "job-1"}) == {:error, :invalid_id}

    for id <- ["", nil, 17] do
      assert Job.new(%{id: id, priority: :unknown}) == {:error, :invalid_id}
    end
  end

  test "rejects an explicitly invalid priority" do
    for priority <- [nil, false, :unknown, "high"] do
      assert Job.new(%{id: "job-1", priority: priority}) == {:error, :invalid_priority}
    end
  end
end
