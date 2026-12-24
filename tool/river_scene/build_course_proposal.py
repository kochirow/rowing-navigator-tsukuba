# /// script
# requires-python = ">=3.11"
# dependencies = ["numpy>=2.0,<3", "shapely==2.2.0"]
# ///
"""Generate an offline review proposal. Writes only to the supplied output folder."""

import argparse
import json
import math
from pathlib import Path

import numpy as np
import shapely as sh
from shapely.affinity import affine_transform
from shapely.geometry import LineString, Polygon, mapping

DATA = Path(__file__).resolve().parents[2] / "assets/data"
# 4+の登録排他幅9 mの半分に、計画上2 mの余白を加える。
HALF = 4.5
MARGIN = HALF + 2
GAP = 2 * MARGIN
STEP = 5
DIRECTIONS = ("outbound", "return")
COLORS = ("往路", "復路")


def read(name):
    return json.loads((DATA / name).read_text(encoding="utf8"))


def smooth(v, radius):
    x = np.arange(-radius, radius + 1)
    weights = np.exp(-2.5 * (x / radius) ** 2)
    return np.array(
        [
            np.convolve(
                np.pad(a, radius, mode="edge"), weights / weights.sum(), "valid"
            )
            for a in v.T
        ]
    ).T


def polys(g):
    if g.geom_type == "Polygon":
        if g.area > 0.01:
            yield g
    elif hasattr(g, "geoms"):
        for child in g.geoms:
            yield from polys(child)


def union(gs):
    return sh.union_all(list(gs), grid_size=0.001)


def patch(points):
    return union(polys(sh.make_valid(Polygon(points))))


