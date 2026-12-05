"""古いビルドの航行記録を最新のコード(origin/main)で再生し、鳴り方を記録ごとに残す。

    python3 -I tool/log_pipeline/replay.py [--data-root DIR] [--all] [--day 2026-12-01]

- 再生には専用の作業ツリー(既定 ~/dev/sakuragawa/rn-wt-pipeline、RN_REPLAY_WORKTREE で変更)を使い、
  毎回 origin/main の最新に合わせる。作業ツリーに手を入れた跡があれば更新も再生もしない。
- 対象は、作業ツリーの pubspec.yaml のビルド番号より古いビルドの航行記録。
  既定では直近の取り込みで増えた・変わった練習日のものだけ。--all で全練習日。
- 結果は records/<日付>/<zip名>/replay.json。zip・コードのビルド番号・再生の版が同じなら再生し直さない。
- 実行の結果は _pipeline/last_replay.json と runs.log に残る。速報(summarize.py)がそれを読む。
"""

import argparse
import csv
import datetime as dt
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

REPLAY_VERSION = 1
HERE = Path(__file__).resolve().parent
DEFAULT_DATA_ROOT = Path.home() / "dev" / "sakuragawa" / "実機テストログデータ"
DEFAULT_WORKTREE = Path.home() / "dev" / "sakuragawa" / "rn-wt-pipeline"
REPLAY_TOOL = "tool/replay_field_log.dart"
TIMEOUT_SEC = 600
JST = dt.timezone(dt.timedelta(hours=9))

_spec = importlib.util.spec_from_file_location("summarize", HERE / "summarize.py")
summarize = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(summarize)


def run(cmd, cwd=None, log=None, timeout=None):
    result = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True, timeout=timeout)
    if log is not None:
        log.write(f"$ {' '.join(map(str, cmd))}\n{result.stdout}{result.stderr}\n")
    return result


def prepare_worktree(worktree, flutter, log):
    """作業ツリーを origin/main の最新に合わせる。失敗したら理由の文字列を返す。"""
    if not worktree.exists():
        repo = run(["git", "-C", str(HERE), "rev-parse", "--path-format=absolute", "--git-common-dir"], log=log)
        if repo.returncode != 0:
            return "リポジトリが見つからない"
        common = Path(repo.stdout.strip())
        run(["git", "--git-dir", str(common), "fetch", "-q", "origin", "main"], log=log)
        add = run(["git", "--git-dir", str(common), "worktree", "add", "--detach", str(worktree), "origin/main"], log=log)
        if add.returncode != 0:
            return "再生用の作業ツリーを作れない"
    status = run(["git", "-C", str(worktree), "status", "--porcelain", "--untracked-files=no"], log=log)
    if status.returncode != 0:
        return "再生用の作業ツリーが壊れている"
    if status.stdout.strip():
        return "再生用の作業ツリーに変更があるため、更新も再生もしなかった"
    if run(["git", "-C", str(worktree), "fetch", "-q", "origin", "main"], log=log).returncode != 0:
        return "origin/main を取得できない"
    if run(["git", "-C", str(worktree), "checkout", "-q", "--detach", "origin/main"], log=log).returncode != 0:
        return "origin/main に合わせられない"
    if run([flutter, "pub", "get"], cwd=worktree, log=log, timeout=TIMEOUT_SEC).returncode != 0:
        return "flutter pub get に失敗"
    return None


def code_build(worktree):
    text = (worktree / "pubspec.yaml").read_text(encoding="utf-8")
    m = re.search(r"^version:\s*[^+\s]+\+(\d+)", text, re.M)
    return int(m.group(1)) if m else None


def to_int(value):
    try:
        return int(str(value).strip())
    except ValueError:
        return None


def is_cached(path, row, build):
    if not path.exists():
        return False
    try:
        old = json.loads(path.read_text(encoding="utf-8"))
    except ValueError:
        return False
    return (old.get("replay_version") == REPLAY_VERSION and old.get("zip_sha256") == row["zip_sha256"]
            and old.get("code_build") == build)


def replay_one(worktree, flutter, diag_dir, log):
    """1記録を再生し、replay_field_log の結果 JSON を返す。"""
    with tempfile.TemporaryDirectory() as tmp:
        out = Path(tmp) / "result.json"
        result = run([flutter, "test", REPLAY_TOOL, f"--dart-define=LOG_DIR={diag_dir}", f"--dart-define=OUT={out}"],
                     cwd=worktree, log=log, timeout=TIMEOUT_SEC)
        if result.returncode != 0 or not out.exists():
            raise RuntimeError(f"flutter test の終了コード {result.returncode}")
        raw = json.loads(out.read_text(encoding="utf-8"))
    if "audioRequests" not in raw:
        # 0回と区別できなくなるので、結果を残さない。
        raise RuntimeError("再生ツールが古い(audioRequests を書き出さない)")
    return raw


