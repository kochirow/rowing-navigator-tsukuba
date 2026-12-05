"""summarize.py の単体テスト。名前・座標は架空。

    python3 -I -m unittest discover -s tool/log_pipeline/tests
"""

import csv
import datetime as dt
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("summarize", HERE.parent / "summarize.py")
summarize = importlib.util.module_from_spec(spec)
spec.loader.exec_module(summarize)

T0 = dt.datetime(2026, 12, 4, 21, 40, tzinfo=dt.timezone.utc)  # 日本時間 06:40
T0_MS = int(T0.timestamp() * 1000)
HARBOR = [{"lat": 36.0, "lng": 140.0}, {"lat": 36.0, "lng": 140.001},
          {"lat": 36.001, "lng": 140.001}, {"lat": 36.001, "lng": 140.0}]


def request(sec, key, mode, category="shore"):
    return {"t": T0_MS + sec * 1000, "type": "warning_presentation_requested",
            "details": {"warningKey": key, "mode": mode, "category": category}}


def heading(sec, usable):
    return {"t": T0_MS + sec * 1000, "type": "gnss_motion_validity_changed",
            "details": {"field": "heading", "usable": usable}}


class SessionSummaryTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name) / "rowing_diagnostics_1"
        self.dir.mkdir()

    def tearDown(self):
        self.tmp.cleanup()

    def write(self, speeds, events, end_in_harbor=False):
        (self.dir / "manifest.json").write_text(json.dumps({"session": {
            "startedAt": T0.isoformat(), "endedAt": (T0 + dt.timedelta(seconds=len(speeds))).isoformat(),
            "isComplete": True, "endReason": None}}), encoding="utf-8")
        with open(self.dir / "track.csv", "w", newline="", encoding="utf-8") as f:
            w = csv.writer(f)
            w.writerow(["timestamp", "filtered_lat", "filtered_lng", "speed_mps", "in_harbor_area"])
            for i, v in enumerate(speeds):
                last = i == len(speeds) - 1
                lat, lng = (36.0005, 140.0005) if (last and end_in_harbor) else (36.01, 140.01 + i * 1e-5)
                w.writerow([(T0 + dt.timedelta(seconds=i)).isoformat().replace("+00:00", "Z"),
                            lat, lng, v, "true" if last and end_in_harbor else "false"])
        with open(self.dir / "events.jsonl", "w", encoding="utf-8") as f:
            for e in events:
                f.write(json.dumps(e) + "\n")

    def run_summary(self):
        places = [("港の中（テスト）", HARBOR)]
        centerlines = [("霞ヶ浦", [{"lat": 36.01, "lng": 140.0}, {"lat": 36.01, "lng": 140.1}]),
                       ("桜川", [{"lat": 36.5, "lng": 140.0}, {"lat": 36.5, "lng": 140.1}])]
        return summarize.summarize_session(self.dir, places, centerlines)

    def test_counts_warnings_and_flips(self):
        events = [
            request(10, "a", "loop"), request(12, "a", "playOnce"),   # 2秒で入れ替わり → 3秒にも8秒にも入る
            request(18, "a", "loop"),                                   # 6秒 → 8秒だけ
            request(40, "b", "playOnce", "reverse"),
            request(41, "c", "loop", "other_boat"),
        ]
        self.write([3.0] * 60, events)
        s = self.run_summary()
        self.assertEqual(s["warnings_total"], 5)
        self.assertEqual(s["warnings_by_category"], {"shore": 3, "reverse": 1, "other_boat": 1})
        self.assertEqual(s["flips"], {"within_3s": 1, "within_8s": 2})
        self.assertEqual([o["time"] for o in s["other_boat_warnings"]], ["06:40:41"])
        self.assertEqual(s["water"], "霞ヶ浦1分")

    def test_stops_need_prior_motion_and_duration(self):
        speeds = [0.0] * 20 + [2.5] * 30 + [0.1] * 15 + [2.0] * 10 + [0.1] * 5
        self.write(speeds, [])
        s = self.run_summary()
        # 最初の静止(まだ漕いでいない)と最後の5秒は数えない。
        self.assertEqual([(x["time"], x["seconds"]) for x in s["stops"]], [("06:40:50", 14)])

    def test_heading_unusable_counts_only_while_moving(self):
        speeds = [0.0] * 30 + [3.0] * 30
        self.write(speeds, [heading(0, False), heading(45, True)])
        s = self.run_summary()
        self.assertAlmostEqual(s["heading_unusable_while_moving"], 0.5, places=2)

    def test_end_place_uses_map_areas(self):
        self.write([3.0] * 20, [], end_in_harbor=True)
        s = self.run_summary()
        self.assertEqual(s["end_place"], "港の中（テスト）")
        self.assertEqual(s["start_place"], "どの区域でもない")


class PracticeSummaryTest(unittest.TestCase):
    def test_lost_notice_after_normal_end_is_flagged(self):
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            (d / "practice_manifest.json").write_text(json.dumps({
                "startedAt": "2026-12-04T21:59:57Z", "endedAt": "2026-12-05T02:01:15Z",
                "boats": [{"alias": "山田", "pointCount": 10, "firstSeenAt": "2026-12-04T22:00:00Z",
                           "lastSeenAt": "2026-12-04T22:45:59Z"}]}), encoding="utf-8")
            (d / "events.jsonl").write_text(json.dumps({
                "t": "2026-12-04T22:47:30Z", "type": "observer_background_notified",
                "details": {"kind": "lost", "body": "2x 山田：更新途絶（90秒以上）", "delivered": True}}) + "\n",
                encoding="utf-8")
            ledger = [{"kind": "航行", "practice_day": "2026-12-05", "name": "山田", "end_jst": "2026-12-05 07:46"}]
            s = summarize.summarize_practice(d, ledger, "2026-12-05")
        self.assertEqual(s["lost_after_normal_end"], [{"time": "07:47:30", "boat": "山田", "session_end": "07:46"}])
        self.assertEqual(s["minutes_after_last_boat"], 195.3)


class RebuildTest(unittest.TestCase):
    def test_same_zip_and_version_is_not_rebuilt(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            rec = root / "records" / "2026-12-05" / "x"
            rec.mkdir(parents=True)
            row = {"record_key": "航行/1", "kind": "航行", "record_dir": "records/2026-12-05/x",
                   "zip_sha256": "abc", "practice_day": "2026-12-05"}
            first, built = summarize.summarize_record(root, row, [row], [], [])
            self.assertTrue(built)
            self.assertEqual(first["error"], "manifest_not_found")
            _, built_again = summarize.summarize_record(root, row, [row], [], [])
            self.assertFalse(built_again)
            row2 = dict(row, zip_sha256="def")
            _, built_new = summarize.summarize_record(root, row2, [row2], [], [])
            self.assertTrue(built_new)


if __name__ == "__main__":
    unittest.main()
