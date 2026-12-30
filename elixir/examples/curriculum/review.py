"""Archive and inspect verified attempts for the local curriculum example."""
import argparse
import csv
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parent
STATE = ROOT / ".symphony"
SOLUTIONS = ROOT / "solutions"


def copy_project(source, target):
    shutil.copytree(source, target, symlinks=True,
                    ignore=shutil.ignore_patterns(".git", "_build", "deps", ".elixir_ls"))


def archive(row, fixture, workspace=None):
    task, finished, result, summary = row
    destination = SOLUTIONS / task / finished.replace(":", "-")
    if destination.exists():
        return
    destination.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=destination.parent) as tmp:
        root = Path(tmp)
        project = root / "b"
        if workspace:
            copy_project(fixture, root / "a")
            copy_project(workspace, project)
            diff = subprocess.run(
                ["git", "diff", "--no-index", "--no-prefix", "--binary", "a", "b"],
                cwd=root, stdout=subprocess.PIPE)
            if diff.returncode not in (0, 1):
                diff.check_returncode()
            patch = diff.stdout
            shutil.rmtree(root / "a")
        else:
            # Legacy SQLite summaries omit staged and untracked file contents.
            patch = summary[summary.index("diff --git "):].encode()
            if len(summary) >= 20000:
                raise ValueError(f"{task}: possibly truncated SQLite diff")
            copy_project(fixture, project)
            subprocess.run(["git", "apply", "--no-index", "-"], cwd=project,
                           input=patch, check=True, env={**os.environ, "GIT_CEILING_DIRECTORIES": str(root)})
            (root / "RECONSTRUCTED.txt").write_text(
                "Reconstructed from the current fixture and saved SQLite diff. "
                "Staged or untracked changes may be missing.\n")
        project.rename(root / "project")
        (root / "changes.diff").write_bytes(patch)
        (root / "verification.json").write_text(json.dumps(json.loads(result), indent=2) + "\n")
        root.rename(destination)
    print(destination)


def run(action):
    if action == "review":
        reports = sorted(SOLUTIONS.glob("*/*/verification.json"))
        if not reports:
            print("No saved solutions. Try make curriculum-export.")
        for report in reports:
            result = json.loads(report.read_text())
            print(report.parent, result["feedback"])
            print((report.parent / "changes.diff").read_text(errors="replace"))
        return

    db = STATE / "curriculum.db"
    if action == "reset":
        if STATE.exists():
            backup = ROOT / f".symphony-backup-{time.time_ns()}"
            STATE.rename(backup)
            print("Previous state saved in", backup)
        return
    if not db.exists():
        print("No curriculum runs yet.")
        return
    with sqlite3.connect(db.as_uri() + "?mode=ro", uri=True) as conn:
        if action == "status":
            print("Task           State        Attempts  Best score  Last error")
            for task, state, count, limit, score, error in conn.execute(
                    "SELECT task_id,status,attempt_count,max_attempts,best_score,last_error "
                    "FROM curriculum_tasks ORDER BY task_id"):
                print(f"{task:14} {state:12} {count}/{limit}       {score!s:10}  {error or ''}")
            return
        with (ROOT / "curriculum.csv").open(newline="") as catalog:
            fixtures = {r["id"]: ROOT / r["fixture"] for r in csv.DictReader(catalog)}
        query = """SELECT a.task_id, a.finished_at, a.verifier_result_json, e.diff_summary
                   FROM curriculum_attempts a JOIN curriculum_experiences e ON e.attempt_id=a.id"""
        if action == "capture":
            workspace = Path.cwd()
            row = conn.execute(query + " WHERE a.id=(SELECT id FROM curriculum_attempts "
                               "WHERE task_id=? ORDER BY started_at DESC LIMIT 1)",
                               (workspace.name,)).fetchone()
            if row:
                archive(row, fixtures[row[0]], workspace)
        else:
            for row in conn.execute(query):
                archive(row, fixtures[row[0]])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["capture", "export", "review", "status", "reset"])
    run(parser.parse_args().action)
