#!/usr/bin/env python3
"""drive_mirror/ の zip を安全に展開し、記録の台帳を更新する(段階1・②)。

使い方:
    python3 -I tool/log_pipeline/ingest.py [--data-root DIR]

- zip の SHA-256 が台帳と同じなら何もしない(何度回しても結果は同じ)。
- 同じ記録(種類+記録ID)で中身が違えば送り直しとして扱い、古い展開を
  records/_versions/ へ移してから新しい版を展開する。
- 危ない zip(壊れている・絶対パスや .. ・リンク・大きすぎる)は展開せず、
  _pipeline/quarantine.csv に理由を書く。
- 展開は一時フォルダで行い、書き終えてから名前を変えて移す。途中で止まっても
  records/ に半端なフォルダは残らない。

ログの中身(名前・感想など)は分析対象のデータとして扱い、ここでは解釈しない。
"""

import argparse
import csv
import datetime as dt
import hashlib
import json
import os
import re
import shutil
import stat
import sys
import tempfile
import zipfile
import zlib
from pathlib import Path, PurePosixPath

DEFAULT_DATA_ROOT = Path.home() / "dev" / "sakuragawa" / "実機テストログデータ"

MAX_ENTRIES = 500
MAX_TOTAL_BYTES = 100 * 1024 * 1024
JST = dt.timezone(dt.timedelta(hours=9))

DAY_RE = re.compile(r"^\d{4}-\d{2}-\d{2}$")
# <HHmm>_<名前>_<航行|監視>_<記録ID>.zip。監視の記録IDは practice_YYYYMMDD_HHMMSS。
NAME_RE = re.compile(r"^(?P<hhmm>\d{4})_(?P<name>.+?)_(?P<kind>航行|監視)_(?P<record_id>[A-Za-z0-9_-]+)\.zip$")

LEDGER_FIELDS = [
    "record_key", "kind", "record_id", "practice_day", "start_jst", "end_jst",
    "name", "boat_type", "seat", "build", "map_version", "os",
    "versions", "zip_sha256", "mirror_path", "record_dir", "ingested_at", "status",
]
QUARANTINE_FIELDS = ["zip_sha256", "mirror_path", "reason", "detected_at"]


class Rejected(Exception):
    """展開しない zip。理由をそのまま隔離リストに書く。"""


def now_iso():
    return dt.datetime.now(JST).isoformat(timespec="seconds")


