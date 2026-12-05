import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../config/practice_review_config.dart';
import 'map_menu_sheet.dart';

/// メニューの「練習の振り返り」。自動回収したログを Web ページで見る。
///
/// アプリ内のブラウザで開き、閉じれば地図へ戻る。URL を開くだけで、
/// 安全経路(判定・提示)には何も触れない。
MapMenuAction practiceReviewMenuAction(BuildContext context,
    {String? section}) {
  return MapMenuAction(
    icon: Icons.slow_motion_video_outlined,
    title: '練習の振り返り',
    subtitle: '全員の動きの再生・競技の数字・安全の確認',
    section: section,
    onTap: () async {
      final messenger = ScaffoldMessenger.of(context);
      final opened = await launchUrl(
        Uri.parse(practiceReviewUrl),
        mode: LaunchMode.inAppBrowserView,
      );
      if (!opened) {
        messenger.showSnackBar(const SnackBar(
          content: Text('練習の振り返りを開けませんでした。通信を確認してください。'),
        ));
      }
    },
  );
}
