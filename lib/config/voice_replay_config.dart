/// 過去の通話の再生のための保存の決まり(トランシーバー要件定義 T7)。
/// 説明の画面にも同じ値を出すので、変えるときは同意の版も上げる。
const voiceReplayKeep = Duration(days: 31);
const voiceReplayMaxBytes = 300 * 1000 * 1000;

/// 説明の内容を変えたら上げる。上げると、次の参加前にもう一度確認する。
const voiceReplayConsentVersion = 1;

/// 話し終わりの知らせは声より先に届くことがあるので、少し待って止める。
const voiceReplayTail = Duration(milliseconds: 400);