def propose(output):
    config = read("sakuragawa_obstacles.json")
    terrain = read("river_landscape.json")
    west, _, _, north = terrain["bounds"]
    sy = math.pi * 6378137 / 180
    sx = sy * math.cos(math.radians((north + terrain["bounds"][1]) / 2))

    def xy(p):
        return ((p[0] - west) * sx, (north - p[1]) * sy)

    def pos(obj):
        return [xy((p["lng"], p["lat"])) for p in obj["points"]]

    def features(key):
        return {o["id"]: pos(o) for o in config[key]}

    land = union(
        Polygon(list(map(xy, p[0])), [list(map(xy, h)) for h in p[1:]])
        for p in terrain["land"]
    )
    work = union(patch(list(map(xy, p))) for p in terrain["works"])
    hazard = []
    decks = {}
    for o in config["dangerZoneBaselines"] + config["obstacles"]:
        kind = o["kind"]
        if kind in {"island", "driftwood", "pile", "bridgePier"}:
            hazard.append(patch(pos(o)))
        elif kind == "shore":
            hazard.append(LineString(pos(o)))
        elif kind == "bridge":
            decks[o["name"]] = patch(pos(o))
    reserved = union(
        patch(pos(o))
        for k in ("mooringAreas", "turningAreas", "harborAreas", "ashoreAreas")
        for o in config[k]
    )
    obstacle = union([land, work, *hazard])
    forbidden = union([obstacle, reserved])
    lanes = {k: patch(v) for k, v in features("navigableWaters").items()}
    div = features("channelCenterlines")
    up = div["centerline_sakuragawa_upstream"][::-1]
    est = div["centerline_sakuragawa_estuary"]
    # 未設定区間の探索軸。両岸基準線の中点を通る近似折れ線。単位は北西端から東・南のm。
    gap = [
        up[-1],
        (2230, 1696),
        (2300, 1706),
        (2360, 1738),
        (2445, 1804),
        (2515, 1847),
        (2610, 1882),
        (2710, 1914),
        est[0],
    ]
    extension = LineString(gap + est[1:3]).buffer(45, cap_style="flat")
    main = LineString(up + gap[1:-1] + est)
    lake = LineString(div["centerline_kasumikagaura"])
    result, summary = [], []
    lines = [[], []]
    review, exclusions = [], []

    def emit(kind, geom, name, reason):
        if geom.is_empty:
            return
        geo = affine_transform(geom, [1 / sx, 0, 0, -1 / sy, west, north])
        result.append(
            {
                "type": "Feature",
                "properties": {
                    "kind": kind,
                    "name": name,
                    "reason": reason,
                    "status": "draft",
                },
                "geometry": mapping(geo),
            }
        )

    def plan(axis, basin, name):
        corridor = union(
            [g for k, g in lanes.items() if basin in k]
            + ([extension] if basin == "sakuragawa" else [])
        )
        # レーン境界を越えて開水面を無制限に探索しない。
        valid = corridor.difference(forbidden.buffer(0.10))
        inset = valid.buffer(-(MARGIN + 0.35), quad_segs=12)
        sh.prepare(inset)
        # 5m間隔の断面。局所的な折れによる法線の交差を抑える。
        raw = sh.get_coordinates(
            sh.line_interpolate_point(axis, np.arange(0, axis.length, STEP))
        )
        centers = smooth(raw, 8)
        forward = np.gradient(centers, axis=0)
        forward /= np.linalg.norm(forward, axis=1)[:, None]
        # 地図のyは南向き。河川は下流方向の左が往路、右が復路。湖上は登録どおり北側が往路。
        normal = np.column_stack((-forward[:, 1], forward[:, 0]))
        offsets = np.arange(-125, 125.5, 0.5)
        pts = centers[:, None, :] + normal[:, None, :] * offsets[None, :, None]
        good = sh.contains_xy(inset, pts[:, :, 0], pts[:, :, 1])
        # 湖面は現行の往復区域に限定。桜川の狭窄区間は水面内で分離線ごと動かす。
        side = []
        for i, leg in enumerate(DIRECTIONS):
            if basin == "kasumikagaura":
                lg = lanes["lane_" + basin + "_" + leg].buffer(-HALF)
                sh.prepare(lg)
                side.append(good & sh.contains_xy(lg, pts[:, :, 0], pts[:, :, 1]))
            else:
                side.append(good)
        pairs = np.zeros((len(raw), 2))
        ok = np.zeros(len(raw), dtype=bool)
        for j, row in enumerate(good):
            if not row.any():
                continue
            w = offsets[row]
            # 断面内で左右の余裕を均す。河口の広い区間は中心から各35mまでとする。
            middle = (w[0] + w[-1]) / 2
            shift = middle if w[-1] - w[0] < 44 else np.clip(middle, -6, 6)
            span = np.clip((w[-1] - w[0] + 2 * MARGIN) / 4, GAP / 2 + 0.5, 35)
            targets = [shift - span, shift + span]
            # 岸際・障害物付近では中心間隔制約下で目標との二乗誤差を最小化する。
            left, right = [offsets[z[j]] for z in side]
            if not len(left) or not len(right) or right[-1] - left[0] < GAP + 1:
                continue
            left = left[left <= right[-1] - GAP - 1]
            r = np.maximum(
                np.searchsorted(right, left + GAP + 1),
                np.argmin(abs(right - targets[1])),
            )
            cost = (left - targets[0]) ** 2 + (right[r] - targets[1]) ** 2
            best = cost.argmin()
            pairs[j] = left[best], right[r[best]]
            ok[j] = True
        curves = np.full((2, len(ok), 2), np.nan)
        for lo, hi in runs(ok):
            if hi - lo < 2:
                continue
            for s in (0, 1):
                path = centers[lo:hi] + normal[lo:hi] * pairs[lo:hi, s, None]
                # 片側線を局所的な最寄り解に縛らず、同じ水面区間内で前後を平滑化する。
                # 断面の連続した許容域を越えて橋脚の反対側へ移すことを防ぐ。
                z = smooth(path, 9)
                row = side[s][lo:hi]
                idx = np.searchsorted(offsets, pairs[lo:hi, s])
                col = np.arange(len(offsets))[None, :]
                low = offsets[
                    np.max(np.where(~row & (col < idx[:, None]), col, -1), axis=1) + 1
                ]
                high = offsets[
                    np.min(
                        np.where(~row & (col > idx[:, None]), col, len(offsets)), axis=1
                    )
                    - 1
                ]
                for _ in range(45):
                    p = np.pad(z, ((1, 1), (0, 0)), mode="edge")
                    z = 0.06 * path + 0.47 * (p[:-2] + p[2:])
                    delta = z - centers[lo:hi]
                    f = np.sum(delta * normal[lo:hi], axis=1)
                    z = centers[lo:hi] + normal[lo:hi] * np.clip(f, low, high)[:, None]
                curves[s, lo:hi] = z
        edges = ok[:-1] & ok[1:]
        # 断面間の線分・対向する全線・曲率も検査し、不成立箇所は往復とも保留する。
        for s, track in enumerate(curves):
            idx = np.flatnonzero(edges)
            seg = sh.linestrings(np.stack([track[idx], track[idx + 1]], axis=1))
            shape = (
                valid
                if basin == "sakuragawa"
                else valid.intersection(lanes["lane_" + basin + "_" + DIRECTIONS[s]])
            )
            safe = shape.buffer(-MARGIN - 0.015, quad_segs=16)
            sh.prepare(safe)
            edges[idx] &= sh.contains(safe, seg)
            delta = np.diff(track, axis=0)
            heading = np.arctan2(delta[:, 1], delta[:, 0])
            turn = np.abs(np.angle(np.exp(1j * np.diff(heading))))
            bad = np.flatnonzero(turn > math.radians(12))
            edges[bad] = False
            edges[bad + 1] = False
            edges[np.linalg.norm(delta, axis=1) > 6.5] = False
        idx = np.flatnonzero(edges)
        segments = [
            sh.linestrings(np.stack([v[idx], v[idx + 1]], axis=1)) for v in curves
        ]
        hit = sh.STRtree(segments[1]).query(
            segments[0], predicate="dwithin", distance=GAP + 0.02
        )
        edges[idx[hit.ravel()]] = False
        for lo, hi in runs(edges):
            if hi - lo < 8:
                edges[lo:hi] = False
        bands = []
        for group, (lo, hi) in enumerate(runs(edges), start=1):
            for s, track in enumerate(curves):
                coords = track[lo : hi + 1]
                if (
                    s == 0
                    and basin == "sakuragawa"
                    or s == 1
                    and basin == "kasumikagaura"
                ):
                    coords = coords[::-1]
                g = LineString(coords)
                if not g.is_simple:
                    raise ValueError("線が自己交差")
                lines[s].append(g)
                ribbon = g.buffer(HALF)
                bands.append(ribbon)
                label = f"{name} {group:02} ｜ {COLORS[s]}"
                emit(
                    "zone_" + DIRECTIONS[s],
                    ribbon,
                    label,
                    "4＋の排他幅に合わせた幅9 mの候補帯。",
                )
                emit(
                    DIRECTIONS[s],
                    g,
                    label,
                    f"区間長 {g.length:.0f} m。障害物・地形・係留等の区域への最短距離 {g.distance(forbidden):.1f} m。矢印は艇首方向。",
                )
        water = corridor.difference(land)
        # 地形と重なる旧レーンも除外側に塗る。境界の凹凸を保存する。
        red = corridor.intersection(obstacle.buffer(MARGIN))
        exclusions.append(red)
        hold = [reserved.buffer(MARGIN).intersection(water)]
        for lo, hi in runs(~edges):
            c = LineString(centers[lo : hi + 1])
            hold.append(c.buffer(64, cap_style="flat").intersection(water))
        amber = union(hold).difference(union([red, *bands]))
        review.append(amber)
        summary.append(
            {
                "area": name,
                "segments": len(list(runs(edges))),
                "paired_axis_m": int(edges.sum() * STEP),
                "held_axis_m": int((~edges).sum() * STEP),
            }
        )

    plan(main, "sakuragawa", "桜川")
    plan(lake, "kasumikagaura", "霞ヶ浦")
    red = union(exclusions)
    amber = union(review)
    emit(
        "avoid",
        red,
        "回避区域案",
        "陸域・岸線・島・橋脚・杭・流木・工作物から6.5 m以内。艇の中心を置く候補から除外。",
    )
    emit(
        "review",
        amber,
        "案内保留",
        "港・転回・係留を優先する区域、または離隔・曲がり・連続長の条件を満たす往復線が得られなかった区間。",
    )
    corridors = [union(track) for track in lines]
    checked = union(corridors)
    metrics = {
        "areas": summary,
        "km": [round(g.length / 1000, 3) for g in corridors],
        "land_overlap_m": round(land.intersection(checked).length, 3),
        "min_obstacle_m": round(checked.distance(forbidden), 3),
        "min_opposing_m": round(corridors[0].distance(corridors[1]), 3),
    }
    metrics["bridge_intersections"] = {
        k: [v.intersects(g) for g in corridors] for k, v in decks.items()
    }
    print(metrics)
    if not all(lines) or not checked.disjoint(red) or not checked.disjoint(amber):
        raise ValueError("案内線と保留・除外の範囲が重複")
    if (
        corridors[0].distance(corridors[1]) < GAP
        or checked.distance(forbidden) < MARGIN
    ):
        raise ValueError("離隔値を下回る区間あり")
    if output.resolve().is_relative_to(DATA.resolve()):
        raise ValueError("検討案の出力先はアプリのデータフォルダー外に指定")
    output.mkdir(exist_ok=True, parents=True)
    doc = {"type": "FeatureCollection", "features": result}
    (output / "plan.geojson").write_text(
        json.dumps(doc, ensure_ascii=False, separators=(",", ":")), encoding="utf8"
    )
    (output / "metrics.json").write_text(
        json.dumps(metrics, ensure_ascii=False, indent=2), encoding="utf8"
    )


def runs(mask):
    bounds = np.flatnonzero(np.diff(np.r_[False, mask, False]))
    return zip(bounds[::2], bounds[1::2])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    propose(parser.parse_args().output)
