// file_classifier.dart
// [教練 Agent 2026-07-28] 六大房間檔案分類規則引擎
//
// 設計文件：vector-db-brain-fusion-design.md §二
//
// 兩層分類：
// 1. 檔案類型規則（優先級 1 — 快速，純規則）
// 2. 內容分析（優先級 2 — 本地 Gemma，可覆蓋類型分類）
//
// 無孤兒原則：任何檔案都必須歸入一個房間，無法判斷 → 橋

/// 六大房間（與 BrainRoom enum 對齊）
enum FileRoom {
  stream,      // 🌊 水流軌跡 — 日常流動與能量變化
  doors,       // 🚪 門的紀錄 — 機會、選擇、轉折點
  pendulums,   // 🔔 擺錘警報 — 內在張力、壓力
  heartMind,   // 💗 心腦對話 — 理性與感受的交會
  fraile,      // ✨ 靈魂頻率 — 價值觀、直覺、美感
  bridges,     // 🌉 跨島連結 — 工具、方法、連接
}

/// 房間定義（tooltip 用）
extension FileRoomDef on FileRoom {
  String get label {
    switch (this) {
      case FileRoom.stream: return '水流軌跡';
      case FileRoom.doors: return '門的紀錄';
      case FileRoom.pendulums: return '擺錘警報';
      case FileRoom.heartMind: return '心腦對話';
      case FileRoom.fraile: return '靈魂頻率';
      case FileRoom.bridges: return '跨島連結';
    }
  }

  String get icon {
    switch (this) {
      case FileRoom.stream: return '🌊';
      case FileRoom.doors: return '🚪';
      case FileRoom.pendulums: return '🔔';
      case FileRoom.heartMind: return '💗';
      case FileRoom.fraile: return '✨';
      case FileRoom.bridges: return '🌉';
    }
  }

  String get definition {
    switch (this) {
      case FileRoom.stream:
        return '日常流動與能量變化 — 持續在發生的事';
      case FileRoom.doors:
        return '機會出現、進入、錯過 — 選擇和轉折點';
      case FileRoom.pendulums:
        return '內在張力、壓力、比較 — 需要警覺的東西';
      case FileRoom.heartMind:
        return '理性與感受的交會 — 思考和感受的記錄';
      case FileRoom.fraile:
        return '發光、判斷、共振 — 價值觀和直覺';
      case FileRoom.bridges:
        return '主動連結、奇異連結、時序共振 — 工具和方法';
    }
  }

  /// 顏色碼（與 brain_canvas.dart 房間色碼對齊）
  int get colorValue {
    switch (this) {
      case FileRoom.stream: return 0xFF4ECDC4;
      case FileRoom.doors: return 0xFFFFD700;
      case FileRoom.pendulums: return 0xFFB388FF;
      case FileRoom.heartMind: return 0xFFFF6B9D;
      case FileRoom.fraile: return 0xFF66BB6A;
      case FileRoom.bridges: return 0xFF4A9EFF;
    }
  }
}

/// 分類結果
class ClassificationResult {
  final FileRoom room;
  final double confidence;  // 0.0 - 1.0
  final String reason;      // 為什麼這樣分類

  const ClassificationResult({
    required this.room,
    required this.confidence,
    required this.reason,
  });

  bool get isLowConfidence => confidence < 0.5;
}

/// 來源類型
enum SourceType {
  imported,    // 使用者手動匯入
  system,      // App 自動產生（對話歷史、專案存檔、工作流存檔）
  agent,       // Agent 運作產生（程式碼修改、分析結果、截圖）
}

/// 六大房間檔案分類引擎
///
/// 兩層分類策略：
/// 1. 依檔案類型（快速規則， confidence = 0.7）
/// 2. 依內容分析（本地 Gemma， confidence = 0.85+，可覆蓋類型分類）
///
/// 無孤兒原則：無法判斷 → 橋，confidence = 0.3
class FileClassifier {
  FileClassifier._();
  static final FileClassifier instance = FileClassifier._();

