defmodule SymphonyElixir.CurriculumTrajectoryTest do
  use SymphonyElixir.TestSupport
  alias SymphonyElixir.Curriculum.{Adapter, FailureClassifier, Review, Store, Trajectory}

  setup do
    root = Path.dirname(Workflow.workflow_file_path())
    File.mkdir_p!(Path.join(root, "fixture"))
    File.write!(Path.join(root, "fixture/file"), "original\n")

    File.write!(Path.join(root, "curriculum.csv"), """
    version,id,title,instructions,topic,difficulty,fixture,verify,max_attempts
    1,example,Example,Fix file,language,beginner,fixture,basic,3
    """)

    File.write!(Path.join(root, "verifiers.yml"), """
    version: 1
    profiles:
      basic:
        checks:
          - id: test
            command: ["grep", "-q", "correct", "file"]
            required: true
    """)

    write_workflow_file!(Workflow.workflow_file_path(),
      tracker_kind: "curriculum",
      codex_command: "sh -c 'echo partial > file; exit 127'",
      tracker_provider: %{curriculum_path: "curriculum.csv", verifier_path: "verifiers.yml", state_path: ".symphony/curriculum.db", trajectories_path: "trajectories"},
      tracker_active_states: ["ready", "in_progress"],
      tracker_terminal_states: ["passed", "needs_review", "disabled"],
      workspace_root: Path.join(root, "workspaces")
    )

    assert {:ok, [issue]} = Adapter.fetch_issues_by_states(["ready"])
    {:ok, workspace} = Workspace.create_for_issue(issue)
    {:ok, ctx} = Store.attempt_context(issue.id)
    %{root: root, issue: issue, workspace: workspace, dir: Path.join([root, "trajectories", ctx.trajectory_id])}
  end

  test "lint and analysis feedback survives a retry without introducing learned rules", %{issue: issue, workspace: ws, root: root} do
    File.write!(Path.join(root, "verifiers.yml"), """
    version: 1
    profiles:
      basic:
        checks:
          - id: credo
            command: ["sh", "-c", "test -f lint-ok || { echo redundant-with; exit 1; }"]
          - id: dialyzer
            command: ["sh", "-c", "echo type-mismatch; exit 2"]
    """)

    assert :ok = Adapter.start_attempt(issue, ws)
    assert :ok = Adapter.finish_attempt(issue, ws, :completed)
    feedback = Adapter.prompt_context(issue)
    assert feedback =~ "credo: redundant-with"
    assert feedback =~ "dialyzer: type-mismatch"
    assert :ok = Adapter.start_attempt(issue, ws)
    File.touch!(Path.join(ws, "lint-ok"))
    assert :ok = Adapter.finish_attempt(issue, ws, :completed)
    assert {:ok, %{failed_attempts: [lint, analysis], successful_attempt: nil}} = Trajectory.fetch(issue.id)
    assert lint.metadata["failure_type"] == "lint_failure"
    assert analysis.metadata["failure_type"] == "dialyzer_failure"
    assert [%{"passed" => true}, %{"passed" => false}] = analysis.verification["checks"]
  end

  test "a missing verifier is recorded without losing subsequent results", %{issue: issue, workspace: ws, root: root} do
    File.write!(Path.join(root, "verifiers.yml"), """
    version: 1
    profiles:
      basic:
        checks:
          - id: credo
            command: ["./missing-check"]
          - id: test
            command: ["true"]
    """)

    assert :ok = Adapter.start_attempt(issue, ws)
    assert :ok = Adapter.finish_attempt(issue, ws, :completed)
    assert {:ok, %{failed_attempts: [failure]}} = Trajectory.fetch(issue.id)
    assert failure.metadata["failure_type"] == "check_unavailable"
    assert [%{"exit_code" => nil}, %{"passed" => true}] = failure.verification["checks"]
  end

  test "runner snapshots real subprocess edits before reporting a launch error", %{issue: issue, dir: dir} do
    capture_log(fn ->
      assert_raise RuntimeError, ~r/port_exit/, fn -> AgentRunner.run(issue) end
    end)

    assert File.read!(Path.join(dir, "attempt-001/project/file")) == "partial\n"
    assert read(dir, "attempt-001/metadata.json")["failure_type"] == "executable_unavailable"
    assert {:ok, [_]} = Adapter.fetch_issues_by_states(["ready"])
  end

  test "keeps partial code, failed checks and a passing retry after cleanup", %{issue: issue, workspace: ws, dir: dir, root: root} do
    assert :ok = Adapter.start_attempt(issue, ws)
    File.write!(Path.join(ws, "file"), "partial\n")
    assert :ok = Adapter.abort_attempt(issue, ws, :turn_timeout)
    assert :ok = Adapter.abort_attempt(issue, ws, :duplicate)
    assert :ok = Adapter.start_attempt(issue, ws)
    File.write!(Path.join(ws, "file"), "wrong\n")
    assert :ok = Adapter.finish_attempt(issue, ws, :completed)
    assert :ok = Adapter.start_attempt(issue, ws)
    File.write!(Path.join(ws, "file"), "correct\n")
    assert :ok = Adapter.finish_attempt(issue, ws, :completed)
    File.rm_rf!(ws)
    assert {:ok, data} = Trajectory.fetch(issue.id)
    assert data.task["instructions"] == "Fix file"
    assert data.initial_files["file"] == "original\n"
    assert [first, second] = data.failed_attempts
    assert first.files["file"] == "partial\n"
    assert first.error["error"] == ":turn_timeout"
    assert second.files["file"] == "wrong\n"
    refute second.verification["passed"]
    assert data.successful_attempt.verification["passed"]
    assert data.successful_attempt.files["file"] == "correct\n"
    assert data.successful_attempt.incremental_diff =~ "-wrong"
    assert data.successful_attempt.changes_diff =~ "-original"
    assert {:ok, ^data} = Trajectory.fetch(issue.id, root: Path.join(root, "trajectories"), run_id: data.run_id)
    assert {:ok, _} = Jason.encode(data)
    manifest = read(dir, "trajectory.json")
    assert manifest["final_outcome"] == "passed"
    assert Enum.map(manifest["attempts"], & &1["failure_type"]) == ["timeout", "test_failure", nil]
    assert read(dir, "attempt-001/error.json")["error"] == ":turn_timeout"
    assert read(dir, "attempt-002/verification.json")["passed"] == false

    for {name, content} <- [{"initial", "original"}, {"attempt-001", "partial"}, {"attempt-002", "wrong"}, {"attempt-003", "correct"}] do
      assert File.read!(Path.join([dir, name, "project/file"])) == content <> "\n"
    end

    for {baseline, patch} <- [{"initial", "changes.diff"}, {"attempt-002", "incremental.diff"}] do
      checkout = Path.join(root, baseline)
      File.cp_r!(Path.join([dir, baseline, "project"]), checkout)
      {_, 0} = System.cmd("git", ["init", "-q"], cd: checkout)
      {_, 0} = System.cmd("git", ["apply", Path.join(dir, "attempt-003/#{patch}")], cd: checkout)
      assert File.read!(Path.join(checkout, "file")) == "correct\n"
    end
  end

  test "setup, interrupted and unchanged attempts retain their distinct outcomes", %{issue: issue, workspace: ws, dir: dir} do
    assert :ok = Adapter.abort_attempt(issue, nil, {:workspace_setup, :enoent})
    assert [_] = Path.wildcard(Path.join(dir, "setup-*.json"))
    assert {:ok, %{setup_errors: [_], failed_attempts: [], successful_attempt: nil}} = Trajectory.fetch(issue.id)
    assert :ok = Adapter.start_attempt(issue, ws)
    assert :ok = Adapter.start_attempt(issue, ws)
    assert :ok = Adapter.abort_attempt(issue, ws, {:port_exit, 127})
    assert :ok = Adapter.start_attempt(issue, ws)
    assert :ok = Adapter.abort_attempt(issue, ws, {:worker_exit, :killed})
    assert File.read!(Path.join(dir, "attempt-002/incremental.diff")) == ""
    manifest = read(dir, "trajectory.json")
    assert Enum.map(manifest["attempts"], & &1["failure_type"]) == ["interrupted", "executable_unavailable", "crash"]
    assert {:ok, [_]} = Adapter.fetch_issues_by_states(["needs_review"])
    assert FailureClassifier.classify(%{error: "rate limit exceeded"}).failure_type == "rate_limit"
  end

  test "run survives reconnect, reset separates runs and missing code stays missing", %{issue: issue, workspace: ws, root: root, dir: dir} do
    assert :ok = Adapter.start_attempt(issue, ws)
    File.rm_rf!(ws)
    assert :ok = Adapter.abort_attempt(issue, ws, {:worker_exit, :killed})
    refute read(dir, "attempt-001/metadata.json")["code_available"]
    refute File.exists?(Path.join(dir, "attempt-001/project"))

    assert :ok = Supervisor.terminate_child(SymphonyElixir.Supervisor, Store)
    assert {:ok, _} = Supervisor.restart_child(SymphonyElixir.Supervisor, Store)
    assert {:ok, before_reset} = Store.attempt_context(issue.id)
    assert Path.basename(Path.dirname(dir)) == before_reset.run_id
    assert :ok = Supervisor.terminate_child(SymphonyElixir.Supervisor, Store)

    try do
      Review.reset(root)
    after
      Supervisor.restart_child(SymphonyElixir.Supervisor, Store)
    end

    assert {:ok, [_]} = Adapter.fetch_issues_by_states(["ready"])
    assert {:ok, new_run} = Store.attempt_context(issue.id)
    refute new_run.run_id == before_reset.run_id
    assert File.exists?(Path.join(dir, "attempt-001/error.json"))
    assert :ok = Adapter.start_attempt(issue, ws)
    assert :ok = Adapter.abort_attempt(issue, ws, :turn_timeout)
    assert {:ok, latest} = Trajectory.fetch(issue.id)
    assert latest.run_id == new_run.run_id
    assert {:ok, older} = Trajectory.fetch(issue.id, run_id: before_reset.run_id)
    assert [%{files: nil}] = older.failed_attempts
  end

  test "preserves failed source even when the patch baseline is lost", %{issue: issue, workspace: ws, dir: dir} do
    assert :ok = Adapter.start_attempt(issue, ws)
    File.rm_rf!(Path.join(dir, "initial/project"))
    File.write!(Path.join(ws, "file"), "broken")
    capture_log(fn -> assert :ok = Adapter.abort_attempt(issue, ws, :turn_failed) end)
    assert File.read!(Path.join(dir, "attempt-001/project/file")) == "broken"
    assert File.exists?(Path.join(dir, "attempt-001/patch_error.json"))
    assert read(dir, "attempt-001/metadata.json")["code_available"]
  end

  test "fetch limits reads to archived regular files", %{issue: issue, workspace: ws, dir: dir} do
    assert {:error, :trajectory_not_found} = Trajectory.fetch("missing")
    assert {:error, :invalid_task_id} = Trajectory.fetch("../outside")
    assert {:error, :invalid_run_id} = Trajectory.fetch(issue.id, run_id: "..")
    assert :ok = Adapter.start_attempt(issue, ws)
    assert :ok = Adapter.abort_attempt(issue, ws, :turn_timeout)
    project = Path.join(dir, "attempt-001/project")
    File.ln_s!(Path.join(ws, "file"), Path.join(project, "link"))
    File.write!(Path.join(project, "binary"), <<255>>)
    assert {:ok, %{failed_attempts: [failed], successful_attempt: nil}} = Trajectory.fetch(issue.id)
    refute Map.has_key?(failed.files, "link")
    assert failed.files["binary"] == %{encoding: "base64", data: "/w=="}
    File.write!(Path.join(dir, "trajectory.json"), "{")
    assert {:error, :invalid_archive} = Trajectory.fetch(issue.id)
  end

  defp read(dir, name), do: Path.join(dir, name) |> File.read!() |> Jason.decode!()
end
