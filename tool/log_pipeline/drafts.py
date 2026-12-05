"""報告書の下書きをまだ書いていない記録を数える・書いた印を付ける(段階4の予約タスクが使う)。

    python3 -I tool/log_pipeline/drafts.py pending          まだ下書きに入っていない記録を練習日ごとに出す(JSON)
    python3 -I tool/log_pipeline/drafts.py mark --day D     練習日 D の今の記録すべてに、下書きを書いた印を付ける
    python3 -I tool/log_pipeline/drafts.py init             今ある記録すべてに印を付ける(手で分析済みの分)

印は _pipeline/drafted.json に、記録キーと zip の SHA-256 の組で残す。送り直された記録は SHA が変わるので、
もう一度「まだ」に戻る。last_ingest.json に頼らないので、手で run_daily.sh を先に回した日も取りこぼさない。
"""

import argparse
import csv
import datetime as dt
import importlib.util
import json
import os
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
DEFAULT_DATA_ROOT = Path.home() / "dev" / "sakuragawa" / "実機テストログデータ"
LOOKBACK_DAYS = 14
JST = dt.timezone(dt.timedelta(hours=9))

_spec = importlib.util.spec_from_file_location("summarize", HERE / "summarize.py")
summarize = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(summarize)


def load(data_root):
    pipeline = data_root / "_pipeline"
    with open(pipeline / "records.csv", newline="", encoding="utf-8") as f:
        ledger = list(csv.DictReader(f))
    state_path = pipeline / "drafted.json"
    state = json.loads(state_path.read_text(encoding="utf-8")) if state_path.exists() else {}
    return ledger, state, state_path


def pending(ledger, state, today):
    since = (today - dt.timedelta(days=LOOKBACK_DAYS)).isoformat()
    days = {}
    for r in ledger:
        if r["practice_day"] < since or state.get(r["record_key"]) == r["zip_sha256"]:
            continue
        days.setdefault(r["practice_day"], []).append(r["record_key"])
    return dict(sorted(days.items()))


def mark(ledger, state, day=None):
    for r in ledger:
        if day is None or r["practice_day"] == day:
            state[r["record_key"]] = r["zip_sha256"]
    return state


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("command", choices=["pending", "mark", "init"])
    parser.add_argument("--day")
    parser.add_argument("--data-root", type=Path, default=Path(os.environ.get("RN_LOG_DATA_ROOT", DEFAULT_DATA_ROOT)))
    args = parser.parse_args(argv)
    data_root = args.data_root.expanduser().resolve()
    ledger, state, state_path = load(data_root)
    if args.command == "pending":
        print(json.dumps(pending(ledger, state, dt.datetime.now(JST).date()), ensure_ascii=False, indent=2))
        return 0
    if args.command == "mark" and not args.day:
        parser.error("mark には --day が要る")
    summarize.write_json_atomic(state_path, mark(ledger, state, args.day if args.command == "mark" else None))
    return 0


if __name__ == "__main__":
    sys.exit(main())
