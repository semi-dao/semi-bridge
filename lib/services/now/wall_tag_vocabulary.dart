// wall_tag_vocabulary.dart
// [2026-12-18 Blue 令] 標籤系統單一真相源詞表。
// 背景：此刻牆六欄輪播＝靠標籤抓料。Blue 拍板：
//   ① 以後不手動貼標——向量庫頁「重新整理標籤」一鍵按規則全庫重貼
//   ② 灰區檔案收進向量庫頁標籤列表第 8 頁「灰區歸屬」，人工點選歸屬後
//      自動貼標、逐日清掉灰區頁
//   ③ 第7類＝純機器檔（程式碼/設定/封裝），永不進此刻牆六欄輪播
// 本檔是七個標籤詞＋第7類副檔名＋灰區副檔名的唯一真相源；
// 任何端（貼標引擎/牆選材/ vault UI）一律 import 此處，禁各自硬編碼。

/// 六大房 → 標籤詞（牆欄位輪播抓料用的詞）。鍵＝room 真相源鍵。
const Map<String, String> kWallRoomTagWords = {
  'stream': '水流',
  'doors': '門',
  'pendulums': '鐘擺',
  'heartMind': '心腦',
  'fraile': '靈魂',
  'bridges': '橋',
};

/// 第7類標籤詞——不輪播（Blue 令：非人類常看檔案類）。
const String kCodeTagWord = '程式碼';

/// 標籤詞反查房鍵（牆選材吃 tags 時用）。'程式碼'/灰區/自訂標籤回 null。
String? wallRoomKeyOfTag(String tag) {
  for (final e in kWallRoomTagWords.entries) {
    if (e.value == tag) return e.key;
  }
  return null;
}

/// 第7類副檔名（純機器檔：程式碼/設定/封裝/暫存/日志）。
/// 命中＝貼「程式碼」標籤，牆六欄永不顯示。
const Set<String> kCodeFileExts = {
  '.dart', '.py', '.js', '.ts', '.jsx', '.tsx', '.swift', '.go', '.rs',
  '.java', '.kt', '.c', '.cc', '.cpp', '.h', '.hpp', '.m', '.mm',
  '.json', '.jsonl', '.yaml', '.yml', '.toml', '.lock', '.xml',
  '.sh', '.bash', '.zsh', '.sql', '.css', '.scss', '.php', '.rb', '.pl',
  '.ipynb', '.gradle', '.cfg', '.ini', '.proto', '.tf', '.log',
  '.so', '.dylib', '.class', '.jar', '.whl', '.mod', '.sum',
  '.pbxproj', '.storyboard', '.xib', '.entitlements', '.xcconfig',
  '.modulemap', '.pch', '.service', '.conf', '.patch', '.rej',
  '.bak', '.tmp', '.gitignore', '.plist',
};

/// 灰區副檔名（Blue 拍板：灰區留六欄之外人工歸屬，第8頁清單）。
/// 判序：先第7類 → 再六欄路徑語意規則 → 都命中不了且 ext 在此表＝灰區。
const Set<String> kGrayZoneExts = {
  '.html', '.htm', '.csv', '.xlsx', '.xls', '.db',
  '.spz', '.usdz', '.glb', '.svg',
};

/// 貼標判定（純函數，引擎與 UI 共用）：
/// 回傳該檔案的「系統標籤詞」：六欄詞／'程式碼'／null（null＝灰區或待判）。
/// [roomOf] 呼叫端注入 classifyRoomForWall 結果（避免本檔依賴路徑規則檔）。
String? systemTagFor({
  required String lowerExt,
  required String? roomOf,
}) {
  if (kCodeFileExts.contains(lowerExt)) return kCodeTagWord;
  if (roomOf != null) return kWallRoomTagWords[roomOf];
  return null; // 灰區/未知
}
