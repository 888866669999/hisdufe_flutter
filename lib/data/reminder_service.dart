/// 本地课程通知由 Android 排期，不运行常驻服务。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import '../common/constants.dart';
import '../model/models.dart';
import '../model/reminder_plan.dart';
import 'pref_store.dart';
import 'section_time_store.dart';

class ReminderOverview {
  const ReminderOverview({
    required this.count,
    this.planned = const <ReminderItem>[],
    this.incomplete = false,
  });

  final int count;
  final List<ReminderItem> planned;
  final bool incomplete;
}

class ReminderItem {
  const ReminderItem({
    required this.time,
    required this.course,
    required this.details,
  });

  final DateTime time;
  final String course;
  final String details;
}

class ReminderService {
  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();
  static Future<void>? _initializing;
  static Future<void> _operations = Future<void>.value();
  static int _revision = 0;
  static bool _incomplete = false;
  static late tz.Location _campusTime;
  static final ValueNotifier<int> _changes = ValueNotifier<int>(0);
  static Listenable get changes => _changes;

  static const int _idBase = 20000;
  static const int _idSpan = 10000;
  static const int _legacyTestId = _idBase + 999999;
  static int _nextId = 0;
  static const String _channelId = 'class_reminder';
  static const String _titlePrefix = '即将上课：';
  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    _channelId,
    '上课提醒',
    description: '按课表在课前提醒',
    importance: Importance.high,
  );
  static const NotificationDetails _details = NotificationDetails(
    android: AndroidNotificationDetails(
      _channelId,
      '上课提醒',
      channelDescription: '按课表在课前提醒',
      importance: Importance.high,
      priority: Priority.high,
    ),
  );

  static Future<T> _serial<T>(Future<T> Function() operation) {
    final Future<T> result = _operations.then((_) => operation());
    _operations = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  static Future<void> init() =>
      _initializing ??= _init().catchError((Object error) {
        _initializing = null;
        throw error;
      });

  static Future<void> _init() async {
    tzdata.initializeTimeZones();
    _campusTime = tz.getLocation('Asia/Shanghai');
    const settings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    );
    await _plugin.initialize(settings);
    await _android?.createNotificationChannel(_channel);
  }

  static Future<bool> ensurePermission() async {
    await init();
    await _android?.requestNotificationsPermission();
    return notificationEnabled();
  }

  /// 同时检查应用通知和上课提醒通知类别是否可用。
  static Future<bool> notificationEnabled() async {
    await init();
    final AndroidFlutterLocalNotificationsPlugin? android = _android;
    if (android == null || await android.areNotificationsEnabled() != true) {
      return false;
    }
    final channels = await android.getNotificationChannels();
    return channels?.any(
          (channel) =>
              channel.id == _channelId && channel.importance == Importance.none,
        ) !=
        true;
  }

  /// 只有用户操作开关才修改偏好。校历、课表和前台恢复只同步排期。
  static Future<void> reschedule(Timetable? timetable, String startMonday) {
    final int revision = ++_revision;
    return _serial(() async {
      if (revision != _revision) return;
      try {
        await _reschedule(timetable, startMonday, revision);
      } catch (_) {
        if (revision == _revision) _incomplete = true;
        rethrow;
      } finally {
        if (revision == _revision) _changes.value++;
      }
    });
  }

  static String _payload(PendingNotice notice) =>
      'v2|${notice.at}|${notice.key}';

  static DateTime? _timeOf(String? payload) {
    if (payload == null || !payload.startsWith('v2|')) return null;
    final int end = payload.indexOf('|', 3);
    if (end < 0) return null;
    final int? at = int.tryParse(payload.substring(3, end));
    if (at == null || at <= 0 || at > 8640000000000000) return null;
    return tz.TZDateTime.fromMillisecondsSinceEpoch(_campusTime, at);
  }

  static Future<void> _reschedule(
    Timetable? timetable,
    String startMonday,
    int revision,
  ) async {
    await init();
    _incomplete = false;
    final existing = await _plugin.pendingNotificationRequests();
    if (revision != _revision) return;
    if (!PrefStore.loadReminderOn()) {
      await _cancelOwned(existing);
      return;
    }
    final bool canNotify = await notificationEnabled();
    if (revision != _revision) return;
    final List<PendingNotice> desired;
    if (canNotify && timetable != null && startMonday.isNotEmpty) {
      await SectionTimeStore.load();
      desired = ReminderPlan.buildUpcoming(
        timetable,
        startMonday,
        PrefStore.loadReminderAdvance(),
        kMaxWeeks,
        SectionTimeStore.all()
            .map(
              (SectionTime time) =>
                  SectionStart(time.label, time.start, time.startMinutes()),
            )
            .toList(),
        tz.TZDateTime.now(_campusTime),
        classTime: (int y, int m, int d, int h, int min) =>
            tz.TZDateTime(_campusTime, y, m, d, h, min),
      );
    } else {
      desired = <PendingNotice>[];
    }
    final byPayload = <String, PendingNotice>{
      for (final PendingNotice notice in desired) _payload(notice): notice,
    };
    final reserved = <int>{};
    // 保留不变的待发通知。回到前台不需要取消、重建整学期闹钟。
    for (final PendingNotificationRequest request in existing) {
      if (revision != _revision) return;
      if (!_isCourseReminder(request.id)) continue;
      final PendingNotice? wanted = byPayload[request.payload];
      if (_isOurs(request.id) &&
          wanted != null &&
          request.title == '$_titlePrefix${wanted.title}' &&
          request.body == wanted.content) {
        byPayload.remove(request.payload);
        reserved.add(request.id);
      } else {
        await _plugin.cancel(request.id);
      }
    }
    _nextId = 0;
    for (final PendingNotice notice in byPayload.values) {
      if (revision != _revision || !PrefStore.loadReminderOn()) return;
      if (notice.at <= DateTime.now().millisecondsSinceEpoch) continue;
      if (reserved.length == _idSpan) {
        _incomplete = true;
        break;
      }
      int id = _allocId();
      while (!reserved.add(id)) {
        id = _allocId();
      }
      try {
        await _plugin.zonedSchedule(
          id,
          '$_titlePrefix${notice.title}',
          notice.content,
          tz.TZDateTime.fromMillisecondsSinceEpoch(_campusTime, notice.at),
          _details,
          uiLocalNotificationDateInterpretation:
              UILocalNotificationDateInterpretation.absoluteTime,
          androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
          payload: _payload(notice),
        );
      } on Exception {
        // 部分机型有闹钟配额；保留已成功项，并在设置里提示。
        _incomplete = true;
        break;
      }
    }
  }

  static Future<void> cancelCourseReminders() {
    _revision++;
    return _serial(() async {
      await init();
      final existing = await _plugin.pendingNotificationRequests();
      await _cancelOwned(existing);
      final active = await _plugin.getActiveNotifications();
      for (final ActiveNotification notice in active) {
        final int? id = notice.id;
        if (id != null && _isCourseReminder(id)) {
          await _plugin.cancel(id);
        }
      }
      _incomplete = false;
      _changes.value++;
    });
  }

  static Future<void> _cancelOwned(
    List<PendingNotificationRequest> existing,
  ) async {
    for (final PendingNotificationRequest request in existing) {
      if (_isCourseReminder(request.id)) {
        await _plugin.cancel(request.id);
      }
    }
  }

  /// 从通知插件的待发登记中读取，不把进程内预测当成已排通知。
  static Future<ReminderOverview> overview() => _serial(() async {
    await init();
    final all = await _plugin.pendingNotificationRequests();
    int count = 0;
    final List<ReminderItem> planned = <ReminderItem>[];
    final DateTime now = DateTime.now();
    for (final PendingNotificationRequest request in all) {
      if (!_isOurs(request.id)) continue;
      final DateTime? time = _timeOf(request.payload);
      if (time != null && !time.isAfter(now)) continue;
      count++;
      final String name = request.title ?? '';
      final String course = name.startsWith(_titlePrefix)
          ? name.substring(_titlePrefix.length)
          : name;
      if (time != null) {
        planned.add(
          ReminderItem(time: time, course: course, details: request.body ?? ''),
        );
      }
    }
    planned.sort((ReminderItem a, ReminderItem b) => a.time.compareTo(b.time));
    return ReminderOverview(
      count: count,
      planned: List<ReminderItem>.unmodifiable(planned),
      incomplete: _incomplete,
    );
  });

  static bool _isCourseReminder(int id) => _isOurs(id) || id == _legacyTestId;
  static bool _isOurs(int id) => id >= _idBase && id < _idBase + _idSpan;
  static int _allocId() => _idBase + (_nextId++ % _idSpan);

  @visibleForTesting
  static int nextIdForTest() => _allocId();
  @visibleForTesting
  static void resetForTest() {
    _initializing = null;
    _operations = Future<void>.value();
    _revision++;
    _incomplete = false;
    _nextId = 0;
  }

  @visibleForTesting
  static bool isOursForTest(int id) => _isOurs(id);
}
