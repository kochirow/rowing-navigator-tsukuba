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

/// 現在の対地進路から目標点への補正角の絶対値がこの値以上なら、案内矢印を赤にする。
const courseSevereHeadingDegrees = 45.0;

/// 桜川の模擬逸脱2,138件で、境界の3秒以上前に赤を出した割合は52%から80%に上昇。
/// 大きな補正が必要なときは10秒先、角度が小さくても4秒先までの境界到達を拾う。
const courseEarlyCorrectionDegrees = 20.0;
const courseEarlyBoundarySeconds = 10.0;
const courseImmediateBoundarySeconds = 4.0;