  /// 檔案類型 → 房間的快速規則表
  static const Map<String, FileRoom> _typeRules = {
    // 專案檔 → 門
    '.bridge-project': FileRoom.doors,
    '.door': FileRoom.doors,
    // 工作流 → 橋
    '.bridge-workflow': FileRoom.bridges,
    // Skill → 橋
    // (SKILL.md 用檔名匹配，不在此表)
    // 程式碼 → 橋
    '.py': FileRoom.bridges,
    '.dart': FileRoom.bridges,
    '.js': FileRoom.bridges,
    '.ts': FileRoom.bridges,
    '.sh': FileRoom.bridges,
    '.bash': FileRoom.bridges,
    '.yaml': FileRoom.bridges,
    '.yml': FileRoom.bridges,
    // 圖片 → 靈魂頻率
    '.jpg': FileRoom.fraile,
    '.jpeg': FileRoom.fraile,
    '.png': FileRoom.fraile,
    '.webp': FileRoom.fraile,
    '.heic': FileRoom.fraile,
    '.gif': FileRoom.fraile,
    '.svg': FileRoom.fraile,
    // 影片 → 靈魂頻率
    '.mp4': FileRoom.fraile,
    '.mov': FileRoom.fraile,
    '.avi': FileRoom.fraile,
    '.mkv': FileRoom.fraile,
    // 音訊 → 水流
    '.mp3': FileRoom.stream,
    '.wav': FileRoom.stream,
    '.m4a': FileRoom.stream,
    '.flac': FileRoom.stream,
    // 文件筆記 → 心腦
    '.md': FileRoom.heartMind,
    '.txt': FileRoom.heartMind,
    // 文檔 → 心腦
    '.pdf': FileRoom.heartMind,
    '.docx': FileRoom.heartMind,
    '.doc': FileRoom.heartMind,
    '.rtf': FileRoom.heartMind,
    // 資料檔 → 水流
    '.csv': FileRoom.stream,
    '.xlsx': FileRoom.stream,
    '.xls': FileRoom.stream,
    '.db': FileRoom.stream,
    '.sqlite': FileRoom.stream,
    // 設定檔 → 橋
    '.env': FileRoom.bridges,
    '.config': FileRoom.bridges,
    '.plist': FileRoom.bridges,
    '.toml': FileRoom.bridges,
    '.ini': FileRoom.bridges,
    // 對話歷史 → 水流
    '.conversation': FileRoom.stream,
    '.chat': FileRoom.stream,
    // 記憶檔 → 心腦
    '.memory': FileRoom.heartMind,
    '.brain-memory': FileRoom.heartMind,
    // 暫存檔 → 水流
    '.tmp': FileRoom.stream,
    '.cache': FileRoom.stream,
    '.log': FileRoom.stream,
    // 壓縮檔 → 橋
    '.zip': FileRoom.bridges,
    '.tar': FileRoom.bridges,
    '.gz': FileRoom.bridges,
    '.7z': FileRoom.bridges,
    // JSON → 橋（工作流/設定）
    '.json': FileRoom.bridges,
  };

  /// [小葵 2026-12-12 刀一] 路徑段語意層 —— 照抄記憶線已驗證語意規則，不發明。
  /// 語法來源：
  /// - pendulums 關鍵詞＝now/wall_room_classifier.dart 鐘擺規則（提醒/待辦/截止/
  ///   todo/remind/alert/watchdog/看門狗/雷達/radar/哨/sentinel）
  ///   ＋ Blue 工單補字（警報/倒數/時程）。
  /// - doors 關鍵詞＝wall_room_classifier.dart 門規則（計畫/plan/草案/筆記/note/
  ///   提案/proposal/標案/投標/補助/作戰室/策劃室/planning/規格/spec/sop/bamboo/竹）
  ///   ＋ Blue 工單補字（招標/報價）。
  /// 優先級：路徑語意(0.9) > 內容關鍵字(0.6) > 副檔名(0.4) > 無孤兒兜底(0.3)。
  /// 關鍵字表實作見下方 _pendSemanticsRe / _doorsSemanticsRe（字形邊界版）。
  ///
  /// [小葵 2026-12-13 刀四二A] Blue 判詞修正——「門＝展開中的計劃＋其過程證據」。
  /// 刀四「媒體一律退出路徑語意」太粗：落在計劃名下路徑的照片是計劃的
  /// 過程證據（農場日記巡查照、竹構施工照），照片也進門。門詞分兩級：
  ///   - 計劃名（作戰室/策劃室/竹構/bamboo/工程施工/現況紀錄/照片紀錄）
  ///     → 全 asset_kind 生效（含 image/video/audio）；
  ///   - 泛用詞（計畫/草案/筆記/規格/note/spec…）→ 只對非媒體生效——
  ///     「W09_P5_下週計畫.png」是 IG 成品圖不是計劃文件，檔名帶「計畫」
  ///     不該進門（刀一 3054 張照片灌門的病根＝泛用詞對媒體生效）。
  /// 非計劃路徑的普通照片維持 fraile（美感歸類不被資料夾主題綁架）。
  /// [刀四] 病2/病3——快取與依賴樹黑名單照舊短路，見 _pathBlacklistRe。

