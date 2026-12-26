// Ticket: T4-離線快照
// SPEC: §7 離線行為拍板：首頁顯示上次快照＋時間戳（誠實標灰不裝活著）；聊天輸入保留但標「離線中，訊息重連後送出」（排隊不吞）；禁止假裝連線/轉圈騙人/整頁空白。
// Draft: production APIs are TODO; replace Object()/HomeStateMachine/HomeScreen with real implementations.
// ignore_for_file: undefined_class, undefined_function, undefined_identifier, undefined_method, undefined_getter, undefined_setter, uri_does_not_exist
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';

// TODO(T4): import production implementation once available.
// import 'package:app/home/home_snapshot.dart';
// import 'package:app/home/home_state_machine.dart';
// import 'package:app/home/home_screen.dart';

// TODO(T4): 待實作 API 簽名：
// class HomeSnapshot { const HomeSnapshot({required this.id, required this.content