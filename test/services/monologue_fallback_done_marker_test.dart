// 假 wip 根治回歸鎖（Blue 令 2026-11-30）
// 病例 18:51：獨白閘剝光→_stuckFallbackText 話術沒帶 [[TASK_DONE]]，
// sentinel 等 20 分鐘誤報 wip（任務其實早結束）。
import 'package:flutter_test/flutter_test.dart';
import 'dart:io';

void main() {
  test('獨白 fallback 話術必帶 [[TASK_DONE]] 收工標記', () {
    final src =
        File('lib/services/agent_loop/agent_loop.dart').readAsStringSync();
    // zh 版
    expect(
        src.contains('請再問一次，或換個問法。\\n[[TASK_DONE]]'), isTrue,
        reason: 'zh 卡住話術必須帶 [[TASK_DONE]]（sentinel 判 done 的唯一訊號）');
    expect(
        src.contains('我重新回答。\\n[[TASK_DONE]]'), isTrue,
        reason: 'zh 獨白 fallback 必須帶 [[TASK_DONE]]');
    expect(
        src.contains('rephrase.\\n[[TASK_DONE]]'), isTrue,
        reason: 'en 卡住話術必須帶 [[TASK_DONE]]');
    expect(
        src.contains('respond properly.\\n[[TASK_DONE]]'), isTrue,
        reason: 'en 獨白 fallback 必須帶 [[TASK_DONE]]');
  });
}