def condense(raw, row, build, sha, seconds):
    requests = raw.get("audioRequests") or []
    by_category = {}
    for e in requests:
        c = e["details"]["category"]
        by_category[c] = by_category.get(c, 0) + 1
    return {
        "replay_version": REPLAY_VERSION,
        "zip_sha256": row["zip_sha256"],
        "record_key": row["record_key"],
        "record_build": row["build"],
        "code_build": build,
        "code_sha": sha,
        "replayed_at": dt.datetime.now(JST).isoformat(timespec="seconds"),
        "seconds": round(seconds),
        "warnings_total": len(requests),
        "warnings_by_category": by_category,
        "flips": {f"within_{w}s": summarize.flips(requests, w) for w in summarize.FLIP_WINDOWS_SEC},
        "requests": requests,
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--data-root", type=Path, default=Path(os.environ.get("RN_LOG_DATA_ROOT", DEFAULT_DATA_ROOT)))
    parser.add_argument("--worktree", type=Path, default=Path(os.environ.get("RN_REPLAY_WORKTREE", DEFAULT_WORKTREE)))
    parser.add_argument("--all", action="store_true", help="全練習日の古いビルドの記録を対象にする")
    parser.add_argument("--day", action="append", default=[], help="この練習日も対象にする(複数可)")
    args = parser.parse_args(argv)
    data_root = args.data_root.expanduser().resolve()
    worktree = args.worktree.expanduser().resolve()
    pipeline = data_root / "_pipeline"
    with open(pipeline / "records.csv", newline="", encoding="utf-8") as f:
        ledger = list(csv.DictReader(f))
    ingest_info = {}
    if (pipeline / "last_ingest.json").exists():
        ingest_info = json.loads((pipeline / "last_ingest.json").read_text(encoding="utf-8"))
    changed = set(ingest_info.get("new", [])) | set(ingest_info.get("updated", []))
    days = {r["practice_day"] for r in ledger if r["record_key"] in changed} | set(args.day)
    candidates = [r for r in ledger if r["kind"] == "航行" and (args.all or r["practice_day"] in days)]

    report = {"at": dt.datetime.now(JST).isoformat(timespec="seconds"), "days": sorted(days),
              "code_build": None, "code_sha": None, "replayed": [], "cached": 0, "errors": [], "skipped_reason": None}
    if candidates:
        flutter = os.environ.get("FLUTTER") or shutil.which("flutter")
        with open(pipeline / "replay.log", "a", encoding="utf-8") as log:
            log.write(f"==== {report['at']}\n")
            reason = "flutter が見つからない" if not flutter else prepare_worktree(worktree, flutter, log)
            build = code_build(worktree) if reason is None else None
            if reason is None and build is None:
                reason = "pubspec.yaml のビルド番号が読めない"
            if reason:
                report["skipped_reason"] = reason
            else:
                sha = run(["git", "-C", str(worktree), "rev-parse", "HEAD"]).stdout.strip()
                report["code_build"], report["code_sha"] = build, sha
                for row in candidates:
                    record_build = to_int(row["build"])
                    if record_build is None or record_build >= build:
                        continue
                    record_dir = data_root / row["record_dir"]
                    out = record_dir / "replay.json"
                    if is_cached(out, row, build):
                        report["cached"] += 1
                        continue
                    diags = sorted(record_dir.glob("*/track.csv"))
                    if not diags:
                        report["errors"].append({"record_key": row["record_key"], "error": "track.csv が無い"})
                        continue
                    started = time.monotonic()
                    try:
                        raw = replay_one(worktree, flutter, diags[0].parent, log)
                    except (RuntimeError, OSError, ValueError, subprocess.TimeoutExpired) as exc:
                        report["errors"].append({"record_key": row["record_key"], "error": str(exc)})
                        continue
                    summarize.write_json_atomic(out, condense(raw, row, build, sha, time.monotonic() - started))
                    report["replayed"].append(row["record_key"])

    summarize.write_json_atomic(pipeline / "last_replay.json", report)
    line = (f"{report['at']} replay replayed={len(report['replayed'])} cached={report['cached']} "
            f"errors={len(report['errors'])} build={report['code_build'] or '-'}"
            + (f" skipped={report['skipped_reason']}" if report["skipped_reason"] else ""))
    with open(pipeline / "runs.log", "a", encoding="utf-8") as f:
        f.write(line + "\n")
    print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
