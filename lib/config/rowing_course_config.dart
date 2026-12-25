/// 一人称表示専用の案内線（設計原則 1.1〜1.4）。
/// 狭所の片側幅12.5mの半分程度の間隔でレーンの断面を拾う。
const courseSampleMeters = 6.0;

/// 5m/sで従来の13秒予測（65m）を収める。3D表示時は判定後に線の描画範囲を延ばす。
const courseForwardSamples = 12;
const courseRearSamples = 7;

/// レート20で2ストローク先。練習時の3〜5m/sで18〜30m先を目標にする。
/// 端部では最低2断面（12m）の見通しを確保する。
const courseLookaheadSeconds = 6.0;
const courseMinimumSamples = 2;

/// 片側レーンの中央半分を目安にする。通常幅15〜20mで片側3.75〜5m。
/// 測位誤差が大きいときは、その範囲内のずれを許す。
const courseHalfBandFraction = 0.25;

/// 青い点線（対地進路）と目標方位の実角。画面の遠近や倍率にかかわらず同じ値を使う。
/// 針路良好のときだけ、左右0.5度以内の矢印を緑で示す。
const courseAlignedHeadingDegrees = 0.5;

/// 銭亀橋下流の1×の再生で、横距離約13m、補正角17.5度の時点から赤を出す。
const courseCautionHeadingDegrees = 10.0;
const courseSevereHeadingDegrees = 17.5;

/// 小さな補正角でも、直進したとき4秒以内に自レーンの境界へ届けば赤を出す。
const courseImmediateBoundarySeconds = 4.0;