  /// 檔名匹配規則（特殊檔名，不依副檔名）
  static const Map<String, FileRoom> _nameRules = {
    'SKILL.md': FileRoom.bridges,
    'skill-': FileRoom.bridges,  // prefix match
    'README.md': FileRoom.heartMind,
    'CHANGELOG.md': FileRoom.stream,
  };

  /// 內容關鍵字 → 房間覆蓋規則
  static const Map<FileRoom, List<String>> _contentKeywords = {
    FileRoom.doors: [
      '決策', '選擇', '計畫', '计划', '机会', '機會', '轉折', '转折',
      '要不要', '方案', '下一步', '計劃書', '计划书', 'proposal',
      'decision', 'choice', 'plan', 'roadmap', 'milestone',
    ],
    FileRoom.pendulums: [
      '壓力', '压力', '焦慮', '焦虑', '衝突', '冲突', '緊張', '紧张',
      '比較', '比较', '擔心', '担心', '恐懼', '恐惧', '挫折',
      'stress', 'anxiety', 'conflict', 'worry', 'fear', 'frustrated',
    ],
    FileRoom.fraile: [
      '價值觀', '价值观', '直覺', '直觉', '美感', '理念', '信念',
      '意義', '意义', '使命', '願景', '愿景', '共振',
      'value', 'intuition', 'aesthetic', 'philosophy', 'mission', 'vision',
    ],
    FileRoom.heartMind: [
      '反思', '回顧', '回顾', '教訓', '教训', '感想', '體會', '体会',
      '心情', '感受', '思考', '領悟', '领悟',
      'reflect', 'review', 'lesson', 'feeling', 'thought', 'realization',
    ],
  };

  /// 分類檔案（純規則，不含本地模型分析）
  ///
  /// [fileName] — 檔名（含副檔名）
  /// [fileExt] — 副檔名（含 .，小寫）
  /// [contentText] — 檔案文字內容（可為 null，文字類檔案才會有）
  /// [projectId] — 如果是專案裡的檔案，專案 ID（不影響分類，但記錄關聯）
  /// [absolutePath] — [小葵 2026-12-12 刀一] 絕對路徑（folder_root 拼 file_path），
  ///   供路徑段語意層比對
  ClassificationResult classify({
    required String fileName,
    required String fileExt,
    String? contentText,
    String? projectId,
    String? absolutePath,
  }) {
    // Step 0: [刀一] 路徑段語意（最高優先 — 記憶線同款規則，confidence = 0.9）
    // [刀四 病2/3] 路徑黑名單（瀏覽器 profile/依賴樹）短路下放，
    // 由副檔名層接手（不入事件房）。
    // [刀四二A] 媒體短路拆掉——計劃名路徑的照片/影片照走語意層（門＝
    // 展開中的計劃＋其過程證據）；泛用詞對媒體不觸發（_isMediaExt
    // 查驗在 _analyzePath 內做門檻分級）。
    if (absolutePath != null && absolutePath.isNotEmpty) {
      if (isBlacklistedPath(absolutePath)) {
        // 黑名單路徑：跳過路徑語意層，直落內容/副檔名層。
      } else {
        final pathRoom = _analyzePath(absolutePath, fileExt: fileExt);
        if (pathRoom != null) {
          return ClassificationResult(
            room: pathRoom,
            confidence: 0.9,
            reason: '路徑語意命中 → ${pathRoom.label}',
          );
        }
      }
    }

    // Step 1: 檔名匹配（明確規則，confidence = 0.9）
    for (final entry in _nameRules.entries) {
      if (fileName == entry.key || fileName.startsWith(entry.key)) {
        return ClassificationResult(
          room: entry.value,
          confidence: 0.9,
          reason: '檔名匹配: $fileName → ${entry.value.label}',
        );
      }
    }

    // Step 2: 內容關鍵字分析（優先級次之 — 先於副檔名，confidence = 0.6）
    // [刀四 病2/3] 黑名單路徑也不做內容覆蓋——依賴庫英文文件/瀏覽器殘骸
    // 的 content 極易誤觸內容關鍵字（老 0.6 分類的成因之一），一律下放副檔名層。
    final blacklisted =
        absolutePath != null && isBlacklistedPath(absolutePath);
    if (!blacklisted && contentText != null && contentText.isNotEmpty) {
      final contentRoom = _analyzeContent(contentText);
      if (contentRoom != null) {
        return ClassificationResult(
          room: contentRoom,
          confidence: 0.6,
          reason: '內容關鍵字 → ${contentRoom.label}',
        );
      }
    }

    // Step 3: 副檔名規則（純副檔名 = 弱證據，confidence = 0.4）
    final typeRoom = _typeRules[fileExt];
    if (typeRoom == null) {
      // 未知副檔名 → 橋（無孤兒原則）
      return ClassificationResult(
        room: FileRoom.bridges,
        confidence: 0.3,
        reason: '未知副檔名 $fileExt → 跨島連結（無孤兒原則）',
      );
    }
    return ClassificationResult(
      room: typeRoom,
      confidence: 0.4,
      reason: '純檔案類型: $fileExt → ${typeRoom.label}',
    );
  }

