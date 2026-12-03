import { distanceMeters, distancePointToSegmentMeters, hasSelfIntersection, pointInPolygon, polygonsOverlap, segmentsIntersect } from '../io/geo';
import type { Geometry, MapObject, Project, ValidationIssue } from '../model/types';
import { DANGER_BASELINE_KINDS, DANGER_POLYGON_KINDS, NAVIGABLE_KINDS, SINGLETON_KINDS, WARNING_LEAD_SECONDS_MAX, WARNING_LEAD_SECONDS_MIN } from '../model/types';

// 実測した橋脚の外周には20mを超えるものが含まれる。極端に大きい入力を
// 見逃さない上限は残しつつ、実データを誤って変更させないため30mとする。
const maxBridgePierLongSideMeters = 30;

/// 桟橋エリアの面積上限 [m²]。
///
/// **この上限がこの機能の安全弁である。** 桟橋エリアの中では、自艇と相手が
/// ともに低速なら他艇の警告音が止まる。区域が大きすぎると、航路を通過する
/// 他艇まで静音の対象になる。桟橋は数十m規模(例: 50m × 30m = 1500m²)で、
/// 5000m² は「明らかに広げすぎ」を弾くための上限。
const maxMooringAreaSquareMeters = 5000;

/// 港の中の面積上限 [m²]。
///
/// 港の中では、岸の警告の鳴り始めを停止時間＋1秒へ縮めて1回だけにし、
/// 両者が低速なら他艇の警告も1回だけにする。**区域が航路まで広がると、
/// 巡航中の岸・他艇の警告まで控えめになる。** ラクスマリーナの港の中は
/// 桟橋から防波堤の先まで約400m × 数十m(1〜2万m²)で、6万m² は
/// 「明らかに沖まで含めた」を弾くための上限。
const maxHarborAreaSquareMeters = 60000;

/// 転回エリアの面積上限 [m²]。
///
/// 転回エリアでは、休憩と徐行で岸の音を止め、岸は止まりきれる時点で1回だけ、
/// 他艇は当たる5秒前からだけ鳴らす。**航路へ広がると、巡航中の岸・他艇の警告まで
/// 遅く・少なくなる。** 南東の入り江の案は約5,600m²で、1.5万m²は
/// 「明らかに入り江の外まで含めた」を弾くための上限。
const maxTurningAreaSquareMeters = 15000;

/// 中心線の端から、区域の外周と最初に交わる点までの長さ [m]（両端それぞれ）。
/// 交わらなければ null。中心線が区域を「通り抜ける」のか、端が区域へ入る
/// （または区域のすぐ外で終わる）だけなのかを見分けるのに使う。
function outsideLengthsAtEnds(line: { lat: number; lng: number }[], polygon: { lat: number; lng: number }[]) {
  const segmentLengths = line.slice(1).map((point, index) => distanceMeters(line[index], point));
  const crossings: number[] = [];
  let travelled = 0;
  for (let index = 0; index < line.length - 1; index += 1) {
    const start = line[index];
    const end = line[index + 1];
    for (let edge = 0; edge < polygon.length; edge += 1) {
      const first = polygon[edge];
      const second = polygon[(edge + 1) % polygon.length];
      if (!segmentsIntersect(start, end, first, second)) continue;
      // 交点の位置を線分上の割合で求める（緯度経度のまま。短い線分なので十分）。
      const denominator = (end.lng - start.lng) * (second.lat - first.lat) - (end.lat - start.lat) * (second.lng - first.lng);
      const ratio = denominator === 0 ? 0
        : ((first.lng - start.lng) * (second.lat - first.lat) - (first.lat - start.lat) * (second.lng - first.lng)) / denominator;
      crossings.push(travelled + Math.min(Math.max(ratio, 0), 1) * segmentLengths[index]);
    }
    travelled += segmentLengths[index];
  }
  if (crossings.length === 0) return null;
  return { fromStart: Math.min(...crossings), fromEnd: travelled - Math.max(...crossings), crossings: crossings.length };
}

/// 中心線の端がこの距離 [m] 以内で区域に入るなら「端が入る」とみなす。
/// 霞ヶ浦の中心線は入り江の西の壁で終わり、転回エリアの外周の十数m外にある。
const centerlineEndToleranceMeters = 30;

function pointsOf(geometry: Geometry) {
  return geometry.type === 'point' ? [geometry.point] : geometry.points;
}

