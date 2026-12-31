defmodule JobSourceTest do
  use ExUnit.Case, async: true

  test "the source declares one required callback and the adapter implements the behaviour" do
    assert {:ok, [{{:fetch, 1}, [_spec]}]} = Code.Typespec.fetch_callbacks(JobSource)
    behaviours = MemoryJobSource.__info__(:attributes) |> Keyword.get_values(:behaviour)
    assert [JobSource] in behaviours
  end

  test "returns supplied jobs in input order when available" do
    jobs = [%Job{id: "two"}, %Job{id: "one"}]
    assert MemoryJobSource.fetch(jobs: jobs) == {:ok, jobs}
    assert MemoryJobSource.fetch(jobs: jobs, available: true) == {:ok, jobs}
  end

  test "defaults to an empty collection" do
    assert MemoryJobSource.fetch([]) == {:ok, []}
  end

  test "unavailability takes precedence over supplied jobs" do
    assert MemoryJobSource.fetch(available: false, jobs: [%Job{id: "one"}]) ==
             {:error, :unavailable}
  end
end
