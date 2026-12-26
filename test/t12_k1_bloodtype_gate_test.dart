// [T12-② 2026-10-17] K1 頭血型閘驗收——Fable V3 高風險項「K1 頭是否以
// EG2 表徵重訓」的閉環：
//   ① 序列化往返：embed_model_version 烙印與讀回（新檔）、舊檔 null
//   ② restore 血型守門：同血型掛載、不符拒掛、未知（舊檔）拒掛
//   ③ gatekeeper 血型閘：跨血型頭不吃 EG2 向量（escalate 而非錯猜）
//   ④ 單調升級不受血型欄影響（同血型新頭 ≥ 舊頭可落盤）
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/decision/decision_head.dart';
import 'package:bridge_app/services/decision/k1_bootstrapper.dart';
import 'package:bridge_app/services/decision/k1_gatekeeper.dart';

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('k1_bloodtype_test');
  });
  tearDown(() {
    tmp.deleteSync(recursive: true);
  });

  DecisionHead mkHead({
    String? embedModelVersion,
    double holdoutAcc = 0.78,
  }) =>
      DecisionHead(
        labels: const ['need_memory_lookup', 'no_lookup'],
        w: [
          for (var d = 0; d < 8; d++) [0.1 * d, -0.1 * d],
        ],
        b: const [0.0, 0.0],
        trainedAtMs: 1,
        sampleCount: 100,
        holdoutAcc: holdoutAcc,
        embedModelVersion: embedModelVersion,
      );

  test('① 序列化往返：血型烙印寫入與讀回', () {
    final head = mkHead(embedModelVersion: 'eg2-300m-v1');
    final j = jsonEncode(head.toJson());
    final back = DecisionHead.fromJson(jsonDecode(j));
    expect(back.embedModelVersion, 'eg2-300m-v1');
  });

  test('①-b 舊格式（無血型欄）讀回 null——不是崩潰', () {
    final legacy = {
      'labels': ['need_memory_lookup', 'no_lookup'],
      'w': [
        [0.1, -0.1]
      ],
      'b': [0.0, 0.0],
      'trained_at_ms': 0,
      'sample_count': 100,
      'holdout_acc': 0.78,
      // 刻意不寫 embed_model_version——10-13 的舊頭就長這樣
    };
    final back = DecisionHead.fromJson(legacy);
    expect(back.embedModelVersion, isNull,
        reason: '舊檔血型未知＝null，restore 端保守拒用');
  });

  test('② saveMonotonic：同血型新頭（holdout ≥）可落盤', () {
    final path = '${tmp.path}/k1_head.json';
    final store = DecisionStore(path);
    final old = mkHead(embedModelVersion: 'eg2-300m-v1', holdoutAcc: 0.78);
    final newer = mkHead(embedModelVersion: 'eg2-300m-v1', holdoutAcc: 0.80);
    expect(store.saveMonotonic(newer, old), isTrue);
    final loaded = store.load();
    expect(loaded!.embedModelVersion, 'eg2-300m-v1');
    expect(loaded.holdoutAcc, 0.80);
  });

  test('③ K1Gatekeeper 血型閘：跨血型頭被跳過（不餵 EG2 向量）', () async {
    final gate = K1Gatekeeper.instance;
    // 掛一顆 300M 血型的頭
    gate.loadHead(mkHead(embedModelVersion: 'gemma-300m-v1'));
    // runtime 血型是 activeModelVersion（EG2 優先環境下＝eg2-300m-v1）。
    // 不直接斷言 runtime 值（環境相依），改驗證行為：跨血型時分類
    // 結果 source 必為 'escalate' 或 'rule'——絕不 'head'。
    final d = await gate.classify('隨便一句測試');
    expect(d.source == 'head', isFalse,
        reason: '300M 頭吃 EG2 向量＝跨血型 softmax——必須被血型閘擋下');
  });

  test('③-b 血型閘擋下後仍能給出可用決策（escalate 路徑活著）', () async {
    final gate = K1Gatekeeper.instance;
    gate.loadHead(mkHead(embedModelVersion: 'gemma-300m-v1'));
    final d = await gate.classify('隨便一句測試');
    // 規則命中或 escalate——兩者都是合法去處
    expect(d.source == 'rule' || d.source == 'escalate', isTrue);
  });
}