function issue(level: ValidationIssue['level'], code: string, message: string, object?: MapObject): ValidationIssue {
  return { level, code, message, objectId: object?.id };
}

function polygonPoints(object: MapObject) {
  return object.geometry.type === 'polygon' ? object.geometry.points : [];
}

function centroid(points: { lat: number; lng: number }[]) {
  return points.reduce(
    (total, point) => ({ lat: total.lat + point.lat / points.length, lng: total.lng + point.lng / points.length }),
    { lat: 0, lng: 0 },
  );
}

/// ポリゴンの面積 [m²]。緯度経度を局所平面へ落として求める。
function polygonAreaSquareMeters(points: { lat: number; lng: number }[]) {
  if (points.length < 3) return 0;
  const center = centroid(points);
  const eastScale = Math.cos(center.lat * Math.PI / 180) * 111_320;
  const northScale = 110_540;
  let twiceArea = 0;
  for (let index = 0; index < points.length; index += 1) {
    const current = points[index];
    const next = points[(index + 1) % points.length];
    const x1 = (current.lng - center.lng) * eastScale;
    const y1 = (current.lat - center.lat) * northScale;
    const x2 = (next.lng - center.lng) * eastScale;
    const y2 = (next.lat - center.lat) * northScale;
    twiceArea += x1 * y2 - x2 * y1;
  }
  return Math.abs(twiceArea) / 2;
}

function dimensionsMeters(points: { lat: number; lng: number }[]) {
  const center = centroid(points);
  const eastScale = Math.cos(center.lat * Math.PI / 180) * 111_320;
  const northScale = 110_540;
  const east = points.map((point) => (point.lng - center.lng) * eastScale);
  const north = points.map((point) => (point.lat - center.lat) * northScale);
  const width = Math.max(...east) - Math.min(...east);
  const height = Math.max(...north) - Math.min(...north);
  return { long: Math.max(width, height), short: Math.min(width, height) };
}

function centerlineTouchesOrNearPolygon(
  centerline: { lat: number; lng: number }[],
  polygon: { lat: number; lng: number }[],
  marginMeters: number,
) {
  for (let index = 0; index < centerline.length - 1; index += 1) {
    const start = centerline[index];
    const end = centerline[index + 1];
    if (pointInPolygon(start, polygon) || pointInPolygon(end, polygon)) return true;
    for (let edge = 0; edge < polygon.length; edge += 1) {
      const first = polygon[edge];
      const second = polygon[(edge + 1) % polygon.length];
      if (segmentsIntersect(start, end, first, second)) return true;
      if (distancePointToSegmentMeters(first, start, end) <= marginMeters ||
          distancePointToSegmentMeters(start, first, second) <= marginMeters ||
          distancePointToSegmentMeters(end, first, second) <= marginMeters) return true;
    }
  }
  return false;
}

/// `ChannelCenterline.project()` と同じ意味の、端点から外側へはみ出して
/// いないかだけを判定する。横方向の距離には制限を設けない。
function isInsideCenterlineCoverage(point: { lat: number; lng: number }, centerline: { lat: number; lng: number }[]) {
  for (let index = 0; index < centerline.length - 1; index += 1) {
    const start = centerline[index];
    const end = centerline[index + 1];
    const eastScale = Math.cos(point.lat * Math.PI / 180);
    const deltaEast = (end.lng - start.lng) * eastScale;
    const deltaNorth = end.lat - start.lat;
    const lengthSquared = deltaEast * deltaEast + deltaNorth * deltaNorth;
    if (lengthSquared <= 1e-15) continue;
    const pointEast = (point.lng - start.lng) * eastScale;
    const pointNorth = point.lat - start.lat;
    const ratio = (pointEast * deltaEast + pointNorth * deltaNorth) / lengthSquared;
    if (ratio >= 0 && ratio <= 1) return true;
  }
  return false;
}

function distanceToPolygonBoundary(point: { lat: number; lng: number }, polygon: { lat: number; lng: number }[]) {
  let minimum = Number.POSITIVE_INFINITY;
  for (let index = 0; index < polygon.length; index += 1) {
    minimum = Math.min(minimum, distancePointToSegmentMeters(point, polygon[index], polygon[(index + 1) % polygon.length]));
  }
  return minimum;
}

