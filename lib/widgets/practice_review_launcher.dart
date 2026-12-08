import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../config/practice_review_config.dart';

/// 部内全員の記録(練習の振り返りの Web ページ)をアプリ内のブラウザで開く。
/// [day] を渡すとその日の全艇の動きを開く。閉じれば元の画面へ戻る。
/// URL を開くだけで、安全経路(判定・提示)には何も触れない。
Future<void> openPracticeReview(BuildContext context, {DateTime? day}) async {
  final messenger = ScaffoldMessenger.of(context);
  final opened = await launchUrl(
    day == null ? Uri.parse(practiceReviewUrl) : practiceReviewDayUri(day),
    mode: LaunchMode.inAppBrowserView,
  );
  if (!opened) {
    messenger.showSnackBar(const SnackBar(
      content: Text('部内全員の記録を開けませんでした。通信を確認してください。'),
    ));
  }
}