  /// [刀一] 路徑段語意分析 — 掃整條路徑（資料夾段＋檔名）找語意關鍵字。
  /// 命中回傳房間；無命中回傳 null（下放到內容/副檔名層）。
  /// 英文關鍵字走字形邊界（word boundary）比對，防 inspection⊃spec 類假命中；
  /// 中文 keyword 字串比對照抄 wall_room_classifier.dart 原樣。
  ///
  /// [刀四二A] 門詞分兩級（Blue：「門＝展開中的計劃＋其過程證據」）：
  /// - [刀一] pendulums 詞全部是系統任務語（提醒/雷達/哨兵），不涉媒體
  ///   歧義，全 kind 照走（DB 實況 0 筆媒體命中，非黑名單）。
  /// - [刀四二A] doors 拆兩表：_doorsPlanSemanticsRe（計劃名，全 kind——
  ///   作戰室/竹構/bamboo/工程施工/現況紀錄下的照片是計劃過程證據，進門）
  ///   ＋_doorsGenericSemanticsRe（泛用詞，非媒體 only——
  ///   「W09_P5_下週計畫.png」IG 成品圖不因檔名帶「計畫」進門）。
  static final RegExp _pendSemanticsRe = RegExp(
    r'提醒|待辦|截止|警報|倒數|時程|看門狗|雷達|哨|'
    r'today[-_]?tasks|todo|remind(?:er)?|alert|watchdog|radar|sentinel',
    caseSensitive: false,
  );

  /// [刀四二A] 計劃名表——具名計劃段（資料夾名／專案名），全 asset_kind
  /// 生效。詞源＝刀一 doors 詞表刪去泛用詞＋Blue 判詞的「計劃」外延：
  /// 現況紀錄/照片紀錄＝農場日記計劃（以勒小日子巡查照）的產物目錄。
  static final RegExp _doorsPlanSemanticsRe = RegExp(
    r'作戰室|作战室|策劃室|策划室|竹構|竹构|工程施工|現況紀錄|現况紀錄|現況记录|'
    r'\bbamboo\b|\b03_工程施工\b',
    caseSensitive: false,
  );

  /// [刀四二A] 泛用詞表——非媒體 only。這些詞出現在路徑段時，對文件成立
  /// （工法筆記.md/報價單.pdf），對照片/影片不成立（檔名主題≠計劃證據）。
  /// 維持刀一寬口徑：刀四只縮媒體，文件側零變動。
  static final RegExp _doorsGenericSemanticsRe = RegExp(
    r'計畫|计划|計劃|提案|標案|招標|投標|報價|補助|草案|筆記|規格|竹|'
    r'\bnotes?\b|\bproposal\b|\bplans?\b|\bplanning\b|\bspecs?\b|\bsop\b',
    caseSensitive: false,
  );

  /// [刀四二A] 媒體副檔名判定（門詞分級用）。與 needsVisionAnalysis 的
  /// 圖片/影片表對齊＋音訊三檔（刀一詞表對 .mp3/.wav/.m4a 生效的範圍）。
  static bool _isMediaExt(String fileExt) {
    return const {
      '.jpg', '.jpeg', '.png', '.webp', '.heic', '.gif', '.svg',
      '.mp4', '.mov', '.avi', '.mkv',
      '.mp3', '.wav', '.m4a', '.flac',
    }.contains(fileExt);
  }