function reverseZoneSamples(points: { lat: number; lng: number }[]) {
  const samples = [...points];
  const center = points.reduce((total, point) => ({ lat: total.lat + point.lat / points.length, lng: total.lng + point.lng / points.length }), { lat: 0, lng: 0 });
  samples.push(center);
  const latitudes = points.map((point) => point.lat);
  const longitudes = points.map((point) => point.lng);
  const minimumLat = Math.min(...latitudes);
  const maximumLat = Math.max(...latitudes);
  const minimumLng = Math.min(...longitudes);
  const maximumLng = Math.max(...longitudes);
  // 10m前後の格子。最大441点に抑え、作図中の検証を重くしない。
  const latStep = Math.max((maximumLat - minimumLat) / 20, 0.00009);
  const lngStep = Math.max((maximumLng - minimumLng) / 20, 0.00011);
  for (let lat = minimumLat + latStep / 2; lat < maximumLat && samples.length < 450; lat += latStep) {
    for (let lng = minimumLng + lngStep / 2; lng < maximumLng && samples.length < 450; lng += lngStep) {
      const point = { lat, lng };
      if (pointInPolygon(point, points)) samples.push(point);
    }
  }
  return samples;
}

export function validateProject(project: Project): ValidationIssue[] {
  const issues: ValidationIssue[] = [];
  if (!Number.isInteger(project.profileVersion)) issues.push(issue('error', 'profile.version', 'version は整数でなければなりません。'));
  if (!project.area.trim()) issues.push(issue('error', 'profile.area', 'area は空にできません。'));
  if (!Number.isFinite(project.defaultObstacleProximityCautionMeters) || project.defaultObstacleProximityCautionMeters < 0) {
    issues.push(issue('error', 'profile.proximity', '既定の近接注意距離が不正です。'));
  }
  const foldersById = new Map(project.folders.map((folder) => [folder.id, folder]));
  for (const folder of project.folders) {
    if (!folder.name.trim()) issues.push(issue('error', 'folder.name', 'フォルダ名は空にできません。'));
    if (folder.parentFolderId && !foldersById.has(folder.parentFolderId)) {
      issues.push(issue('error', 'folder.parent.missing', `フォルダ「${folder.name}」の親フォルダが見つかりません。`));
    }
    const ancestors = new Set<string>([folder.id]);
    let parentId = folder.parentFolderId;
    while (parentId) {
      if (ancestors.has(parentId)) {
        issues.push(issue('error', 'folder.parent.cycle', `フォルダ「${folder.name}」の親子関係が循環しています。`));
        break;
      }
      ancestors.add(parentId);
      parentId = foldersById.get(parentId)?.parentFolderId ?? null;
    }
  }
  const exportIds = new Set<string>();
  const singletonCounts = new Map<string, number>();
  for (const object of project.objects) {
    const points = pointsOf(object.geometry);
    if (object.parentFolderId && !foldersById.has(object.parentFolderId)) {
      issues.push(issue('error', 'object.folder.missing', `「${object.name || object.exportId}」のフォルダが見つかりません。`, object));
    }
    const minimum = object.geometry.type === 'baseline' || object.geometry.type === 'polyline' ? 2 : 3;
    if (!object.exportId || object.exportId.length > 128 || !/^[a-z0-9_]+$/.test(object.exportId)) {
      issues.push(issue('error', 'object.id', 'exportId は128文字以下の英小文字・数字・_で指定してください。', object));
    } else if (exportIds.has(object.exportId)) {
      issues.push(issue('error', 'object.id.duplicate', `exportId ${object.exportId} が重複しています。`, object));
    } else exportIds.add(object.exportId);
    if (points.length < minimum || points.length > 1000) {
      issues.push(issue('error', 'object.points.count', `頂点数は ${minimum}〜1000 点である必要があります。`, object));
    }
    for (const [index, point] of points.entries()) {
      if (!Number.isFinite(point.lat) || !Number.isFinite(point.lng) || point.lat < -90 || point.lat > 90 || point.lng < -180 || point.lng > 180) {
        issues.push(issue('error', 'object.point.range', `頂点 ${index + 1} の座標が範囲外です。`, object));
      }
      if (point.lat < 36.05 || point.lat > 36.10 || point.lng < 140.09 || point.lng > 140.26) {
        issues.push(issue('warning', 'object.point.sakuragawa-range', `頂点 ${index + 1} が桜川・霞ヶ浦の確認範囲外です。`, object));
      }
    }
    if (object.geometry.type === 'polygon' && points.length >= 4 && hasSelfIntersection(points)) {
      issues.push(issue('error', 'object.polygon.self-intersection', 'ポリゴンが自己交差しています。', object));
    }
    if (object.geometry.type === 'baseline' && object.kind !== 'shore' && !object.geometry.closed) {
      issues.push(issue('warning', 'baseline.open', 'この基準線は閉じる必要があります。書き出し時に自動で閉じます。', object));
    }
    if (object.kind === 'shore' && object.geometry.type !== 'baseline') {
      issues.push(issue('error', 'shore.geometry', '岸は向きを持つ基準線でなければなりません。', object));
    }
    if (object.kind === 'channelCenterline' && object.geometry.type !== 'polyline') {
      issues.push(issue('error', 'centerline.geometry', '航路中心線は折れ線でなければなりません。', object));
    }
    if (SINGLETON_KINDS.has(object.kind)) singletonCounts.set(object.kind, (singletonCounts.get(object.kind) ?? 0) + 1);
    if (object.verificationStatus === 'draft') issues.push(issue('warning', 'object.draft', '確認状況が draft のオブジェクトがあります。', object));
    for (let index = 1; index < points.length; index += 1) {
      if (distanceMeters(points[index - 1], points[index]) < 0.3) {
        issues.push(issue('warning', 'object.point.near-duplicate', '0.3m未満の隣接頂点があります。', object));
        break;
      }
    }
  }
  for (const object of project.objects) {
    if (object.warningLeadSeconds === undefined) continue;
    const isHazard = (DANGER_BASELINE_KINDS.has(object.kind) || DANGER_POLYGON_KINDS.has(object.kind)) &&
      object.kind !== 'curve' && object.kind !== 'reverse';
    if (!isHazard) {
      issues.push(issue('error', 'warningLead.kind', '「鳴り始めを早める」は危険区域（岸・橋・中州・流木・杭・橋脚など）にだけ指定できます。', object));
    } else if (!Number.isFinite(object.warningLeadSeconds) ||
        object.warningLeadSeconds < WARNING_LEAD_SECONDS_MIN ||
        object.warningLeadSeconds > WARNING_LEAD_SECONDS_MAX) {
      issues.push(issue('error', 'warningLead.range', `「鳴り始めを早める」は ${WARNING_LEAD_SECONDS_MIN}〜${WARNING_LEAD_SECONDS_MAX} 秒で指定してください。`, object));
    }
  }
  for (const [kind, count] of singletonCounts) {
    if (count > 1) issues.push(issue('error', 'singleton.duplicate', `${kind} は1つだけ作成できます。`));
  }
  if (!project.objects.some((object) => object.kind === 'ashoreArea')) {
    issues.push(issue('warning', 'ashore.missing', '陸上エリアがありません。アプリは安全側として音を止めません。'));
  }
  const lanes = project.objects.filter((object) => object.kind === 'lane');
  const centerlines = project.objects.filter((object) => object.kind === 'channelCenterline');
  const centerlinesById = new Map(centerlines.map((centerline) => [centerline.exportId, centerline]));
  const lanesByCenterline = new Map<string, MapObject[]>();
  for (const lane of lanes) {
    if (lane.laneDirection !== 'along' && lane.laneDirection !== 'against') {
      issues.push(issue('error', 'lane.direction.missing', '向きの無いレーンは安全判定に使われません。中心線と同じ向き/逆を指定してください。', lane));
    }
    // 往路・復路は表示専用。欠けても航行・警告は止まらず、アプリは
    // 「向きが不明な航路」として無彩色で描くため error にはしない。
    if (lane.laneLeg !== 'outbound' && lane.laneLeg !== 'return') {
      issues.push(issue('warning', 'lane.leg.missing', '往路・復路が未設定です。地図では無彩色の帯になり、どちら回りのレーンか読めません。', lane));
    }
    const implicitCenterline = centerlines.length === 1 ? centerlines[0] : undefined;
    const linkedCenterline = lane.centerlineId
      ? centerlinesById.get(lane.centerlineId)
      : implicitCenterline;
    if (!linkedCenterline) {
      issues.push(issue(
        'error',
        lane.centerlineId ? 'lane.centerline.unknown' : 'lane.centerline.missing',
        lane.centerlineId
          ? `基準の航路中心線「${lane.centerlineId}」が見つかりません。`
          : 'レーンに基準の航路中心線を指定してください。',
        lane,
      ));
      continue;
    }
    if (!lane.centerlineId) {
      issues.push(issue('warning', 'lane.centerline.implicit', '中心線が1本なので暫定的に紐付けています。レーンの「基準にする航路中心線」を明示してください。', lane));
    }
    const entries = lanesByCenterline.get(linkedCenterline.exportId) ?? [];
    entries.push(lane);
    lanesByCenterline.set(linkedCenterline.exportId, entries);
    const linkedCenterlinePoints = linkedCenterline.geometry.type === 'polyline'
      ? linkedCenterline.geometry.points
      : [];
    if (linkedCenterlinePoints.length > 0 &&
        polygonPoints(lane).some((point) => !isInsideCenterlineCoverage(point, linkedCenterlinePoints))) {
      issues.push(issue('warning', 'lane.outside.coverage', `レーン頂点が中心線「${linkedCenterline.name || linkedCenterline.exportId}」の端点より外側にあります。その区間では逆走判定が働きません。`, lane));
    }
  }
  for (const [centerlineId, linkedLanes] of lanesByCenterline) {
    for (const direction of ['along', 'against'] as const) {
      const sameDirectionLanes = linkedLanes.filter((lane) => lane.laneDirection === direction);
      if (sameDirectionLanes.length > 1) {
        for (const lane of sameDirectionLanes) {
          issues.push(issue('error', 'lane.direction.duplicate', `中心線「${centerlinesById.get(centerlineId)?.name || centerlineId}」に対して、${direction === 'along' ? '同じ向き' : '逆向き'}のレーンが複数あります。`, lane));
        }
      }
    }
    // 同じ区間の2本が同じ往路・復路になっていると、地図で塗り分けられない。
    // 表示だけの問題なので warning に留める。
    for (const leg of ['outbound', 'return'] as const) {
      const sameLegLanes = linkedLanes.filter((lane) => lane.laneLeg === leg);
      if (sameLegLanes.length > 1) {
        for (const lane of sameLegLanes) {
          issues.push(issue('warning', 'lane.leg.duplicate', `中心線「${centerlinesById.get(centerlineId)?.name || centerlineId}」に対して、${leg === 'outbound' ? '往路' : '復路'}のレーンが複数あります。地図で往路・復路を区別できません。`, lane));
        }
      }
    }
  }
  if (!lanes.length) {
    issues.push(issue('warning', 'lane.count', '航路レーンがありません。逆走判定は中心線からの左右位置へ縮退します。'));
  }
  if (!centerlines.length) {
    issues.push(issue(lanes.length ? 'error' : 'warning', 'centerline.missing', lanes.length ? 'レーンには規定進行方向を決める航路中心線が必要です。' : '航路中心線がありません。アプリは岸から自動導出を試みます。'));
  } else {
    for (const centerline of centerlines) {
      if (!lanesByCenterline.has(centerline.exportId)) {
        issues.push(issue('warning', 'centerline.unused', `航路中心線「${centerline.name || centerline.exportId}」に紐付くレーンがありません。`, centerline));
      }
    }
  }
  for (let first = 0; first < lanes.length; first += 1) {
    for (let second = first + 1; second < lanes.length; second += 1) {
      if (polygonsOverlap(polygonPoints(lanes[first]), polygonPoints(lanes[second]))) {
        issues.push(issue('error', 'lane.overlap', '航路レーンが面で重なっています。重なった領域では規定進行方向を決められません。', lanes[first]));
        issues.push(issue('error', 'lane.overlap', '航路レーンが面で重なっています。重なった領域では規定進行方向を決められません。', lanes[second]));
      }
    }
  }
  const reverseZones = project.objects.filter((object) => object.kind === 'reverse');
  const hasLinkedReverseGuidance = lanes.length > 0 && lanes.every((lane) =>
    Boolean(lane.centerlineId && centerlinesById.has(lane.centerlineId)));
  if (hasLinkedReverseGuidance) {
    for (const reverse of reverseZones) {
      issues.push(issue('warning', 'reverse.legacy.disabled', '明示レーンと航路中心線があるため、この旧「逆走注意エリア」はアプリの警告判定に使われません。削除しても逆走警告はレーン全域で継続します。', reverse));
    }
  } else if (lanes.length >= 2) {
    for (const reverse of reverseZones) {
      const reversePoints = polygonPoints(reverse);
      const hasWideUncoveredArea = reverseZoneSamples(reversePoints).some((sample) => {
        if (lanes.some((lane) => pointInPolygon(sample, polygonPoints(lane)))) return false;
        // 意図した10m程度のレーン間隙(中央から各辺まで約5m)は警告しない。
        return lanes.every((lane) => distanceToPolygonBoundary(sample, polygonPoints(lane)) > 8);
      });
      if (hasWideUncoveredArea) {
        issues.push(issue('warning', 'lane.reverse-zone.uncovered', '逆走注意区域に、レーン間の意図した隙間を超える非判定領域があります。中州などで判定対象外にするなら reverse 区域も外してください。', reverse));
      }
    }
  }
  if (project.bakedCalibration && project.profileVersion === project.importedFrom.profileVersion) {
    issues.push(issue('error', 'calibration.bake.version', '校正差分を焼き込んだため、profileVersion を上げるまで変更適用パッケージを作れません。'));
  }
  const bridges = project.objects.filter((object) => object.kind === 'bridge');
  const bridgesById = new Map(bridges.map((bridge) => [bridge.exportId, bridge]));
  const bridgePiers = project.objects.filter((object) => object.kind === 'bridgePier');
  for (const bridge of bridges) {
    if (!bridgePiers.some((pier) => pier.bridgeId === bridge.exportId)) {
      issues.push(issue('warning', 'bridge.noPier', `橋「${bridge.name || bridge.exportId}」には橋脚がまだありません。アプリは従来の桁の警告を維持します。`, bridge));
    }
  }
  for (const pier of bridgePiers) {
    const pierPoints = polygonPoints(pier);
    if (pier.geometry.type !== 'polygon' || pierPoints.length < 3) {
      issues.push(issue('error', 'bridgePier.geometry', '橋脚は3点以上の外周ポリゴンでなければなりません。', pier));
      continue;
    }
    if (!pier.bridgeId?.trim()) {
      issues.push(issue('error', 'bridgePier.bridgeId.missing', '橋脚には親の橋を指定してください。', pier));
      continue;
    }
    const parent = bridgesById.get(pier.bridgeId);
    if (!parent) {
      issues.push(issue('error', 'bridgePier.bridgeId.unknown', `親の橋「${pier.bridgeId}」が見つかりません。`, pier));
      continue;
    }
    const size = dimensionsMeters(pierPoints);
    if (size.long > maxBridgePierLongSideMeters || size.short < 0.5) {
      issues.push(issue('error', 'bridgePier.size', `橋脚の外接寸法 ${size.long.toFixed(1)}m × ${size.short.toFixed(1)}m が実寸範囲外です。`, pier));
    }
    const parentPoints = pointsOf(parent.geometry);
    const center = centroid(pierPoints);
    if (parentPoints.length >= 3 && !pointInPolygon(center, parentPoints) && distanceToPolygonBoundary(center, parentPoints) > 10) {
      issues.push(issue('warning', 'bridgePier.outsideBridge', '橋脚の重心が親の橋の投影範囲（+10m）外です。親の取り違えを確認してください。', pier));
    }
    if (centerlines.some((centerline) =>
      centerline.geometry.type === 'polyline' &&
      centerlineTouchesOrNearPolygon(centerline.geometry.points, pierPoints, 6))) {
      // 橋脚が航路中心線に近いこと自体は、橋の実形状を正しく描いた結果
      // になる場合がある。検証で座標を修正させず、ランタイムの衝突警告は
      // 維持したまま、適用前確認が必要な警告として残す。
      issues.push(issue('warning', 'bridgePier.overlapsCenterline', '航路中心線が橋脚またはその6m以内を通っています。座標を変更せず、橋下の航路意図と現地通過可否を確認してください。', pier));
    }
    if (pier.verificationStatus === 'aerial_only') {
      issues.push(issue('warning', 'bridgePier.aerialOnly', '航空写真のみの橋脚があります。変更適用前に現地確認結果を説明へ残してください。', pier));
    }
  }
  for (let first = 0; first < bridgePiers.length; first += 1) {
    for (let second = first + 1; second < bridgePiers.length; second += 1) {
      const a = bridgePiers[first];
      const b = bridgePiers[second];
      if (!a.bridgeId || a.bridgeId !== b.bridgeId) continue;
      if (distanceMeters(centroid(polygonPoints(a)), centroid(polygonPoints(b))) < 12) {
        issues.push(issue('warning', 'bridgePier.spanTooNarrow', '同じ橋の橋脚どうしが12m未満です。8+が通れるスパンか確認してください。', a));
      }
    }
  }
  for (const object of project.objects) {
    if (NAVIGABLE_KINDS.has(object.kind) || object.kind === 'ashoreArea' || object.kind === 'mooringArea' || object.kind === 'harborArea' || object.kind === 'turningArea') {
      if (DANGER_BASELINE_KINDS.has(object.kind) || DANGER_POLYGON_KINDS.has(object.kind)) {
        issues.push(issue('error', 'safety.category-separation', '陸上エリア・桟橋エリア・港の中・転回エリア・航路を危険区域に混在させてはいけません。', object));
      }
    }
  }

  // ---- 桟橋エリア ----
  //
  // 区域内で双方が低速なら他艇の警告音が止まる。**広すぎる区域は、
  // 航路を通過する他艇まで静音の対象にする。** ここが安全弁である。
  const mooringAreas = project.objects.filter((object) => object.kind === 'mooringArea');
  for (const area of mooringAreas) {
    const points = polygonPoints(area);
    if (points.length < 3) {
      issues.push(issue('error', 'mooringArea.geometry', '桟橋エリアは3点以上の閉じたポリゴンでなければなりません。', area));
      continue;
    }
    if (hasSelfIntersection(points)) {
      issues.push(issue('error', 'mooringArea.selfIntersection', '桟橋エリアの外周が自己交差しています。内外の判定が定まりません。', area));
    }
    const areaSquareMeters = polygonAreaSquareMeters(points);
    if (areaSquareMeters > maxMooringAreaSquareMeters) {
      issues.push(issue('error', 'mooringArea.tooLarge',
        `桟橋エリアの面積 ${Math.round(areaSquareMeters)}m² が上限 ${maxMooringAreaSquareMeters}m² を超えています。広すぎる区域は、航路を通過する他艇まで静音の対象にします。`, area));
    }
    for (const centerline of centerlines) {
      const centerlinePoints = centerline.geometry.type === 'polyline' ? centerline.geometry.points : [];
      if (centerlinePoints.length < 2) continue;
      if (centerlineTouchesOrNearPolygon(centerlinePoints, points, 0)) {
        issues.push(issue('error', 'mooringArea.overlapsCenterline',
          '桟橋エリアが航路中心線を跨いでいます。航路上の他艇まで静音の対象になります。岸側だけを囲んでください。', area));
        break;
      }
    }
    for (const ashore of project.objects.filter((object) => object.kind === 'ashoreArea')) {
      const ashorePoints = polygonPoints(ashore);
      if (ashorePoints.length >= 3 && polygonsOverlap(points, ashorePoints)) {
        issues.push(issue('warning', 'mooringArea.overlapsAshore',
          '桟橋エリアが陸上エリアと重なっています。陸上判定は全ての音を止めるため、意味が二重になります。', area));
        break;
      }
    }
  }

  // ---- 港の中 ----
  //
  // 発着場所から航路(レーン)の入口までの水面。中では岸・他艇の警告を
  // 控えめにする。**航路へ広がると巡航中の警告まで控えめになる。**
  // レーンと重ならない・中心線を跨がない・面積の上限、の3つが安全弁である。
  for (const area of project.objects.filter((object) => object.kind === 'harborArea')) {
    const points = polygonPoints(area);
    if (points.length < 3) {
      issues.push(issue('error', 'harborArea.geometry', '港の中は3点以上の閉じたポリゴンでなければなりません。', area));
      continue;
    }
    if (hasSelfIntersection(points)) {
      issues.push(issue('error', 'harborArea.selfIntersection', '港の中の外周が自己交差しています。内外の判定が定まりません。', area));
    }
    const areaSquareMeters = polygonAreaSquareMeters(points);
    if (areaSquareMeters > maxHarborAreaSquareMeters) {
      issues.push(issue('error', 'harborArea.tooLarge',
        `港の中の面積 ${Math.round(areaSquareMeters)}m² が上限 ${maxHarborAreaSquareMeters}m² を超えています。沖まで含めると、巡航中の岸・他艇の警告まで控えめになります。`, area));
    }
    for (const lane of lanes) {
      const lanePoints = polygonPoints(lane);
      if (lanePoints.length >= 3 && polygonsOverlap(points, lanePoints)) {
        issues.push(issue('error', 'harborArea.overlapsLane',
          `港の中が航路レーン「${lane.name || lane.exportId}」と重なっています。港の中は航路の入口の手前までにしてください。`, area));
      }
    }
    for (const centerline of centerlines) {
      const centerlinePoints = centerline.geometry.type === 'polyline' ? centerline.geometry.points : [];
      if (centerlinePoints.length < 2) continue;
      if (centerlineTouchesOrNearPolygon(centerlinePoints, points, 0)) {
        issues.push(issue('error', 'harborArea.overlapsCenterline',
          `港の中が航路中心線「${centerline.name || centerline.exportId}」を跨いでいます。航路上の警告まで控えめになります。`, area));
        break;
      }
    }
    const containsMooring = mooringAreas.some((mooring) => {
      const mooringPoints = polygonPoints(mooring);
      return mooringPoints.length >= 3 && pointInPolygon(centroid(mooringPoints), points);
    });
    if (!containsMooring) {
      issues.push(issue('warning', 'harborArea.noMooring',
        '港の中に桟橋エリアが入っていません。発着場所から航路の入口までを囲めているか確認してください。', area));
    }
  }
  // ---- 転回エリア(2026-12-03 利用者決定) ----
  //
  // 艇が向きを変え・休む水面。中では休憩と徐行で岸の音を止め、他艇は当たる
  // 5秒前からだけ鳴らす。**航路へ広がると巡航中の警告まで遅く・少なくなる。**
  // レーンと重ならない・港の中/桟橋エリアと重ならない・面積の上限が安全弁。
  // 航路中心線は端が入るのを認め(霞ヶ浦の中心線は入り江の中で終わる)、
  // 区域を通り抜けるときだけ知らせる。
  const declaredAreas = project.objects.filter((object) => object.kind === 'harborArea' || object.kind === 'mooringArea');
  for (const area of project.objects.filter((object) => object.kind === 'turningArea')) {
    const points = polygonPoints(area);
    if (points.length < 3) {
      issues.push(issue('error', 'turningArea.geometry', '転回エリアは3点以上の閉じたポリゴンでなければなりません。', area));
      continue;
    }
    if (hasSelfIntersection(points)) {
      issues.push(issue('error', 'turningArea.selfIntersection', '転回エリアの外周が自己交差しています。内外の判定が定まりません。', area));
    }
    const areaSquareMeters = polygonAreaSquareMeters(points);
    if (areaSquareMeters > maxTurningAreaSquareMeters) {
      issues.push(issue('error', 'turningArea.tooLarge',
        `転回エリアの面積 ${Math.round(areaSquareMeters)}m² が上限 ${maxTurningAreaSquareMeters}m² を超えています。航路まで含めると、巡航中の岸・他艇の警告まで遅く・少なくなります。`, area));
    }
    for (const lane of lanes) {
      const lanePoints = polygonPoints(lane);
      if (lanePoints.length >= 3 && polygonsOverlap(points, lanePoints)) {
        issues.push(issue('error', 'turningArea.overlapsLane',
          `転回エリアが航路レーン「${lane.name || lane.exportId}」と重なっています。レーンの外の、向きを変える水面だけを囲んでください。`, area));
      }
    }
    for (const declared of declaredAreas) {
      const declaredPoints = polygonPoints(declared);
      if (declaredPoints.length >= 3 && polygonsOverlap(points, declaredPoints)) {
        issues.push(issue('error', 'turningArea.overlapsDeclaredArea',
          `転回エリアが「${declared.name || declared.exportId}」と重なっています。鳴り方の規則が二重になるので、重ねないでください。`, area));
      }
    }
    for (const centerline of centerlines) {
      const centerlinePoints = centerline.geometry.type === 'polyline' ? centerline.geometry.points : [];
      if (centerlinePoints.length < 2) continue;
      const ends = outsideLengthsAtEnds(centerlinePoints, points);
      const startInside = pointInPolygon(centerlinePoints[0], points);
      const endInside = pointInPolygon(centerlinePoints[centerlinePoints.length - 1], points);
      const endEntersOnly = startInside || endInside || (ends !== null &&
        Math.min(ends.fromStart, ends.fromEnd) <= centerlineEndToleranceMeters);
      if (ends !== null && ends.crossings >= 2 && !endEntersOnly) {
        issues.push(issue('warning', 'turningArea.crossesCenterline',
          `航路中心線「${centerline.name || centerline.exportId}」が転回エリアを通り抜けています。中心線の端が入るだけなら問題ありませんが、通り抜ける区間では巡航中の警告も控えめになります。`, area));
      }
    }
  }
  return issues;
}
