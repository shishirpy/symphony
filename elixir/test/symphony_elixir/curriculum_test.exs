defmodule SymphonyElixir.CurriculumTest do
  use SymphonyElixir.TestSupport

  alias SymphonyElixir.Curriculum.{Adapter, Catalog, Store, Verifier}

  test "checked-in tier-one curriculum is a runnable prerequisite chain" do
    example_root = Path.expand("../../examples/curriculum", __DIR__)
    curriculum_path = Path.join(example_root, "curriculum.csv")
    verifier_path = Path.join(example_root, "verifiers.yml")

    assert {:ok, tasks} = Catalog.load(curriculum_path)

    ids =
      ~w(elixir-t1-001 elixir-t1-002 elixir-t1-003 elixir-t1-004 elixir-t1-005 elixir-t1-006 elixir-t1-007)

    assert Enum.map(tasks, & &1.id) == ids
    assert Enum.all?(tasks, &(&1.difficulty == :beginner))
    assert Enum.all?(tasks, & &1.enabled)
    assert Enum.all?(tasks, &File.regular?(Path.join(&1.fixture, "mix.exs")))
    assert Enum.all?(tasks, &(&1.verifier == "elixir_basic"))

    assert Enum.map(tasks, & &1.prerequisites) == [[] | Enum.map(Enum.drop(ids, -1), &[&1])]

    assert :ok = Verifier.validate_profile(verifier_path, "elixir_basic")
    {:ok, profiles} = YamlElixir.read_from_file(verifier_path)
    checks = profiles["profiles"]["elixir_basic"]["checks"]
    assert Enum.all?(checks, & &1["required"])

    assert Enum.map(checks, & &1["command"]) == [
             ~w(mix format --check-formatted),
             ~w(mix compile --warnings-as-errors --force),
             ~w(mix credo --strict),
             ~w(mix test),
             ~w(mix dialyzer --format short)
           ]
  end

  test "existing tier-one progress unlocks the first new exercise" do
    root = Path.dirname(Workflow.workflow_file_path())
    example_root = Path.expand("../../examples/curriculum", __DIR__)
    curriculum_path = Path.join(example_root, "curriculum.csv")

    write_workflow_file!(Workflow.workflow_file_path(),
      tracker_kind: "curriculum",
      tracker_provider: %{
        curriculum_path: curriculum_path,
        verifier_path: Path.join(example_root, "verifiers.yml"),
        state_path: ".symphony/curriculum.db"
      },
      tracker_active_states: ["ready", "in_progress"],
      tracker_terminal_states: ["passed", "needs_review", "disabled"],
      workspace_root: Path.join(root, "workspaces")
    )

    assert {:ok, tasks} = Catalog.load(curriculum_path)
    original_tasks = Enum.take(tasks, 4)
    assert :ok = Store.sync_tasks(original_tasks)

    for task <- original_tasks do
      assert {:ok, _attempt_id} = Store.start_attempt(task, root)

      assert :ok =
               Store.finish_attempt(task, root, %{
                 finished_at: DateTime.utc_now() |> DateTime.to_iso8601(),
                 passed: true,
                 score: 1.0,
                 feedback: nil
               })
    end

    assert {:ok, [%{id: "elixir-t1-005", dispatchable: true}]} =
             Adapter.fetch_issues_by_states(["ready"])

    assert {:ok, locked} = Adapter.fetch_issues_by_states(["locked"])
    assert Enum.map(locked, & &1.id) == ["elixir-t1-006", "elixir-t1-007"]
  end

  test "curriculum adapter unlocks prerequisites and recalls verified successful experience" do
    root = Path.dirname(Workflow.workflow_file_path())
    curriculum_dir = Path.join(root, "curriculum")
    fixture_one = Path.join([curriculum_dir, "fixtures", "elixir-001"])
    fixture_two = Path.join([curriculum_dir, "fixtures", "elixir-002"])
    curriculum_path = Path.join(curriculum_dir, "curriculum.csv")
    verifier_path = Path.join(curriculum_dir, "verifiers.yml")
    state_path = Path.join(root, ".symphony/curriculum.db")
    workspace_root = Path.join(root, "workspaces")

    File.mkdir_p!(fixture_one)
    File.mkdir_p!(fixture_two)
    File.write!(Path.join(fixture_one, "starter.txt"), "first")
    File.write!(Path.join(fixture_two, "starter.txt"), "second")

    File.write!(
      curriculum_path,
      """
      version,id,title,instructions,topic,difficulty,tags,prerequisites,fixture,verify,max_attempts,timeout_seconds,enabled
      1,elixir-001,First task,Create solution.txt,otp,beginner,genserver,,fixtures/elixir-001,solution_exists,2,30,true
      1,elixir-002,Second task,Use prior experience,otp,intermediate,genserver,elixir-001,fixtures/elixir-002,solution_exists,2,30,true
      """
    )

    File.write!(
      verifier_path,
      """
      version: 1
      profiles:
        solution_exists:
          timeout_seconds: 10
          checks:
            - id: solution
              command: ["sh", "-c", "test -f solution.txt"]
              required: true
      """
    )

    write_workflow_file!(Workflow.workflow_file_path(),
      tracker_kind: "curriculum",
      tracker_provider: %{
        curriculum_path: "curriculum/curriculum.csv",
        verifier_path: "curriculum/verifiers.yml",
        solutions_path: "solutions",
        state_path: ".symphony/curriculum.db"
      },
      tracker_active_states: ["ready", "in_progress"],
      tracker_terminal_states: ["passed", "needs_review", "disabled"],
      workspace_root: workspace_root
    )

    assert :ok = Config.validate!()
    assert {:ok, [first]} = Adapter.fetch_issues_by_states(["ready"])
    assert first.id == "elixir-001"
    assert first.dispatchable

    assert {:ok, []} = Adapter.fetch_issues_by_ids(["missing"])
    assert {:ok, [second_locked]} = Adapter.fetch_issues_by_ids(["elixir-002"])
    assert second_locked.state == "locked"
    refute second_locked.dispatchable

    assert {:ok, workspace} = Workspace.create_for_issue(first)
    assert File.read!(Path.join(workspace, "starter.txt")) == "first"
    assert :ok = Adapter.start_attempt(first, workspace)
    File.write!(Path.join(workspace, "solution.txt"), "done")
    assert :ok = Adapter.finish_attempt(first, workspace, :completed)

    assert [saved] = Path.wildcard(Path.join(root, "solutions/elixir-001/*/project/solution.txt"))
    assert File.read!(saved) == "done"

    assert {:ok, [passed]} = Adapter.fetch_issues_by_states(["passed"])
    assert passed.id == "elixir-001"
    assert {:ok, [second]} = Adapter.fetch_issues_by_states(["ready"])
    assert second.id == "elixir-002"
    assert second.dispatchable
    assert Adapter.prompt_context(second) =~ "First task"

    assert {:ok, second_workspace} = Workspace.create_for_issue(second)
    assert :ok = Adapter.start_attempt(second, second_workspace)
    assert :ok = Adapter.finish_attempt(second, second_workspace, :completed)

    assert [report] = Path.wildcard(Path.join(root, "solutions/elixir-002/*/verification.json"))
    assert %{"passed" => false} = Jason.decode!(File.read!(report))

    assert {:ok, [retryable]} = Adapter.fetch_issues_by_states(["ready"])
    assert retryable.id == "elixir-002"
    assert Adapter.prompt_context(retryable) =~ "Previous attempt on this task"
    assert Adapter.prompt_context(retryable) =~ "solution"
    assert File.exists?(state_path)
  end

  test "catalog rejects unknown prerequisites and fixture escapes" do
    root = Path.dirname(Workflow.workflow_file_path())
    fixture = Path.join(root, "fixture")
    File.mkdir_p!(fixture)
    path = Path.join(root, "bad.csv")

    File.write!(
      path,
      """
      version,id,title,instructions,topic,difficulty,tags,prerequisites,fixture,verify,max_attempts,timeout_seconds,enabled
      1,elixir-001,Task,Do it,language,beginner,,missing,fixture,basic,1,30,true
      """
    )

    assert {:error, {:invalid_curriculum, ^path, {:unknown_prerequisites, [{"elixir-001", "missing"}]}}} =
             Catalog.load(path)

    File.write!(
      path,
      """
      version,id,title,instructions,topic,difficulty,tags,prerequisites,fixture,verify,max_attempts,timeout_seconds,enabled
      1,elixir-001,Task,Do it,language,beginner,,,../outside,basic,1,30,true
      """
    )

    assert {:error, {:invalid_curriculum, ^path, {:row, 2, {:fixture_outside_curriculum_root, "../outside"}}}} =
             Catalog.load(path)
  end

  test "catalog reports a cycle in the active prerequisite path" do
    root = Path.dirname(Workflow.workflow_file_path())
    path = Path.join(root, "cycle.csv")
    File.mkdir_p!(Path.join(root, "fixture"))

    File.write!(path, """
    version,id,title,instructions,topic,difficulty,prerequisites,fixture,verify
    1,b,Second,Fix,language,beginner,a,fixture,basic
    1,a,First,Fix,language,beginner,b,fixture,basic
    """)

    assert {:error, {:invalid_curriculum, ^path, {:prerequisite_cycle, ["a", "b"]}}} = Catalog.load(path)
  end

  test "verifier treats required failures as task failures" do
    root = Path.dirname(Workflow.workflow_file_path())
    profile_path = Path.join(root, "verifiers.yml")

    File.write!(
      profile_path,
      """
      version: 1
      profiles:
        fail:
          checks:
            - id: failing
              command: ["sh", "-c", "printf failure; exit 1"]
              required: true
      """
    )

    assert {:ok, result} = Verifier.run("task", "fail", profile_path, root, 30)
    refute result.passed
    assert result.score == 0.0
    assert result.feedback =~ "failure"
  end
end
