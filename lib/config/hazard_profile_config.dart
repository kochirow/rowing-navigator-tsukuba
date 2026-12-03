/// 共有する固定障害物校正が、どの同梱プリセットを基準にするかを示す。
///
/// 座標差分だけを別バージョンのプリセットへ適用すると危険なため、
/// アプリとFirestoreの双方でversionとSHA-256の完全一致を要求する。
const currentHazardProfileDataVersion = 13;
const currentHazardProfileSha256 =
    '685a476fd2eecb56f5ec341ec53c7b18218982600414502206608a7e7f15fa64';
