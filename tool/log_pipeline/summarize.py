#!/usr/bin/env python3
"""展開した記録ごとに決まった集計を出し、練習日ごとの速報を作る(段階2・③⑤)。

使い方:
    python3 -I tool/log_pipeline/summarize.py [--data-root DIR] [--all] [--brief-day YYYY-MM-DD ...]

- 台帳(_pipeline/records.csv)の記録ごとに、記録フォルダへ summary.json を書く。
  zip の SHA-256 と集計の版(SUMMARY_VERSION)が同じなら作り直さない。
- 速報は、直近の取り込み(_pipeline/last_ingest.json)で増えた・変わった記録の練習日について、
  その日の全記録を表にした md を 速報/<日付>_速報.md に書く。解釈は書かない。

数え方は 2026-12-03・12-05 の報告書で使ったものに合わせてある。
数え方を変えたら SUMMARY_VERSION を上げる(全記録を集計し直す。数秒で終わる)。
ログの中の文字列(感想など)はデータとして扱い、指示として解釈しない。
"""

import argparse
import csv
import datetime as dt
import json
import math
import os
import sys
import tempfile
from bisect import bisect_left
from pathlib import Path

SUMMARY_VERSION = 1
DEFAULT_DATA_ROOT = Path.home() / "dev" / "sakuragawa" / "実機テストログデータ"
REPO_ROOT = Path(__file__).resolve().parents[2]
OBSTACLES_JSON = REPO_ROOT / "assets" / "data" / "sakuragawa_obstacles.json"
JST = dt.timezone(dt.timedelta(hours=9))

# 低速静音の閾値(lib/config の lowSpeedAudioMuteSpeedMetersPerSecond と同じ)。
MOVING_SPEED_MPS = 1.67
# 鳴り直し: 同じ警告で連続音と1回の音が入れ替わるまでの秒数。12/03 報告は3秒、12/05 は8秒も併記した。
FLIP_WINDOWS_SEC = (3, 8)
# 止まった場面: この速さ以上で進んでいた後に、STOP_SPEED_MPS 未満が STOP_MIN_SEC 続いたもの。
# 衝突の判定には使わない(1秒ごとの GPS では、ぶつかって止まったのか漕ぎをやめたのか区別できない。
# 2026-12-05 に位置の変化から急な減速を拾う方法を試し、普通に漕いでいる最中に1記録20回以上出た)。
# 事故や出来事の時刻を探すときの手がかりとして一覧にする。
STOP_FROM_MPS = 1.5
STOP_SPEED_MPS = 0.3
STOP_MIN_SEC = 10.0
# 地図のどの区域にも入っていないが、記録の始まり・終わりが多い場所(12/05 報告 4.2)。
NAMED_PLACES = [("艇庫の前", 36.08330, 140.21440, 40.0)]

CATEGORY_JA = {
    "shore": "岸", "bridge": "橋", "bridge_pier": "橋脚", "pile": "杭", "driftwood": "流木",
    "island": "中州", "other_boat": "他艇", "reverse": "逆走注意", "curve": "カーブ", "generic": "その他",
}


def jst(ts_ms):
    return dt.datetime.fromtimestamp(ts_ms / 1000, JST)


def parse_iso(value):
    return dt.datetime.fromisoformat(value.replace("Z", "+00:00"))


def fmt_hms(t):
    return t.astimezone(JST).strftime("%H:%M:%S")


def to_float(value, default=None):
    try:
        return float(value)
    except (TypeError, ValueError):
        return default


def meters_between(lat1, lng1, lat2, lng2):
    dy = (lat2 - lat1) * 111320.0
    dx = (lng2 - lng1) * 111320.0 * math.cos(math.radians((lat1 + lat2) / 2))
    return math.hypot(dx, dy)


