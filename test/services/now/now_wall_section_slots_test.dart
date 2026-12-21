// [12-07 雜誌化 A 案·刀甲] sectionSlots DSL 單元鎖（規則盤安全面四件套）：
//   ①預設值落地（dream/reflection 槽結構＋行為值）
//   ②未知槽鍵忽略 ③壞枚舉 area 忽略（現值不動）④everyPages clamp 1~6
//   ⑤壞型別槽（字串/null）＝整槽保留現值（fail-open）
//   ⑥toJson 往返（落 JSON 不丟失）
import 'package:flutter_test/flutter_test.dart';
import 'package:bridge_app/services/now/now_wall_rules.dart';

void main() {
  setUp(() => NowWallRules.instance
      .applyJson(NowWallRules.defaults, notify: false));

  test('預設值落地：dream 每面 topRight／reflection 每 2 面 topRightRight', () {
    final r = NowWallRules.instance;
    final dream = r.sectionSlots['dream']!;
    final refl = r.sectionSlots['reflection']!;
    expect(dream.enabled, isTrue);
    expect(dream.everyPages, 1);
    expect(dream.area, 'topRight');
    expect(refl.enabled, isTrue);
    expect(refl.everyPages, 2);
    expect(refl.area, 'topRightRight');
  });

  test('未知槽鍵忽略（DSL 擴槽前先註冊）', () {
    NowWallRules.instance.applyJson({
      'sectionSlots': {
        'portal': {'enabled': true, 'everyPages': 1, 'area': 'topRight'},
      }
    }, notify: false);
    expect(NowWallRules.instance.sectionSlots.containsKey('portal'), isFalse);
    // 已註冊槽未被動到
    expect(NowWallRules.instance.sectionSlots['dream']!.everyPages, 1);
  });

  test('壞枚舉 area 忽略——現值不動；合法枚舉可改', () {
    NowWallRules.instance.applyJson({
      'sectionSlots': {
        'dream': {'area': 'centerStage'},
      }
    }, notify: false);
    expect(NowWallRules.instance.sectionSlots['dream']!.area, 'topRight',
        reason: '未知 area 枚舉＝忽略');

    NowWallRules.instance.applyJson({
      'sectionSlots': {
        'dream': {'area': 'topRightRight'},
      }
    }, notify: false);
    expect(NowWallRules.instance.sectionSlots['dream']!.area, 'topRightRight',
        reason: '合法枚舉＝套用');
  });

  test('everyPages 越界 clamp 1~6（0/負值/999）', () {
    NowWallRules.instance.applyJson({
      'sectionSlots': {
        'dream': {'everyPages': 0},
        'reflection': {'everyPages': 999},
      }
    }, notify: false);
    final r = NowWallRules.instance;
    expect(r.sectionSlots['dream']!.everyPages, 1, reason: '0 clamp 到 1');
    expect(r.sectionSlots['reflection']!.everyPages, 6, reason: '999 clamp 到 6');
  });

  test('壞型別槽（字串/整槽 null）＝保留現值（fail-open）', () {
    NowWallRules.instance.applyJson({
      'sectionSlots': {
        'dream': '垃圾字串',
        'reflection': null,
      }
    }, notify: false);
    final r = NowWallRules.instance;
    expect(r.sectionSlots['dream']!.enabled, isTrue, reason: '壞槽不動現值');
    expect(r.sectionSlots['reflection']!.everyPages, 2);
  });

  test('toJson 往返：sectionSlots 落 JSON 不丟失', () {
    NowWallRules.instance.applyJson({
      'sectionSlots': {
        'dream': {'enabled': false, 'everyPages': 3, 'area': 'topRight'},
      }
    }, notify: false);
    final j = NowWallRules.instance.toJson();
    expect(j['sectionSlots'], isA<Map>());
    final dj = (j['sectionSlots'] as Map)['dream'] as Map;
    expect(dj['enabled'], isFalse);
    expect(dj['everyPages'], 3);
    // 回套＝同值（往返恆等）
    NowWallRules.instance.applyJson(
        NowWallRules.defaults, notify: false);
    NowWallRules.instance.applyJson(j, notify: false);
    expect(NowWallRules.instance.sectionSlots['dream']!.enabled, isFalse);
    expect(NowWallRules.instance.sectionSlots['dream']!.everyPages, 3);
  });
}
