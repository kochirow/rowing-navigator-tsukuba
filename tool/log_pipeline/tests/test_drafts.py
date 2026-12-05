"""drafts.py の単体テスト。

    python3 -I -m unittest discover -s tool/log_pipeline/tests
"""

import datetime as dt
import importlib.util
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("drafts", HERE.parent / "drafts.py")
drafts = importlib.util.module_from_spec(spec)
spec.loader.exec_module(drafts)

TODAY = dt.date(2026, 12, 8)


def row(key, day, sha="a"):
    return {"record_key": key, "practice_day": day, "zip_sha256": sha}


class DraftsTest(unittest.TestCase):
    def test_new_and_resent_records_are_pending_until_marked(self):
        ledger = [row("航行/1", "2026-12-05"), row("航行/2", "2026-12-08"), row("航行/old", "2026-11-01")]
        state = drafts.mark(ledger[:1], {})
        self.assertEqual(drafts.pending(ledger, state, TODAY), {"2026-12-08": ["航行/2"]})
        ledger[0] = row("航行/1", "2026-12-05", sha="b")   # 送り直し
        self.assertEqual(drafts.pending(ledger, state, TODAY), {"2026-12-05": ["航行/1"], "2026-12-08": ["航行/2"]})
        drafts.mark(ledger, state, "2026-12-08")
        self.assertEqual(drafts.pending(ledger, state, TODAY), {"2026-12-05": ["航行/1"]})


if __name__ == "__main__":
    unittest.main()
