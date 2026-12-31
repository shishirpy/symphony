defmodule JobReportTest do
  use ExUnit.Case, async: true

  test "counts completed jobs and orders by descending count before owner name" do
    jobs = [
      %Job{owner: "amy", status: :completed},
      %Job{owner: "zoe", status: :completed},
      %Job{owner: "ben", status: :completed},
      %Job{owner: "zoe", status: :failed},
      %Job{owner: "zoe", status: :completed},
      %Job{owner: "amy", status: :queued},
      %Job{owner: "cal", status: :running}
    ]

    expected = [%{owner: "zoe", count: 2}, %{owner: "amy", count: 1}, %{owner: "ben", count: 1}]
    assert JobReport.summarize(jobs) == expected
    assert JobReport.summarize(Enum.reverse(jobs)) == expected
  end

  test "returns an empty report without completed jobs" do
    assert JobReport.summarize([]) == []
    assert JobReport.summarize([%Job{owner: "amy", status: :failed}]) == []
  end
end
