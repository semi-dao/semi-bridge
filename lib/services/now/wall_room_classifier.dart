// wall_room_classifier.dart
// [2026-12-08 六房欄位化·刀1] 此刻牆材料歸房純函數（Blue 定案：每頁六欄一欄一房）
// 規格案卷：作戰室/BRIDGE/此刻牆六房欄位化-v0.md
//
// 鐵則：純函數零 IO、確定性（同路徑永遠同房）、規則順序即優先序。
// 房名沿用 BrainRoom 語義（stream/doors/pendulums/heartMind/fraile/bridges），
// 不發明第七房。歸不進任何房 → 預設 bridges（橋＝文書類其他，Blue 表第4類）。

/// 路徑/檔名 → 房間。規則由特殊到一般，先命中先贏。
/// [path] 絕對或相對路徑皆可；[ext] 小寫副檔名（無點）；[source] 來源標記
/// （'mobile'=手機上傳通道）。
String classifyRoomForWall(String path, {String ext = '', String source = ''}) {
  // 大寫化做關鍵字比對（路徑可能中英混雜）；保留原樣給 memories 段直取。
  final p = path.replaceAll('\\', '/');
  final lower = p.toLowerCase();

  // ——規則0 memories/<房>/ 目錄直取（App 記憶系統已歸好房，最高權）
  final mem = RegExp(r'/memories/([a-zA-Z]+)/').firstMatch(lower);
  if (mem != null) {
    const known = {
      'stream', 'doors', 'pendulums', 'heartmind', 'fraile', 'bridges'
    };
    final r = mem.group(1)!;
    if (r == 'heartmind') return 'heartMind';
    if (known.contains(r)) return r;
  }

  // ——規則1 手機上傳圖 → 水流（生活照片語義）
  if (ext == 'jpg' || ext == 'jpeg' || ext == 'png' || ext == 'heic' || ext == 'webp') {
    if (source == 'mobile') return 'stream';
    if (lower.contains('農場') || lower.contains('farm') ||
        lower.contains('照片') || lower.contains('photo') ||
        lower.contains('dcim')) {
      return 'stream';
    }
    if (lower.contains('帳單') || lower.contains('估價') ||
        lower.contains('invoice') || lower.contains('receipt') ||
        lower.contains('任務') || lower.contains('task')) {
      return 'doors';
    }
    // 下載/主動入庫圖 → 橋
    return 'bridges';
  }

  // ——規則2 網頁類：bamboo/VR/three.js → 門；其餘網頁 → 橋
  if (ext == 'html' || ext == 'htm' || ext == 'usdz' || ext == 'glb') {
    if (lower.contains('bamboo') || lower.contains('竹') ||
        lower.contains('vr') || lower.contains('three')) {
      return 'doors';
    }
    return 'bridges';
  }

  // ——規則3 文字類：由特殊到一般
  // 靈魂：夢境/反思/禱告/聖經/安靜時刻
  if (lower.contains('dream') || lower.contains('夢境') ||
      lower.contains('reflection') || lower.contains('反思') ||
      lower.contains('prayer') || lower.contains('禱') ||
      lower.contains('bible') || lower.contains('聖經') ||
      lower.contains('quiet-time') || lower.contains('安靜')) {
    return 'fraile';
  }
  // 鐘擺：提醒/待辦/截止/警報/巡檢看門狗
  if (lower.contains('提醒') || lower.contains('待辦') || lower.contains('截止') ||
      lower.contains('today-tasks') || lower.contains('todo') ||
      lower.contains('remind') || lower.contains('alert') ||
      lower.contains('watchdog') || lower.contains('看門狗') ||
      lower.contains('雷達') || lower.contains('radar') ||
      lower.contains('哨') || lower.contains('sentinel')) {
    return 'pendulums';
  }
  // 心腦：對話紀錄/專訪/記憶（非 memories 目錄的對話類）
  if (lower.contains('conversation') || lower.contains('對話') ||
      lower.contains('專訪') || lower.contains('interview') ||
      lower.contains('chat')) {
    return 'heartMind';
  }
  // 門：計畫/草案/筆記/提案/標案/作戰室/策劃室/規格/工作流
  if (lower.contains('計畫') || lower.contains('计划') || lower.contains('plan') ||
      lower.contains('草案') || lower.contains('筆記') || lower.contains('note') ||
      lower.contains('提案') || lower.contains('proposal') ||
      lower.contains('標案') || lower.contains('投標') || lower.contains('補助') ||
      lower.contains('作战室') || lower.contains('作戰室') ||
      lower.contains('策劃室') || lower.contains('planning') ||
      lower.contains('規格') || lower.contains('spec') ||
      lower.contains('sop') || lower.contains('bamboo') || lower.contains('竹')) {
    return 'doors';
  }
  // 水流：日記/發文/拾穗/IG/生活流/農場日結
  if (lower.contains('日記') || lower.contains('diary') ||
      lower.contains('發文') || lower.contains('ig_') || lower.contains('-ig') ||
      lower.contains('拾穗') || lower.contains('glean') ||
      lower.contains('daily') || lower.contains('日更') || lower.contains('日結') ||
      lower.contains('flow') || lower.contains('簡訊')) {
    return 'stream';
  }
  // 書籍 → 橋（Blue 12-08 拍板：書籍資料放橋）
  if (lower.contains('book') || lower.contains('書籍') ||
      lower.contains('讀書') || lower.contains('pdf')) {
    return 'bridges';
  }
  // 預設落橋＝文書類其他（Blue 表第4類）
  return 'bridges';
}

/// 牆端六欄順序（版面真相源：案卷 v0）
const kWallRoomColumns = [
  'stream', 'doors', 'pendulums', 'heartMind', 'fraile', 'bridges'
];

/// 房間顯示名（人話，內部語法永不示人原則下房間名本身就是產品語彙）
const kWallRoomLabels = {
  'stream': '水流',
  'doors': '門',
  'pendulums': '鐘擺',
  'heartMind': '心腦',
  'fraile': '靈魂',
  'bridges': '橋',
};
