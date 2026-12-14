import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisdufe_jw/common/constants.dart';
import 'package:hisdufe_jw/data/app_state.dart';
import 'package:hisdufe_jw/data/pref_store.dart';
import 'package:hisdufe_jw/data/reminder_service.dart';
import 'package:hisdufe_jw/pages/settings_page.dart';
import 'package:hisdufe_jw/theme/theme.dart';
import 'package:hisdufe_jw/widgets/state_views.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _notifications = MethodChannel(
  'dexterous.com/flutter/local_notifications',
);
const _settings = MethodChannel('com.sdufe.hisdufe_jw/settings');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  AndroidFlutterLocalNotificationsPlugin.registerWith();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late bool permission;
  late bool exempt;
  late List<Map<String, Object>> pending;
  late List<String> settingsCalls;
  Completer<void>? pendingRead;
  late bool failRead;

  setUp(() {
    permission = true;
    exempt = false;
    pending = <Map<String, Object>>[];
    settingsCalls = <String>[];
    pendingRead = null;
    failRead = false;
  });

  void mockChannels() {
    messenger.setMockMethodCallHandler(_notifications, (MethodCall call) async {
      switch (call.method) {
        case 'initialize':
        case 'requestNotificationsPermission':
          return true;
        case 'createNotificationChannel':
          return null;
        case 'areNotificationsEnabled':
          return permission;
        case 'getNotificationChannels':
          return <Object>[];
        case 'pendingNotificationRequests':
          await pendingRead?.future;
          if (failRead) throw PlatformException(code: 'test_read_error');
          return pending;
        default:
          throw MissingPluginException(call.method);
      }
    });
    messenger.setMockMethodCallHandler(_settings, (MethodCall call) async {
      settingsCalls.add(call.method);
      return call.method == 'batteryOptimizationExempt' ? exempt : true;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(_notifications, null);
      messenger.setMockMethodCallHandler(_settings, null);
    });
  }

  Future<void> openSettings(WidgetTester tester, {bool enabled = true}) async {
    mockChannels();
    ReminderService.resetForTest();
    tester.view.physicalSize = const Size(360, 820);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      FlutterSecureStorage.setMockInitialValues(<String, String>{});
      SharedPreferences.setMockInitialValues(<String, Object>{
        kKeyReminderOn: enabled ? '1' : '0',
      });
      PrefStore.resetCacheForTest();
      await PrefStore.init();
    });
    AppState.instance.semesterStart = '2026-09-07';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: const Scaffold(body: SettingsPage()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder option(String label) => find.widgetWithText(SettingRow, label);
  Finder dialogText(String text) =>
      find.descendant(of: find.byType(AlertDialog), matching: find.text(text));

  Future<void> tapOption(WidgetTester tester, String label) async {
    await tester.scrollUntilVisible(option(label), 160);
    await tester.tap(option(label));
    await tester.pumpAndSettle();
  }

  testWidgets('计划通知在单行入口，详情按时间排列并能返回同一设置页', (tester) async {
    final int next = DateTime.now()
        .add(const Duration(days: 1))
        .millisecondsSinceEpoch;
    pending = <Map<String, Object>>[
      <String, Object>{
        'id': 20001,
        'title': '即将上课：后续课程',
        'payload': 'v2|${next + 3600000}|later',
      },
      <String, Object>{
        'id': 20000,
        'title': '即将上课：第一门课',
        'body': '08:30 第一、二节 · 教室 101',
        'payload': 'v2|$next|soon',
      },
      for (int index = 2; index <= 20; index++)
        <String, Object>{
          'id': 20000 + index,
          'title': '即将上课：课程 $index',
          'payload': 'v2|${next + index * 3600000}|course-$index',
        },
      <String, Object>{'id': 99, 'title': '其他通知', 'payload': 'v2|$next|other'},
    ];
    await openSettings(tester);
    await tester.scrollUntilVisible(option('计划通知'), 160);
    expect(find.widgetWithText(SettingRow, '21 条'), findsOneWidget);
    expect(find.byType(ExpansionTile), findsNothing);
    expect(find.text('后续课程'), findsNothing);
    await tapOption(tester, '计划通知');
    expect(dialogText('已排定 21 条 · 北京时间'), findsOneWidget);
    expect(
      tester.getTopLeft(dialogText('第一门课')).dy,
      lessThan(tester.getTopLeft(dialogText('后续课程')).dy),
    );
    expect(dialogText('08:30 第一、二节 · 教室 101'), findsOneWidget);
    final Finder planList = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      dialogText('课程 20'),
      200,
      scrollable: planList,
    );
    expect(tester.takeException(), isNull);
    await tester.tap(dialogText('关闭'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(option('计划通知').hitTestable(), findsOneWidget);
  });

  testWidgets('开关关闭时仍可打开计划说明', (tester) async {
    await openSettings(tester, enabled: false);
    await tapOption(tester, '计划通知');
    expect(dialogText('开启上课提醒后自动排定'), findsOneWidget);
  });

  testWidgets('未授权时可从计划通知打开系统通知设置', (tester) async {
    permission = false;
    await openSettings(tester);
    await tapOption(tester, '计划通知');
    expect(
      dialogText('系统通知未开启'),
      findsOneWidget,
      reason: find
          .descendant(of: find.byType(AlertDialog), matching: find.byType(Text))
          .evaluate()
          .map((element) => (element.widget as Text).data)
          .join(' / '),
    );
    await tester.tap(dialogText('通知设置'));
    await tester.pumpAndSettle();
    expect(settingsCalls, contains('openNotificationSettings'));
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('详情显示读取过程和错误，重试后更新为空计划状态', (tester) async {
    pendingRead = Completer<void>();
    await openSettings(tester);
    await tapOption(tester, '计划通知');
    expect(dialogText('正在读取计划…'), findsOneWidget);
    failRead = true;
    pendingRead!.complete();
    pendingRead = null;
    await tester.pumpAndSettle();
    expect(
      dialogText('暂时无法读取计划'),
      findsOneWidget,
      reason: find
          .descendant(of: find.byType(AlertDialog), matching: find.byType(Text))
          .evaluate()
          .map((element) => (element.widget as Text).data)
          .join(' / '),
    );
    failRead = false;
    await tester.tap(dialogText('重试'));
    await tester.pumpAndSettle();
    expect(dialogText('请先打开本学期课表'), findsOneWidget);
    expect(dialogText('重试'), findsNothing);
  });

  testWidgets('后台存活保护直达系统设置并在返回后读取电池状态', (tester) async {
    await openSettings(tester);
    await tapOption(tester, '后台存活保护');
    expect(settingsCalls, contains('openBatteryOptimizationSettings'));
    expect(find.widgetWithText(SettingRow, '未豁免'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    exempt = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(SettingRow, '已豁免'), findsOneWidget);
  });
}
