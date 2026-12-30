import json
from pathlib import Path
import shutil
import sqlite3
import subprocess
import tempfile
import unittest


class ReviewTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        subprocess.run(["git", "init", "-q"], cwd=self.root, check=True)
        shutil.copy(Path(__file__).with_name("review.py"), self.root)
        (self.root / "curriculum.csv").write_text("id,fixture\nexample,fixture\n")
        fixture = self.root / "fixture"
        fixture.mkdir()
        (fixture / "file").write_text("before\n")
        state = self.root / ".symphony"
        self.workspace = state / "workspaces/example"
        self.workspace.mkdir(parents=True)
        (self.workspace / "file").write_text("after\n")
        self.saved = self.root / "solutions/example/now"
        with sqlite3.connect(state / "curriculum.db") as conn:
            conn.executescript("""
                CREATE TABLE curriculum_attempts(id,task_id,started_at,finished_at,verifier_result_json);
                CREATE TABLE curriculum_experiences(attempt_id,diff_summary);
                INSERT INTO curriculum_attempts VALUES(1,'example','start','now','{"feedback":"OK"}');
            """)
            patch = "diff --git a/file b/file\n--- a/file\n+++ b/file\n@@ -1 +1 @@\n-before\n+after\n"
            conn.execute("INSERT INTO curriculum_experiences VALUES(1, ?)", ("status\n" + patch,))

    def command(self, action):
        return subprocess.check_output(["python3", "review.py", action], cwd=self.root, text=True)

    def test_capture_and_reset(self):
        (self.workspace / "new").write_text("added\n")
        (self.workspace / "_build").mkdir()
        subprocess.run(["python3", "../../../review.py", "capture"], cwd=self.workspace, check=True)
        self.command("export")
        self.command("reset")
        self.assertFalse(self.workspace.exists())
        self.assertTrue(list(self.root.glob(".symphony-backup-*/curriculum.db")))
        self.assertEqual((self.saved / "project/new").read_text(), "added\n")
        self.assertFalse((self.saved / "project/_build").exists())
        self.assertIn("+added", self.command("review"))
        self.assertEqual(json.loads((self.saved / "verification.json").read_text())["feedback"], "OK")

    def test_recover_inside_repository(self):
        self.command("export")
        self.assertEqual((self.saved / "project/file").read_text(), "after\n")
        self.assertEqual((self.root / "fixture/file").read_text(), "before\n")


if __name__ == "__main__":
    unittest.main()
