"""ingest.py の単体テスト。

    python3 -I -m unittest discover -s tool/log_pipeline/tests
"""

import csv
import importlib.util
import json
import stat
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest import mock

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("ingest", HERE.parent / "ingest.py")
ingest = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ingest)


def session_manifest(record_id, build="24"):
    return json.dumps({
        "session": {"id": record_id, "startedAt": "2026-12-04T21:38:57.251Z",
                    "endedAt": "2026-12-04T23:11:22.708Z", "boatType": "r_2m", "seatPosition": "bow"},
        "app": {"buildNumber": build},
        "device": {"operatingSystemVersion": "iOS 26.6"},
        "fixedObstacleProfile": {"version": 12},
    })


def practice_manifest():
    return json.dumps({
        "startedAt": "2026-12-04T21:59:57.130641Z", "endedAt": "2026-12-05T02:01:15.525730Z",
        "app": {"buildNumber": "25"}, "device": {"operatingSystemVersion": "Version 27.2.1"},
        "boats": [{"alias": "a"}, {"alias": "b"}],
    })


class IngestTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.mirror = self.root / "drive_mirror"

    def tearDown(self):
        self.tmp.cleanup()

    def put_zip(self, day, name, files):
        path = self.mirror / day / name
        path.parent.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(path, "w") as zf:
            for arcname, data in files.items():
                zf.writestr(arcname, data)
        return path

    def session_zip(self, day="2026-12-05", name="0638_山田_航行_1796420337251.zip",
                    record_id="1796420337251", extra="", build="24"):
        return self.put_zip(day, name, {
            f"rowing_diagnostics_{record_id}/manifest.json": session_manifest(record_id, build),
            f"rowing_diagnostics_{record_id}/feedback.txt": "ひとこと：" + extra,
            "bundle_manifest.json": "{}",
        })

    def ledger(self):
        with open(self.root / "_pipeline" / "records.csv", encoding="utf-8") as f:
            return list(csv.DictReader(f))

    def test_new_records_are_extracted_and_listed(self):
        self.session_zip()
        self.put_zip("2026-12-05", "0659_鈴木_監視_practice_20261204_215957.zip", {
            "practice_20261204_215957/practice_manifest.json": practice_manifest(),
        })
        result = ingest.ingest(self.root)
        self.assertEqual(len(result["new"]), 2)
        rows = {r["record_key"]: r for r in self.ledger()}
        s = rows["航行/1796420337251"]
        self.assertEqual((s["name"], s["boat_type"], s["seat"], s["build"], s["map_version"]),
                         ("山田", "r_2m", "bow", "24", "12"))
        self.assertEqual((s["start_jst"], s["end_jst"]), ("2026-12-05 06:38", "2026-12-05 08:11"))
        m = rows["監視/practice_20261204_215957"]
        self.assertEqual((m["name"], m["boat_type"], m["build"]), ("鈴木", "見守り:2艇", "25"))
        self.assertTrue((self.root / s["record_dir"] / "rowing_diagnostics_1796420337251" / "feedback.txt").is_file())

    def test_second_run_changes_nothing(self):
        self.session_zip()
        ingest.ingest(self.root)
        before = (self.root / "_pipeline" / "records.csv").read_bytes()
        result = ingest.ingest(self.root)
        self.assertEqual((result["new"], result["updated"], result["unchanged"]), ([], [], 1))
        self.assertEqual((self.root / "_pipeline" / "records.csv").read_bytes(), before)

    def test_resend_with_same_name_keeps_old_version(self):
        self.session_zip()
        ingest.ingest(self.root)
        self.session_zip(extra="少し早かった")
        result = ingest.ingest(self.root)
        self.assertEqual(result["updated"], ["航行/1796420337251"])
        rows = self.ledger()
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["versions"], "2")
        feedback = self.root / rows[0]["record_dir"] / "rowing_diagnostics_1796420337251" / "feedback.txt"
        self.assertIn("少し早かった", feedback.read_text(encoding="utf-8"))
        old = self.root / "records" / "_versions" / "2026-12-05" / "0638_山田_航行_1796420337251__v1"
        self.assertTrue(old.is_dir())

    def test_resend_with_new_name_is_same_record(self):
        old_zip = self.session_zip()
        ingest.ingest(self.root)
        old_zip.unlink()  # ドライブでゴミ箱へ移された版は rclone からは見えない
        self.session_zip(name="0638_山田さん_航行_1796420337251.zip", extra="x")
        result = ingest.ingest(self.root)
        self.assertEqual(result["updated"], ["航行/1796420337251"])
        rows = self.ledger()
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["name"], "山田さん")
        self.assertFalse((self.root / "records" / "2026-12-05" / "0638_山田_航行_1796420337251").exists())

    def test_unsafe_zips_are_quarantined(self):
        self.put_zip("2026-12-05", "0700_a_航行_1.zip", {"../escape.txt": "x"})
        self.put_zip("2026-12-05", "0701_b_航行_2.zip", {"/abs.txt": "x"})
        bad = self.mirror / "2026-12-05" / "0702_c_航行_3.zip"
        bad.write_bytes(b"not a zip")
        link = self.mirror / "2026-12-05" / "0703_d_航行_4.zip"
        with zipfile.ZipFile(link, "w") as zf:
            info = zipfile.ZipInfo("link")
            info.external_attr = (stat.S_IFLNK | 0o777) << 16
            zf.writestr(info, "/etc/passwd")
        self.put_zip("2026-12-05", "unexpected.zip", {"a": "x"})
        result = ingest.ingest(self.root)
        reasons = sorted(q["reason"] for q in result["quarantined"])
        self.assertEqual(reasons, ["bad_zip", "symlink_entry", "unexpected_file_name", "unsafe_path", "unsafe_path"])
        self.assertEqual(result["total_records"], 0)
        self.assertFalse((self.root / "escape.txt").exists())
        self.assertEqual([p.name for p in (self.root / "records").iterdir()], [])
        # 2回目は隔離済みとして数えない
        again = ingest.ingest(self.root)
        self.assertEqual(again["quarantined"], [])

    def test_too_large_is_quarantined(self):
        self.session_zip()
        with mock.patch.object(ingest, "MAX_TOTAL_BYTES", 10):
            result = ingest.ingest(self.root)
        self.assertEqual([q["reason"] for q in result["quarantined"]], ["too_large"])

    def test_interrupted_extraction_leaves_no_partial_folder(self):
        self.session_zip()
        with mock.patch.object(ingest, "read_metadata", side_effect=KeyboardInterrupt):
            with self.assertRaises(KeyboardInterrupt):
                ingest.ingest(self.root)
        leftovers = [p.name for p in (self.root / "records").iterdir() if p.name.startswith(".tmp-")]
        self.assertEqual(leftovers, [])
        result = ingest.ingest(self.root)
        self.assertEqual(result["new"], ["航行/1796420337251"])

    def test_monitor_record_id_with_underscores(self):
        info = ingest.parse_zip_name(
            self.mirror / "2026-11-14" / "0656_佐藤 一_航行_1794606979147.zip", self.mirror)
        self.assertEqual((info["name"], info["record_id"]), ("佐藤 一", "1794606979147"))
        info = ingest.parse_zip_name(
            self.mirror / "2026-11-14" / "0610_鈴木_監視_practice_20261113_211054.zip", self.mirror)
        self.assertEqual((info["kind"], info["record_id"]), ("監視", "practice_20261113_211054"))


if __name__ == "__main__":
    unittest.main()