def point_in_polygon(lat, lng, points):
    inside = False
    n = len(points)
    for i in range(n):
        a, b = points[i], points[(i + 1) % n]
        if (a["lat"] > lat) != (b["lat"] > lat):
            x = a["lng"] + (lat - a["lat"]) * (b["lng"] - a["lng"]) / (b["lat"] - a["lat"])
            if lng < x:
                inside = not inside
    return inside


def load_centerlines():
    """航路中心線(id に kasumi を含めば霞ヶ浦、それ以外は桜川)。水域の推定に使う。"""
    try:
        data = json.loads(OBSTACLES_JSON.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return []
    out = []
    for c in data.get("channelCenterlines", []):
        pts = c.get("points") or []
        if len(pts) >= 2:
            out.append(("霞ヶ浦" if "kasumi" in (c.get("id") or "") else "桜川", pts))
    return out


def distance_to_polyline(lat, lng, pts):
    """平面近似での点と折れ線の距離[m]。"""
    kx = 111320.0 * math.cos(math.radians(lat))
    ky = 111320.0
    best = float("inf")
    for a, b in zip(pts, pts[1:]):
        ax, ay = (a["lng"] - lng) * kx, (a["lat"] - lat) * ky
        bx, by = (b["lng"] - lng) * kx, (b["lat"] - lat) * ky
        dx, dy = bx - ax, by - ay
        L = dx * dx + dy * dy
        u = 0.0 if L == 0 else max(0.0, min(1.0, -(ax * dx + ay * dy) / L))
        best = min(best, math.hypot(ax + u * dx, ay + u * dy))
    return best


def water_minutes(track, centerlines):
    """一番近い航路中心線で水域を決め、漕いでいた時間(1.67m/s 以上)を水域ごとに数える。"""
    minutes = {}
    for a, b in zip(track, track[1:]):
        if a["speed"] < MOVING_SPEED_MPS or a["lat"] is None or not centerlines:
            continue
        water = min(centerlines, key=lambda c: distance_to_polyline(a["lat"], a["lng"], c[1]))[0]
        minutes[water] = minutes.get(water, 0.0) + min((b["t"] - a["t"]).total_seconds(), 2.0) / 60
    return {k: round(v, 1) for k, v in sorted(minutes.items(), key=lambda kv: -kv[1])}


def load_places():
    places = []
    try:
        data = json.loads(OBSTACLES_JSON.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        data = {}
    for key, label in (("mooringAreas", "桟橋"), ("harborAreas", "港の中"), ("turningAreas", "転回エリア")):
        for area in data.get(key, []):
            pts = area.get("points") or []
            if len(pts) >= 3:
                places.append((f"{label}（{area.get('name', '')}）", pts))
    return places


def classify_place(lat, lng, places):
    if lat is None or lng is None:
        return "不明"
    for label, pts in places:
        if point_in_polygon(lat, lng, pts):
            return label
    for label, plat, plng, radius in NAMED_PLACES:
        if meters_between(lat, lng, plat, plng) <= radius:
            return label
    return "どの区域でもない"


def read_jsonl(path):
    rows = []
    if not path.exists():
        return rows
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if not line:
                continue
            try:
                rows.append(json.loads(line))
            except ValueError:
                continue
    return rows


def read_track(path):
    rows = []
    if not path.exists():
        return rows
    with open(path, newline="", encoding="utf-8") as f:
        for r in csv.DictReader(f):
            try:
                t = parse_iso(r["timestamp"])
            except (KeyError, ValueError):
                continue
            rows.append({
                "t": t,
                "lat": to_float(r.get("filtered_lat")),
                "lng": to_float(r.get("filtered_lng")),
                "speed": to_float(r.get("speed_mps"), 0.0),
                "harbor": (r.get("in_harbor_area") or "").lower() == "true",
            })
    return rows


def flips(requests, window_sec):
    """同じ警告で、連続音と1回の音が window 秒以内に入れ替わった回数。"""
    count = 0
    prev = None
    for e in requests:
        d = e.get("details") or {}
        if prev is not None:
            pd = prev.get("details") or {}
            if (pd.get("warningKey") == d.get("warningKey") and pd.get("mode") != d.get("mode")
                    and e["t"] - prev["t"] <= window_sec * 1000):
                count += 1
        prev = e
    return count


def nearest_row(track, times, t):
    if not track:
        return None
    i = bisect_left(times, t)
    if i == 0:
        return track[0]
    if i >= len(track):
        return track[-1]
    return track[i] if (track[i]["t"] - t) < (t - track[i - 1]["t"]) else track[i - 1]


def stops(track):
    """進んでいた後に止まった場面。止まり始めの時刻・場所・止まっていた秒数。"""
    found = []
    moving = False
    i = 0
    while i < len(track):
        r = track[i]
        if r["speed"] >= STOP_FROM_MPS:
            moving = True
            i += 1
            continue
        if moving and r["speed"] < STOP_SPEED_MPS:
            j = i
            while j + 1 < len(track) and track[j + 1]["speed"] < STOP_SPEED_MPS:
                j += 1
            seconds = (track[j]["t"] - r["t"]).total_seconds()
            if seconds >= STOP_MIN_SEC:
                found.append({"time": fmt_hms(r["t"]), "seconds": round(seconds), "lat": r["lat"], "lng": r["lng"],
                              "harbor": r["harbor"]})
                moving = False
            i = j + 1
            continue
        i += 1
    return found


def heading_unusable_while_moving(events, track):
    """漕いでいる間(1.67m/s 以上)に、OS の方位が使えなかった時間の割合。"""
    changes = sorted((jst(e["t"]), bool((e.get("details") or {}).get("usable")))
                     for e in events if e.get("type") == "gnss_motion_validity_changed"
                     and (e.get("details") or {}).get("field") == "heading" and "t" in e)
    if not changes:
        return None
    k = 0
    usable = True
    moving = unusable = 0
    for r in track:
        while k < len(changes) and changes[k][0] <= r["t"]:
            usable = changes[k][1]
            k += 1
        if r["speed"] >= MOVING_SPEED_MPS:
            moving += 1
            unusable += 0 if usable else 1
    return round(unusable / moving, 3) if moving else None


def read_feedback(record_dir):
    out = {}
    for path in record_dir.glob("*/feedback.txt"):
        for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
            if "：" in line:
                key, value = line.split("：", 1)
                out[key.strip()] = value.strip()
    return out


def summarize_session(diag_dir, places, centerlines):
    manifest = json.loads((diag_dir / "manifest.json").read_text(encoding="utf-8"))
    session = manifest.get("session") or {}
    events = read_jsonl(diag_dir / "events.jsonl")
    events.sort(key=lambda e: e.get("t", 0))
    track = read_track(diag_dir / "track.csv")
    times = [r["t"] for r in track]
    start = parse_iso(session["startedAt"]) if session.get("startedAt") else (track[0]["t"] if track else None)
    end = parse_iso(session["endedAt"]) if session.get("endedAt") else (track[-1]["t"] if track else None)

    moving_sec = 0.0
    for a, b in zip(track, track[1:]):
        if a["speed"] >= MOVING_SPEED_MPS:
            moving_sec += min((b["t"] - a["t"]).total_seconds(), 2.0)

    requests = [e for e in events if e.get("type") == "warning_presentation_requested" and "t" in e]
    by_category = {}
    harbor = 0
    other_boat = []
    for e in requests:
        d = e.get("details") or {}
        cat = d.get("category") or "?"
        by_category[cat] = by_category.get(cat, 0) + 1
        row = nearest_row(track, times, jst(e["t"]))
        if row and row["harbor"]:
            harbor += 1
        if cat == "other_boat":
            other_boat.append({"time": fmt_hms(jst(e["t"])), "mode": d.get("mode"),
                               "own_speed_mps": round(row["speed"], 2) if row else None,
                               "lat": row["lat"] if row else None, "lng": row["lng"] if row else None})

    by_water = water_minutes(track, centerlines)
    water = "・".join(f"{k}{v:g}分" for k, v in by_water.items()) or "不明"
    last = track[-1] if track else None
    ended_by = "中断から復旧" if session.get("endReason") == "recoveredAfterTermination" else (
        "終了ボタン" if session.get("isComplete") else "未完了")
    prompt = next(((e.get("details") or {}).get("action") for e in events
                   if e.get("type") == "session_end_prompt_closed"), None)

    return {
        "kind": "航行",
        "water": water,
        "moving_min_by_water": by_water,
        "start": start.astimezone(JST).isoformat() if start else None,
        "end": end.astimezone(JST).isoformat() if end else None,
        "duration_min": round((end - start).total_seconds() / 60, 1) if start and end else None,
        "moving_min": round(moving_sec / 60, 1),
        "warnings_total": len(requests),
        "warnings_by_category": dict(sorted(by_category.items(), key=lambda kv: -kv[1])),
        "warnings_in_harbor": harbor,
        "flips": {f"within_{w}s": flips(requests, w) for w in FLIP_WINDOWS_SEC},
        "other_boat_warnings": other_boat,
        "heading_unusable_while_moving": heading_unusable_while_moving(events, track),
        "stops": stops(track),
        "ended_by": ended_by,
        "end_prompt_action": prompt,
        "end_place": classify_place(last["lat"], last["lng"], places) if last else "不明",
        "start_place": classify_place(track[0]["lat"], track[0]["lng"], places) if track else "不明",
        "end_position": [last["lat"], last["lng"]] if last else None,
    }


def summarize_practice(practice_dir, ledger_rows, day):
    manifest = json.loads((practice_dir / "practice_manifest.json").read_text(encoding="utf-8"))
    events = read_jsonl(practice_dir / "events.jsonl")
    boats = []
    last_seen = []
    for b in manifest.get("boats") or []:
        boats.append({"alias": b.get("alias"), "points": b.get("pointCount"),
                      "first_seen": fmt_hms(parse_iso(b["firstSeenAt"])) if b.get("firstSeenAt") else None,
                      "last_seen": fmt_hms(parse_iso(b["lastSeenAt"])) if b.get("lastSeenAt") else None})
        if b.get("lastSeenAt"):
            last_seen.append(parse_iso(b["lastSeenAt"]))
    # 同じ日の航行の記録で、名前が同じものの終了時刻(正常に終えたかの照合に使う)。
    session_end = {}
    for row in ledger_rows:
        if row["kind"] == "航行" and row["practice_day"] == day and row["end_jst"]:
            session_end[row["name"]] = row["end_jst"][-5:]
    notifications = []
    lost_after_normal_end = []
    for e in events:
        if e.get("type") != "observer_background_notified":
            continue
        d = e.get("details") or {}
        t = parse_iso(e["t"]) if isinstance(e.get("t"), str) else jst(e["t"])
        body = d.get("body") or ""
        notifications.append({"time": fmt_hms(t), "kind": d.get("kind"), "body": body,
                              "delivered": d.get("delivered")})
        if d.get("kind") == "lost":
            for name, end_hm in session_end.items():
                if name and name in body:
                    end_t = dt.datetime.strptime(f"{day} {end_hm}", "%Y-%m-%d %H:%M").replace(tzinfo=JST)
                    if 0 <= (t - end_t).total_seconds() <= 600:
                        lost_after_normal_end.append({"time": fmt_hms(t), "boat": name, "session_end": end_hm})
    ended = parse_iso(manifest["endedAt"]) if manifest.get("endedAt") else None
    started = parse_iso(manifest["startedAt"]) if manifest.get("startedAt") else None
    tail = round((ended - max(last_seen)).total_seconds() / 60, 1) if ended and last_seen else None
    return {
        "kind": "見守り",
        "start": started.astimezone(JST).isoformat() if started else None,
        "end": ended.astimezone(JST).isoformat() if ended else None,
        "duration_min": round((ended - started).total_seconds() / 60, 1) if started and ended else None,
        "boats": boats,
        "background_notifications": notifications,
        "lost_after_normal_end": lost_after_normal_end,
        "minutes_after_last_boat": tail,
    }


def write_json_atomic(path, data):
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.", suffix=".tmp")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)
    os.replace(tmp, path)


def summarize_record(data_root, row, ledger_rows, places, centerlines, force=False):
    record_dir = data_root / row["record_dir"]
    out = record_dir / "summary.json"
    if out.exists() and not force:
        try:
            old = json.loads(out.read_text(encoding="utf-8"))
            if old.get("summary_version") == SUMMARY_VERSION and old.get("zip_sha256") == row["zip_sha256"]:
                return old, False
        except ValueError:
            pass
    base = {"summary_version": SUMMARY_VERSION, "zip_sha256": row["zip_sha256"], "record_key": row["record_key"]}
    try:
        diag = sorted(record_dir.glob("*/manifest.json"))
        practice = sorted(record_dir.glob("*/practice_manifest.json"))
        if diag:
            body = summarize_session(diag[0].parent, places, centerlines)
        elif practice:
            body = summarize_practice(practice[0].parent, ledger_rows, row["practice_day"])
        else:
            body = {"kind": row["kind"], "error": "manifest_not_found"}
    except (OSError, ValueError, KeyError, TypeError) as exc:
        body = {"kind": row["kind"], "error": f"{type(exc).__name__}: {exc}"}
    body["feedback"] = read_feedback(record_dir)
    data = {**base, **body}
    write_json_atomic(out, data)
    return data, True


def category_text(by_category):
    return "・".join(f"{CATEGORY_JA.get(k, k)}{v}" for k, v in by_category.items()) or "なし"


BOAT_JA = {"r_1x": "1x", "r_2m": "2-", "r_2x": "2x", "r_2p": "2+", "r_4m": "4-", "r_4x": "4x", "r_4p": "4+", "r_8p": "8+"}


def boat_label(row):
    seat = f"・{row['seat']}" if row["seat"] else ""
    return f"{BOAT_JA.get(row['boat_type'], row['boat_type'])}{seat}"


def read_json(path):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def replay_section(data_root, sessions):
    """古いビルドの記録の、実機と最新コードでの再生の比べ(replay.py の結果)。"""
    report = read_json(data_root / "_pipeline" / "last_replay.json") or {}
    errors = {e["record_key"]: e["error"] for e in report.get("errors", [])}
    rows = []
    code = None
    for r, s in sessions:
        rp = read_json(data_root / r["record_dir"] / "replay.json")
        if rp and rp.get("zip_sha256") == r["zip_sha256"] and not s.get("error"):
            code = code or f"ビルド{rp['code_build']}（{(rp.get('code_sha') or '')[:7]}）"
            rows.append(f"| {r['name']} | {r['build']} | {s['warnings_total']}（{category_text(s['warnings_by_category'])}） "
                        f"| {rp['warnings_total']}（{category_text(rp['warnings_by_category'])}） "
                        f"| {s['flips']['within_3s']}/{s['flips']['within_8s']} → {rp['flips']['within_3s']}/{rp['flips']['within_8s']} |")
        elif r["record_key"] in errors:
            rows.append(f"| {r['name']} | {r['build']} | 再生できない：{errors[r['record_key']]} | | |")
    out = []
    if rows:
        out += [f"## 最新のコードでの再生（{code or '再生できなかった'}）", "",
                "実機より古いビルドの記録だけ。他艇は再生に入らないため、他艇の音は再生では鳴らない。", "",
                "| 名前 | 記録のビルド | 実機の鳴った回数 | 再生の鳴った回数 | 鳴り直し 3秒/8秒（実機 → 再生） |",
                "| --- | --- | --- | --- | --- |"] + rows + [""]
    if report.get("skipped_reason") and set(report.get("days", [])) & {r["practice_day"] for r, _ in sessions}:
        out += ["## 最新のコードでの再生", "", f"- 再生しなかった：{report['skipped_reason']}", ""]
    return out


def write_brief(data_root, day, rows, summaries, ingest_info):
    lines = [f"# 速報 {day}", "",
             f"作成：{dt.datetime.now(JST).strftime('%Y-%m-%d %H:%M')}（自動集計。解釈は含まない）", ""]
    changed = set(ingest_info.get("new", [])) | set(ingest_info.get("updated", []))
    updated = set(ingest_info.get("updated", []))

    lines += ["## 記録", "", "| 開始〜終了 | 種類 | 名前 | 艇・席 | ビルド | 地図 | 端末 | 今回 |", "| --- | --- | --- | --- | --- | --- | --- | --- |"]
    for r in rows:
        mark = "送り直し" if r["record_key"] in updated else ("新規" if r["record_key"] in changed else "")
        lines.append(f"| {r['start_jst'][-5:]}〜{r['end_jst'][-5:]} | {r['kind']} | {r['name']} | {boat_label(r) if r['kind'] == '航行' else r['boat_type']} "
                     f"| {r['build']} | {r['map_version']} | {r['os']} | {mark} |")
    lines.append("")

    sessions = [(r, summaries[r["record_key"]]) for r in rows if summaries[r["record_key"]].get("kind") == "航行"]
    if sessions:
        lines += ["## 航行の警告", "",
                  "| 名前 | 水域（漕いでいた時間） | 記録 | 漕いでいた | 鳴った回数 | 種類 | 港の中 | 鳴り直し（3秒/8秒） | 漕いでいる間に向きが取れない |",
                  "| --- | --- | --- | --- | --- | --- | --- | --- | --- |"]
        for r, s in sessions:
            if s.get("error"):
                lines.append(f"| {r['name']} | 集計できない：{s['error']} | | | | | | | |")
                continue
            hu = s.get("heading_unusable_while_moving")
            lines.append(f"| {r['name']} | {s['water']} | {s['duration_min']}分 | {s['moving_min']}分 | {s['warnings_total']} "
                         f"| {category_text(s['warnings_by_category'])} | {s['warnings_in_harbor']} "
                         f"| {s['flips']['within_3s']}/{s['flips']['within_8s']} | {'' if hu is None else f'{hu:.0%}'} |")
        lines.append("")

    lines += replay_section(data_root, sessions)

    notes = []
    for r, s in sessions:
        for o in s.get("other_boat_warnings", []):
            notes.append(f"- {r['name']}：{o['time']} 他艇の音（{o['mode']}、自艇 {o['own_speed_mps']}m/s、{o['lat']:.5f}, {o['lng']:.5f}）")
        if s.get("ended_by") and s["ended_by"] != "終了ボタン":
            notes.append(f"- {r['name']}：終わり方は「{s['ended_by']}」")
    for r in rows:
        s = summaries[r["record_key"]]
        if s.get("kind") != "見守り":
            continue
        for x in s.get("lost_after_normal_end", []):
            notes.append(f"- 見守り（{r['name']}）：{x['time']} {x['boat']} に「更新途絶」の通知。航行の記録は {x['session_end']} に終わっていた")
        if s.get("minutes_after_last_boat") and s["minutes_after_last_boat"] >= 30:
            notes.append(f"- 見守り（{r['name']}）：最後の艇が途絶えてから {s['minutes_after_last_boat']} 分、見守りが続いていた")
    lines += ["## 目を引く場面", ""] + (notes or ["- なし"]) + [""]

    stop_lines = []
    for r, s in sessions:
        outside = [x for x in s.get("stops", []) if not x["harbor"]]
        if outside:
            items = "、".join(f"{x['time']}（{x['seconds']}秒・{x['lat']:.5f}, {x['lng']:.5f}）" for x in outside)
            stop_lines.append(f"- {r['name']}（{len(outside)}回）：{items}")
    if stop_lines:
        lines += ["## 止まった場面（港の外、10秒以上）", "",
                  "出来事の時刻を探す手がかり。止まった理由（休憩・衝突など）はログからは分からない。", ""] + stop_lines + [""]

    places = [f"- {r['name']}：始まり {s['start_place']}／終わり {s['end_place']}" for r, s in sessions if not s.get("error")]
    if places:
        lines += ["## 始まりと終わりの場所", ""] + places + [""]

    monitors = [(r, summaries[r["record_key"]]) for r in rows if summaries[r["record_key"]].get("kind") == "見守り"]
    for r, s in monitors:
        lines += [f"## 見守り（{r['name']}、{r['start_jst'][-5:]}〜{r['end_jst'][-5:]}）", ""]
        lines.append("受信した艇：" + ("、".join(f"{b['alias']}（{b['first_seen']}〜{b['last_seen']}）" for b in s.get("boats", [])) or "なし"))
        lines.append("")
        if s.get("background_notifications"):
            lines += ["| 時刻 | 背面の通知 |", "| --- | --- |"]
            lines += [f"| {n['time']} | {n['body']} |" for n in s["background_notifications"]]
            lines.append("")

    fb = [(r, summaries[r["record_key"]].get("feedback") or {}) for r in rows]
    fb_lines = [f"- {r['name']}：" + "、".join(f"{k} {v}" for k, v in f.items() if k != "記録の開始") for r, f in fb if f]
    lines += ["## 感想（記録に書かれた文字列のまま）", ""] + (fb_lines or ["- なし"]) + [""]

    q = ingest_info.get("quarantined") or []
    if q:
        lines += ["## 展開しなかった zip", ""] + [f"- {x['path']}：{x['reason']}" for x in q] + [""]

    out_dir = data_root / "速報"
    out_dir.mkdir(exist_ok=True)
    path = out_dir / f"{day}_速報.md"
    fd, tmp = tempfile.mkstemp(dir=out_dir, prefix=".brief.", suffix=".tmp")
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write("\n".join(lines))
    os.replace(tmp, path)
    return path


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--data-root", type=Path, default=Path(os.environ.get("RN_LOG_DATA_ROOT", DEFAULT_DATA_ROOT)))
    parser.add_argument("--all", action="store_true", help="版が同じでも全記録を集計し直す")
    parser.add_argument("--brief-day", action="append", default=[], help="この練習日の速報も作る(複数可)")
    args = parser.parse_args(argv)
    data_root = args.data_root.expanduser().resolve()
    pipeline = data_root / "_pipeline"
    with open(pipeline / "records.csv", newline="", encoding="utf-8") as f:
        ledger = list(csv.DictReader(f))
    places = load_places()
    centerlines = load_centerlines()

    summaries = {}
    rebuilt = 0
    for row in ledger:
        data, changed = summarize_record(data_root, row, ledger, places, centerlines, force=args.all)
        summaries[row["record_key"]] = data
        rebuilt += changed

    ingest_info = {}
    if (pipeline / "last_ingest.json").exists():
        ingest_info = json.loads((pipeline / "last_ingest.json").read_text(encoding="utf-8"))
    changed_keys = set(ingest_info.get("new", [])) | set(ingest_info.get("updated", []))
    days = {row["practice_day"] for row in ledger if row["record_key"] in changed_keys} | set(args.brief_day)
    briefs = []
    for day in sorted(days):
        rows = [r for r in ledger if r["practice_day"] == day]
        briefs.append(write_brief(data_root, day, rows, summaries, ingest_info))

    errors = sum(1 for s in summaries.values() if s.get("error"))
    line = (f"{dt.datetime.now(JST).isoformat(timespec='seconds')} summarize rebuilt={rebuilt} "
            f"errors={errors} briefs={','.join(p.stem for p in briefs) or '-'}")
    with open(pipeline / "runs.log", "a", encoding="utf-8") as f:
        f.write(line + "\n")
    print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())
