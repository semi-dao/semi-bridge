// sop_tools_test.dart
// [SOP.md 渲染器 刀⓪] sop_render agent 工具測試——既有匯入鏈入口（工具通道）

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:bridge_app/services/digital_asset_registry_store.dart';
import 'package:bridge_app/services/entity_graph/entity_graph_service.dart';
import 'package:bridge_app/services/memory_store.dart';
import 'package:bridge_app/services/project_door_store.dart';
import 'package:bridge_app/services/sop/sop_tools.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  EntityGraphService makeGraph() => EntityGraphService.withSqliteCanvasStore(
        memoryStore: MemoryStore(),
        doorStore: ProjectDoorStore(),
        assetStore: DigitalAssetRegistryStore(),
      );

  test('shipping fixture → 節點/連線數字回報（宣稱附證據）', () async {
    final tool = SopRenderTool(graphFactory: makeGraph);
    final fixture = '${Directory.current.path}/test/fixtures/sop/shipping';

    final result = await tool.execute({'folder_path': fixture});

    expect(result.success, isTrue, reason: result.content);
    expect(result.content, contains('節點 5'));
    expect(result.content, contains('連線 4'));
    expect(result.content, contains('出貨驗收流程'));
  });

  test('冪等：同資料夾二次渲染不重複（更新非新建）', () async {
    final tool = SopRenderTool(graphFactory: makeGraph);
    final fixture = '${Directory.current.path}/test/fixtures/sop/shipping';

    await tool.execute({'folder_path': fixture});
    final second = await tool.execute({'folder_path': fixture});

    expect(second.success, isTrue);
    expect(second.content, contains('新建 0'));
    expect(second.content, contains('更新 5'));
  });

  test('非 SOP 資料夾 → 誠實失敗不裝成功', () async {
    final tool = SopRenderTool(graphFactory: makeGraph);
    final tmp = await Directory.systemTemp.createTemp('sop_tool_empty');
    await File('${tmp.path}/readme.txt').writeAsString('not sop');

    final result = await tool.execute({'folder_path': tmp.path});

    expect(result.success, isFalse);
    expect(result.content, contains('SOP 解析失敗'));
    tmp.deleteSync(recursive: true);
  });

  test('folder_path 參數容錯（path/folder 別名）＋空值誠實報', () async {
    final tool = SopRenderTool(graphFactory: makeGraph);

    final empty = await tool.execute({'folder_path': ''});
    expect(empty.success, isFalse);
    expect(empty.content, contains('folder_path'));

    final tmp = await Directory.systemTemp.createTemp('sop_tool_alias');
    await Directory('${tmp.path}/inner').create(recursive: true);
    final alias = await tool.execute({'path': tmp.path});
    expect(alias.success, isFalse); // 空 SOP → 失敗（誠實），但別名有吃到路徑
    expect(alias.content, contains('SOP 解析失敗'));
    tmp.deleteSync(recursive: true);
  });
}
