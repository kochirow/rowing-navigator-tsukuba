"""replay.py の単体テスト。flutter は呼ばず、再生の結果を差し替える。名前は架空。

    python3 -I -m unittest discover -s tool/log_pipeline/tests
"""

import csv
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("replay", HERE.parent / "replay.py")
replay = importlib.util.module_from_spec(spec)
spec.loader.exec_module(replay)
summarize = replay.summarize

FIELDS = ["record_key", "kind", "record_id", "practice_day", "start_jst", "end_jst", "name", "boat_type", "seat",
          "build", "map_version", "os", "versions", "zip_sha256", "mirror_path", "record_dir", "ingested_at", "status"]


def request(sec, key, mode, category="shore"):
    return {"t": 1_000_000 + sec * 1000, "details": {"warningKey": key, "mode": mode, "category": category}}


class ReplayRunTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        (self.root / "_pipeline").mkdir()
        self.rows = []

    def tearDown(self):
        self.tmp.cleanup()

    def add(self, key, build, day="2026-12-01", kind="航行"):
        rec = f"records/{day}/{key}"
        (self.root / rec / "rowing_diagnostics_1").mkdir(parents=True)
        (self.root / rec / "rowing_diagnostics_1" / "track.csv").write_text("timestamp\n", encoding="utf-8")
        row = {f: "" for f in FIELDS}
        row.update(record_key=f"{kind}/{key}", kind=kind, practice_day=day, name="山田", build=str(build),
                   zip_sha256=f"sha-{key}", record_dir=rec, start_jst=f"{day} 06:00", end_jst=f"{day} 07:00")
        self.rows.append(row)
        return row

    def write_ledger(self, changed=()):
        with open(self.root / "_pipeline" / "records.csv", "w", newline="", encoding="utf-8") as f:
            w = csv.DictWriter(f, fieldnames=FIELDS)
            w.writeheader()
            w.writerows(self.rows)
        (self.root / "_pipeline" / "last_ingest.json").write_text(
            json.dumps({"new": list(changed), "updated": []}), encoding="utf-8")

    def run_replay(self, raw, argv=(), build=25, reason=None):
        calls = []

        def fake_replay(worktree, flutter, diag_dir, log):
            calls.append(diag_dir)
            if isinstance(raw, Exception):
                raise raw
            return raw

        with mock.patch.object(replay, "prepare_worktree", return_value=reason), \
                mock.patch.object(replay, "code_build", return_value=build), \
                mock.patch.object(replay, "replay_one", side_effect=fake_replay), \
                mock.patch.object(replay.shutil, "which", return_value="/bin/flutter"), \
                mock.patch.object(replay, "run", return_value=mock.Mock(stdout="abc1234def\n", returncode=0)):
            replay.main(["--data-root", str(self.root), "--worktree", str(self.root / "wt"), *argv])
        report = json.loads((self.root / "_pipeline" / "last_replay.json").read_text(encoding="utf-8"))
        return calls, report

    def test_only_older_builds_on_changed_days_are_replayed(self):
        old = self.add("a", 24)
        self.add("b", 25)                       # 最新と同じビルド → 対象外
        self.add("c", 23, day="2026-11-14")     # 取り込みで変わっていない日 → 対象外
        self.add("m", 24, kind="監視")           # 見守り → 対象外
        self.write_ledger(changed=[old["record_key"]])
        raw = {"audioRequests": [request(10, "k", "loop"), request(12, "k", "playOnce"),
                                 request(30, "r", "playOnce", "reverse")]}
        calls, report = self.run_replay(raw)
        self.assertEqual(len(calls), 1)
        self.assertEqual(report["replayed"], ["航行/a"])
        out = json.loads((self.root / old["record_dir"] / "replay.json").read_text(encoding="utf-8"))
        self.assertEqual(out["warnings_total"], 3)
        self.assertEqual(out["warnings_by_category"], {"shore": 2, "reverse": 1})
        self.assertEqual(out["flips"], {"within_3s": 1, "within_8s": 1})
        self.assertEqual((out["code_build"], out["code_sha"]), (25, "abc1234def"))

    def test_same_zip_and_code_build_is_not_replayed_again(self):
        row = self.add("a", 24)
        self.write_ledger(changed=[row["record_key"]])
        self.run_replay({"audioRequests": []})
        calls, report = self.run_replay({"audioRequests": []})
        self.assertEqual((calls, report["cached"]), ([], 1))
        calls, _ = self.run_replay({"audioRequests": []}, build=26)  # 新しいビルドが出たら再生し直す
        self.assertEqual(len(calls), 1)

    def test_failure_leaves_no_result_and_is_reported(self):
        row = self.add("a", 24)
        self.write_ledger(changed=[row["record_key"]])
        _, report = self.run_replay(RuntimeError("再生ツールが古い(audioRequests を書き出さない)"))
        self.assertFalse((self.root / row["record_dir"] / "replay.json").exists())
        self.assertEqual(report["errors"][0]["record_key"], "航行/a")

    def test_dirty_worktree_skips_everything(self):
        row = self.add("a", 24)
        self.write_ledger(changed=[row["record_key"]])
        calls, report = self.run_replay({"audioRequests": []}, reason="再生用の作業ツリーに変更がある")
        self.assertEqual(calls, [])
        self.assertEqual(report["skipped_reason"], "再生用の作業ツリーに変更がある")


class OldToolTest(unittest.TestCase):
    def test_result_without_audio_requests_is_an_error(self):
        def fake_run(cmd, cwd=None, log=None, timeout=None):
            out = next(a for a in cmd if str(a).startswith("--dart-define=OUT=")).split("=", 2)[2]
            Path(out).write_text(json.dumps({"audioStarts": {}}), encoding="utf-8")
            return mock.Mock(returncode=0)

        with mock.patch.object(replay, "run", side_effect=fake_run):
            with self.assertRaises(RuntimeError):
                replay.replay_one(Path("."), "flutter", Path("."), None)


class BriefSectionTest(unittest.TestCase):
    def test_brief_shows_real_and_replay_side_by_side(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "_pipeline").mkdir()
            rec = root / "records" / "2026-12-01" / "a"
            rec.mkdir(parents=True)
            (rec / "replay.json").write_text(json.dumps({
                "zip_sha256": "sha", "code_build": 25, "code_sha": "abc1234def", "warnings_total": 5,
                "warnings_by_category": {"shore": 5}, "flips": {"within_3s": 0, "within_8s": 0}}), encoding="utf-8")
            row = {"name": "山田", "build": "24", "record_dir": "records/2026-12-01/a", "zip_sha256": "sha",
                   "record_key": "航行/a", "practice_day": "2026-12-01"}
            s = {"warnings_total": 17, "warnings_by_category": {"shore": 17}, "flips": {"within_3s": 11, "within_8s": 12}}
            lines = summarize.replay_section(root, [(row, s)])
        text = "\n".join(lines)
        self.assertIn("ビルド25（abc1234）", text)
        self.assertIn("| 山田 | 24 | 17（岸17） | 5（岸5） | 11/12 → 0/0 |", text)


if __name__ == "__main__":
    unittest.main()