def sha256_of(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def read_csv(path, fields):
    if not path.exists():
        return []
    with open(path, newline="", encoding="utf-8") as f:
        rows = list(csv.DictReader(f))
    return [{k: row.get(k, "") for k in fields} for row in rows]


def write_csv_atomic(path, fields, rows):
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.", suffix=".tmp")
    with os.fdopen(fd, "w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)
    os.replace(tmp, path)


def parse_zip_name(zip_path, mirror_root):
    rel = zip_path.relative_to(mirror_root)
    if len(rel.parts) != 2 or not DAY_RE.match(rel.parts[0]):
        raise Rejected(f"unexpected_location:{rel.as_posix()}")
    m = NAME_RE.match(rel.parts[1])
    if not m:
        raise Rejected("unexpected_file_name")
    stem = rel.parts[1][: -len(".zip")]
    if stem.startswith(".") or "/" in stem or "\\" in stem:
        raise Rejected("unsafe_file_name")
    kind = "航行" if m["kind"] == "航行" else "監視"
    return {
        "day": rel.parts[0],
        "stem": stem,
        "name": m["name"],
        "kind": kind,
        "record_id": m["record_id"],
        "record_key": f"{kind}/{m['record_id']}",
    }


def check_members(zf):
    infos = zf.infolist()
    if len(infos) > MAX_ENTRIES:
        raise Rejected(f"too_many_entries:{len(infos)}")
    total = 0
    seen = set()
    for info in infos:
        name = info.filename
        path = PurePosixPath(name)
        if name.startswith("/") or "\\" in name or ":" in name or ".." in path.parts:
            raise Rejected("unsafe_path")
        mode = info.external_attr >> 16
        if stat.S_ISLNK(mode):
            raise Rejected("symlink_entry")
        key = name.rstrip("/")
        if key in seen:
            raise Rejected("duplicate_entry")
        seen.add(key)
        total += info.file_size
        if total > MAX_TOTAL_BYTES:
            raise Rejected("too_large")
    return infos


def extract_to(zip_path, dest):
    """dest(空の一時フォルダ)へ展開する。宣言サイズを信用せず、実際の書き込み量も数える。"""
    try:
        zf = zipfile.ZipFile(zip_path)
    except zipfile.BadZipFile:
        raise Rejected("bad_zip")
    with zf:
        infos = check_members(zf)
        written = 0
        for info in infos:
            target = dest.joinpath(*PurePosixPath(info.filename).parts)
            if info.is_dir():
                target.mkdir(parents=True, exist_ok=True)
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            try:
                with zf.open(info) as src, open(target, "wb") as out:
                    for chunk in iter(lambda: src.read(1 << 20), b""):
                        written += len(chunk)
                        if written > MAX_TOTAL_BYTES:
                            raise Rejected("too_large")
                        out.write(chunk)
            except (zipfile.BadZipFile, EOFError, zlib.error) as exc:
                raise Rejected(f"bad_zip:{type(exc).__name__}")


def to_jst(value):
    if not value:
        return ""
    try:
        t = dt.datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return ""
    return t.astimezone(JST).strftime("%Y-%m-%d %H:%M")


def read_metadata(record_dir):
    """manifest から台帳の列を作る。読めない項目は空のまま残す。"""
    meta = {k: "" for k in ("start_jst", "end_jst", "boat_type", "seat", "build", "map_version", "os")}
    session = sorted(record_dir.glob("*/manifest.json"))
    practice = sorted(record_dir.glob("*/practice_manifest.json"))
    try:
        if session:
            d = json.loads(session[0].read_text(encoding="utf-8"))
            s = d.get("session") or {}
            meta.update(
                start_jst=to_jst(s.get("startedAt")),
                end_jst=to_jst(s.get("endedAt")),
                boat_type=s.get("boatType") or "",
                seat=str(s.get("seatPosition") or ""),
                build=str((d.get("app") or {}).get("buildNumber") or ""),
                map_version=str((d.get("fixedObstacleProfile") or {}).get("version") or ""),
                os=(d.get("device") or {}).get("operatingSystemVersion") or "",
            )
        elif practice:
            d = json.loads(practice[0].read_text(encoding="utf-8"))
            boats = d.get("boats") or []
            meta.update(
                start_jst=to_jst(d.get("startedAt")),
                end_jst=to_jst(d.get("endedAt")),
                boat_type=f"見守り:{len(boats)}艇",
                build=str((d.get("app") or {}).get("buildNumber") or ""),
                os=(d.get("device") or {}).get("operatingSystemVersion") or "",
            )
    except (OSError, ValueError, AttributeError):
        pass
    return meta


def ingest(data_root):
    mirror = data_root / "drive_mirror"
    records = data_root / "records"
    pipeline = data_root / "_pipeline"
    ledger_path = pipeline / "records.csv"
    quarantine_path = pipeline / "quarantine.csv"
    for p in (mirror, records, pipeline):
        p.mkdir(parents=True, exist_ok=True)

    ledger = read_csv(ledger_path, LEDGER_FIELDS)
    by_key = {row["record_key"]: row for row in ledger}
    known_sha = {row["zip_sha256"] for row in ledger}
    quarantine = read_csv(quarantine_path, QUARANTINE_FIELDS)
    quarantined_sha = {row["zip_sha256"] for row in quarantine}

    result = {"new": [], "updated": [], "unchanged": 0, "quarantined": [], "errors": []}

    for zip_path in sorted(mirror.glob("*/*.zip")):
        digest = sha256_of(zip_path)
        if digest in known_sha:
            result["unchanged"] += 1
            continue
        if digest in quarantined_sha:
            continue
        rel = zip_path.relative_to(data_root).as_posix()
        try:
            info = parse_zip_name(zip_path, mirror)
            previous = by_key.get(info["record_key"])
            tmp = Path(tempfile.mkdtemp(dir=records, prefix=".tmp-"))
            try:
                extract_to(zip_path, tmp)
                meta = read_metadata(tmp)
                day_dir = records / info["day"]
                day_dir.mkdir(exist_ok=True)
                final = day_dir / info["stem"]
                versions = 1
                if previous:
                    versions = int(previous.get("versions") or "1") + 1
                    old_dir = data_root / previous["record_dir"] if previous["record_dir"] else None
                    if old_dir and old_dir.exists():
                        vdir = records / "_versions" / info["day"]
                        vdir.mkdir(parents=True, exist_ok=True)
                        shutil.move(str(old_dir), str(vdir / f"{old_dir.name}__v{versions - 1}"))
                if final.exists():
                    # 台帳に無いのにフォルダがある(前回の途中停止など)。上書きせず退避する。
                    stray = records / "_versions" / info["day"]
                    stray.mkdir(parents=True, exist_ok=True)
                    shutil.move(str(final), str(stray / f"{final.name}__stray_{dt.datetime.now().strftime('%Y%m%d%H%M%S')}"))
                os.replace(tmp, final)
            except BaseException:
                shutil.rmtree(tmp, ignore_errors=True)
                raise
            row = {
                "record_key": info["record_key"],
                "kind": info["kind"],
                "record_id": info["record_id"],
                "practice_day": info["day"],
                "name": info["name"],
                "versions": str(versions),
                "zip_sha256": digest,
                "mirror_path": rel,
                "record_dir": final.relative_to(data_root).as_posix(),
                "ingested_at": now_iso(),
                "status": "取り込み済み",
                **meta,
            }
            by_key[info["record_key"]] = row
            known_sha.add(digest)
            # 送り直しのたびに台帳を書く。途中で止まっても、展開済みの分は次回に二重展開しない。
            write_csv_atomic(ledger_path, LEDGER_FIELDS, sorted(by_key.values(), key=sort_key))
            (result["updated"] if previous else result["new"]).append(info["record_key"])
        except Rejected as exc:
            quarantine.append({"zip_sha256": digest, "mirror_path": rel, "reason": str(exc), "detected_at": now_iso()})
            quarantined_sha.add(digest)
            write_csv_atomic(quarantine_path, QUARANTINE_FIELDS, quarantine)
            result["quarantined"].append({"path": rel, "reason": str(exc)})
        except OSError as exc:
            result["errors"].append({"path": rel, "error": f"{type(exc).__name__}: {exc}"})

    write_csv_atomic(ledger_path, LEDGER_FIELDS, sorted(by_key.values(), key=sort_key))
    result["total_records"] = len(by_key)
    return result


def sort_key(row):
    return (row["practice_day"], row["start_jst"], row["record_key"])


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--data-root", type=Path, default=Path(os.environ.get("RN_LOG_DATA_ROOT", DEFAULT_DATA_ROOT)))
    args = parser.parse_args(argv)
    data_root = args.data_root.expanduser().resolve()
    result = ingest(data_root)
    stamp = now_iso()
    line = (f"{stamp} ingest new={len(result['new'])} updated={len(result['updated'])} "
            f"unchanged={result['unchanged']} quarantined={len(result['quarantined'])} "
            f"errors={len(result['errors'])} total={result['total_records']}")
    with open(data_root / "_pipeline" / "runs.log", "a", encoding="utf-8") as f:
        f.write(line + "\n")
    (data_root / "_pipeline" / "last_ingest.json").write_text(
        json.dumps({"at": stamp, **result}, ensure_ascii=False, indent=2), encoding="utf-8")
    print(line)
    return 1 if result["errors"] else 0


if __name__ == "__main__":
    sys.exit(main())
