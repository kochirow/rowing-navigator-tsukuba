import 'package:flutter/material.dart';

import '../../../widgets/practice_review_launcher.dart';
import 'map_menu_sheet.dart';

/// メニューの「部内全員の記録」。自動回収したログを Web ページ(練習の振り返り)で見る。
///
/// 自分の「練習記録」と分かるよう、名前で誰の記録かを言う(2026-12-08 利用者)。
/// アプリ内のブラウザで開き、閉じれば地図へ戻る。
MapMenuAction practiceReviewMenuAction(BuildContext context,
    {String? section}) {
  return MapMenuAction(
    icon: Icons.slow_motion_video_outlined,
    title: '部内全員の記録',
    subtitle: '動きの再生・競技の数字・安全の確認',
    section: section,
    onTap: () => openPracticeReview(context),
  );
}
