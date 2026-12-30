defmodule SymphonyElixir.CurriculumReviewTest do
  use ExUnit.Case, async: true
  import ExUnit.CaptureIO
  alias SymphonyElixir.Curriculum.{Catalog, Review}

  @moduletag :tmp_dir
  @finished "2026-12-30T01:02:03Z"

  setup %{tmp_dir: root} do
    fixture = Path.join(root, "fixture")
    File.mkdir_p!(fixture)
    File.write!(Path.join(fixture, "file"), "before\n")
    csv = Path.join(root, "curriculum.csv")

    File.write!(csv, """
    version,id,title,instructions,topic,difficulty,fixture,verify
    1,example,Example,Fix file,language,beginner,fixture,basic
    """)

    {:ok, [task]} = Catalog.load(csv)
    solutions = Path.join(root, "solutions")
    %{task: task, solutions: solutions, saved: Path.join(solutions, "example/2026-12-30T01-02-03Z")}
  end

  test "capture preserves new files across reset without build output", %{tmp_dir: root, task: task, solutions: solutions, saved: saved} do
    workspace = Path.join(root, ".symphony/workspaces/example")
    File.mkdir_p!(Path.join(workspace, "_build"))
    File.write!(Path.join(workspace, "new"), "added\n")
    result = %{finished_at: @finished, feedback: "OK"}
    assert :ok = Review.archive(solutions, task, workspace, result)
    assert capture_io(fn -> Review.reset(root) end) =~ "backup"
    refute File.exists?(workspace)
    assert [_] = Path.wildcard(Path.join(root, ".symphony-backup-*/workspaces/example"), match_dot: true)
    assert File.read!(Path.join(saved, "project/new")) == "added\n"
    refute File.exists?(Path.join(saved, "project/_build"))
    assert capture_io(fn -> Review.review(root) end) =~ "+added"
  end

  test "disabled archives do nothing and invalid destinations return errors", %{task: task} do
    result = %{finished_at: @finished}
    assert :ok = Review.archive(nil, task, task.fixture, result)
    assert {:error, {:archive_failed, _}} = Review.archive(Path.join(task.fixture, "nested"), task, task.fixture, result)
  end

  test "reconstructs a saved SQLite diff inside a repository exactly once", %{tmp_dir: root, saved: saved} do
    {_, 0} = System.cmd("git", ["init", "-q"], cd: root)
    File.mkdir_p!(Path.join(root, ".symphony"))
    {:ok, db} = Exqlite.Sqlite3.open(Path.join(root, ".symphony/curriculum.db"))

    :ok =
      Exqlite.Sqlite3.execute(db, """
      CREATE TABLE curriculum_attempts(id,task_id,finished_at,verifier_result_json);
      CREATE TABLE curriculum_experiences(attempt_id,diff_summary);
      INSERT INTO curriculum_attempts VALUES(1,'example','#{@finished}','{"feedback":"OK"}');
      INSERT INTO curriculum_experiences VALUES(1,'status\ndiff --git a/file b/file\n--- a/file\n+++ b/file\n@@ -1 +1 @@\n-before\n+after\n');
      """)

    :ok = Exqlite.Sqlite3.close(db)
    assert capture_io(fn -> Review.export(root) end) =~ "Recovered"
    assert capture_io(fn -> Review.export(root) end) == ""
    assert File.read!(Path.join(saved, "project/file")) == "after\n"
    assert File.read!(Path.join(root, "fixture/file")) == "before\n"
  end
end
