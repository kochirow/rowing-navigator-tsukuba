import 'package:flutter_test/flutter_test.dart';
import 'package:rowing_navigator/config/practice_review_config.dart';

void main() {
  test('その日のページは端末の時刻の日付で開く', () {
    expect(practiceReviewDayUri(DateTime(2026, 12, 5, 6, 35)).toString(),
        '$practiceReviewUrl#/day/2026-12-05');
    expect(practiceReviewDayUri(DateTime(2026, 1, 9, 23, 59)).toString(),
        '$practiceReviewUrl#/day/2026-01-09');
  });
}