  FileRoom? _analyzePath(String path, {String fileExt = ''}) {
    final p = path.replaceAll('\\\\', '/');
    final media = _isMediaExt(fileExt);
    // pendulums 先於 doors（與 wall_room_classifier.dart 規則順序一致）
    if (_pendSemanticsRe.hasMatch(p)) return FileRoom.pendulums;
    // [刀四二A] 計劃名全 kind 生效；泛用詞只對非媒體生效。
    if (_doorsPlanSemanticsRe.hasMatch(p)) return FileRoom.doors;
    if (!media && _doorsGenericSemanticsRe.hasMatch(p)) return FileRoom.doors;
    return null;
  }

  /// [小葵 2026-12-12 刀四 病2/病3] 路徑黑名單——瀏覽器殘骸與依賴樹。
  ///
  /// 病2（快取垃圾入鐘擺房）：docs/money/shopee-radar/browser-profile/** 是
  /// Playwright/Chrome 的 profile 目錄（Cache、LOCK、.db-journal、
  /// GPUPersistentCache、IndexedDB leveldb…），因路徑含「radar/哨」被吸進
  /// pendulums（295 筆）。「雷達＝警戒」語意對機器殘骸毫無意義。
  /// 病3（第三方依賴入門房）：semidao-contracts/lib/openzeppelin-contracts/**
  /// （997 筆 .sol/.md）因路徑含「contracts/提案類詞」進 doors——vendored
  /// 依賴不是我們的事件。
  ///
  /// 命中即短路：跳過路徑語意層（也不做內容層覆蓋——依賴庫的英文文件
  /// 極易誤觸內容關鍵字），直落副檔名層歸 bridges/technical。
  ///
  /// 與 AssetSandbox.defaultExcludedDirs（掃描層排除，不索引）和
  /// VectorSketchService.isJunkFolder（素描層）分工：
  /// - 掃描層管「要不要進圖書館」（node_modules 等已排除）；
  /// - 本層管「進了圖書館的殘骸不進事件房」——browser-profile 不是整個目錄
  ///   都該排除（雷達任務自身的 md 報告在上一層），但底下的 profile 殘骸
  ///   不該按語意分房。雙層各司其職，單一真相源在各自層內。
  static final RegExp _pathBlacklistRe = RegExp(
    r'browser-profile|node_modules|\.pub-cache|openzeppelin-contracts|forge-std|'
    r'/Cache/|GPUPersistentCache|\.db-journal|/LOCK$|/leveldb/|Code Cache',
    caseSensitive: false,
  );

  /// [刀四] 路徑黑名單判定（供 classify 與重分類腳本共用）。
  static bool isBlacklistedPath(String path) {
    final p = path.replaceAll('\\', '/');
    return _pathBlacklistRe.hasMatch(p);
  }

  /// 分析文字內容，回傳覆蓋的房間（或 null 如果不覆蓋）
  FileRoom? _analyzeContent(String text) {
    final lowerText = text.toLowerCase();
    final scores = <FileRoom, int>{};

    for (final entry in _contentKeywords.entries) {
      var score = 0;
      for (final keyword in entry.value) {
        if (lowerText.contains(keyword.toLowerCase())) {
          score++;
        }
      }
      if (score > 0) {
        scores[entry.key] = score;
      }
    }

    if (scores.isEmpty) return null;

    // 取最高分的房間
    final sorted = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return sorted.first.key;
  }

  /// 判斷檔案是否需要內容分析
  bool needsContentAnalysis(String fileExt) {
    return const ['.md', '.txt', '.pdf', '.docx', '.json'].contains(fileExt);
  }

  /// 判斷檔案是否為圖片/影片（需要 vision 模型解析）
  bool needsVisionAnalysis(String fileExt) {
    return const [
      '.jpg', '.jpeg', '.png', '.webp', '.heic', '.gif', '.svg',
      '.mp4', '.mov', '.avi', '.mkv',
    ].contains(fileExt);
  }

  /// 判斷檔案是否可做向量嵌入（文字類）
  bool canEmbedText(String fileExt) {
    return const ['.md', '.txt', '.pdf', '.docx', '.json'].contains(fileExt);
  }
}
