import 'dart:io';
import 'dart:convert';

void main() {
  final home = Platform.environment['HOME']!;
  final f = File(
      '$home/Library/Application Support/<APP_SUPPORT_DIR>/schedule_jobs.json');
  final data = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  final jobs = (data['jobs'] as List).cast<Map<String, dynamic>>();
  final already = jobs.any((j) => j['id'] == 'once-20261228-0900');
  if (!already) {
    jobs.add({
      'id': 'once-20261228-0900',
      'title': '測試排程',
      'canvasId': 'default',
      'enabled': true,
      'params': {
        'scheduleType': 'once',
        'time': '09:00',
        'date': '2026-12-28',
        'label': '排程',
      },
    });
    f.writeAsStringSync(jsonEncode(data));
    print('ADDED');
  } else {
    print('ALREADY-EXISTS');
  }
  print('TOTAL=${jobs.length}');
}
