/// 通知 ID 识别、完整教学周排期和校历校正回归测试。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisdufe_jw/common/constants.dart';
import 'package:hisdufe_jw/common/week_calc.dart';
import 'package:hisdufe_jw/data/app_state.dart';
import 'package:hisdufe_jw/data/pref_store.dart';
import 'package:hisdufe_jw/data/reminder_service.dart';
import 'package:hisdufe_jw/data/week_service.dart';
import 'package:hisdufe_jw/model/models.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _notifications = MethodChannel(
  'dexterous.com/flutter/local_notifications',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(ReminderService.resetForTest);

  group('通知 id 与识别区间', () {
    test('分配出的每个 id 都能被认作自己排的通知', () {
      // 这是核心契约：分配与识别必须自洽。
      // 早先两者用了不同的模数，分配出来的 id 一律落在识别区间之外。
      for (int i = 0; i < 200; i++) {
        final int id = ReminderService.nextIdForTest();
        expect(
          ReminderService.isOursForTest(id),
          isTrue,
          reason: '第 $i 个分配的 id=$id 识别失败',
        );
      }
    });

    test('id 互不重复（重复会让新通知覆盖旧通知）', () {
      final Set<int> seen = <int>{};
      for (int i = 0; i < 500; i++) {
        final int id = ReminderService.nextIdForTest();
        expect(seen.add(id), isTrue, reason: 'id=$id 重复出现');
      }
    });

    test('大量分配仍在区间内回绕，不会越界', () {
      // 回绕是允许的（一学期远用不到一万条），但**越界**不行 ——
      // 越界就等于「这条提醒再也不会被统计到」。
      for (int i = 0; i < 25000; i++) {
        final int id = ReminderService.nextIdForTest();
        expect(
          ReminderService.isOursForTest(id),
          isTrue,
          reason: '第 $i 次分配越出区间: id=$id',
        );
      }
    });

    test('重置后重新从区间开头分配', () {
      for (int i = 0; i < 10; i++) {
        ReminderService.nextIdForTest();
      }
      final int before = ReminderService.nextIdForTest();
      ReminderService.resetForTest();
      final int after = ReminderService.nextIdForTest();
      expect(after, lessThan(before), reason: '重排（reschedule）会把计数器归零，避免一路涨出区间');
      expect(ReminderService.isOursForTest(after), isTrue);
    });

    test('区间外的 id 不算自己的（别的功能排的通知不该被统计）', () {
      expect(ReminderService.isOursForTest(0), isFalse);
      expect(ReminderService.isOursForTest(1), isFalse);
      expect(ReminderService.isOursForTest(-1), isFalse);
      expect(ReminderService.isOursForTest(99999999), isFalse);
    });
  });

  test('校历校正保持提醒关闭，启用后可排到最后一周并在校正后重排', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    PrefStore.resetCacheForTest();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final pending = <int, Map<String, Object>>{};
    int permissionRequests = 0;
    messenger.setMockMethodCallHandler(_notifications, (MethodCall call) async {
      switch (call.method) {
        case 'initialize':
        case 'areNotificationsEnabled':
          return true;
        case 'requestNotificationsPermission':
          permissionRequests++;
          return true;
        case 'createNotificationChannel':
          return null;
        case 'getNotificationChannels':
        case 'getActiveNotifications':
          return <Object>[];
        case 'pendingNotificationRequests':
          return pending.values.toList();
        case 'cancel':
          pending.remove(call.arguments['id'] as int);
          return null;
        case 'zonedSchedule':
          final args = Map<String, Object?>.from(
            call.arguments as Map<Object?, Object?>,
          );
          final int id = args['id']! as int;
          pending[id] = <String, Object>{
            'id': id,
            'title': args['title']!,
            'body': args['body']!,
            'payload': args['payload']!,
          };
          return null;
        default:
          throw MissingPluginException(call.method);
      }
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_notifications, null));

    final AppState app = AppState.instance;
    await app.init();
    expect(await app.onLoggedIn('20250001', session: app.api), isTrue);
    const String term = '2026-2027-1';
    final DateTime start = WeekCalc.mondayOf(
      DateTime.now(),
    ).add(const Duration(days: 14));
    final tt = Timetable(semester: term);
    tt
        .ensureCell(0, 0)
        .entries
        .add(
          CourseEntry(
            id: 'last-week',
            courseName: '第 30 周课程',
            startWeek: kMaxWeeks,
            endWeek: kMaxWeeks,
          ),
        );
    await app.setSemesterStart(WeekCalc.fromDate(start));
    await app.applyTimetable(tt, app.api, save: false);
    await WeekService.setStartMonday(WeekCalc.fromDate(start), semester: term);
    expect(PrefStore.loadReminderOn(), isFalse);
    expect((await ReminderService.overview()).count, 0);
    expect(permissionRequests, 0);

    await PrefStore.saveReminderOn(true);
    await app.syncReminders();
    final ReminderItem reminder =
        (await ReminderService.overview()).planned.single;
    expect(reminder.course, '第 30 周课程');
    final DateTime expected = start.add(
      const Duration(days: (kMaxWeeks - 1) * 7),
    );
    expect(
      (reminder.time.year, reminder.time.month, reminder.time.day),
      (expected.year, expected.month, expected.day),
    );
    expect((reminder.time.hour, reminder.time.minute), (8, 15));

    await WeekService.setStartMonday(
      WeekCalc.fromDate(start.add(const Duration(days: 7))),
      semester: term,
    );
    expect(PrefStore.loadReminderOn(), isTrue);
    expect(permissionRequests, 0);
    final ReminderItem shifted =
        (await ReminderService.overview()).planned.single;
    expect(shifted.time.difference(reminder.time), const Duration(days: 7));
    await app.logout();
    expect(pending, isEmpty);
  });
}
