/// 当前账号、教务会话和课表的应用状态。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../common/constants.dart';
import '../model/models.dart';
import '../network/cookie_jar.dart';
import '../network/qz_api.dart';
import 'avatar_store.dart';
import 'card_snapshot_store.dart';
import 'credential_store.dart';
import 'elective_requirement_store.dart';
import 'page_cache.dart';
import 'pref_store.dart';
import 'reminder_service.dart';
import 'timetable_store.dart';

class SessionProbe {
  const SessionProbe(this.alive, this.networkError);

  final bool alive;
  final bool networkError;
}

class AppState extends ChangeNotifier {
  AppState._();

  static final AppState instance = AppState._();

  QzApi _api = QzApi(CookieJar());

  @visibleForTesting
  void useApiForTest(QzApi api) => _api = api;
  QzApi get api => _api;

  void expirePendingLogin(QzApi session) {
    if (!loggedIn && isCurrentSession(session)) {
      session.jar.clear();
      _api = QzApi(CookieJar());
    }
  }

  CookieJar get jar => _api.jar;

  Future<void> _writes = Future<void>.value();
  Future<void>? _logoutInFlight;
  bool get loggingOut => _logoutInFlight != null;

  bool _loggedIn = false;
  bool get loggedIn => _loggedIn;
  String _account = '';
  String get account => _account;
  String studentName = '';
  String studentId = '';
  bool reauthPending = false;
  bool hasCredential = false;
  int currentWeek = 0;

  String semesterStart = '';
  String _reminderSemester = '';
  String get reminderSemester => _reminderSemester;
  Timetable? _timetable;
  Timetable? get timetable => _timetable;
  Timetable? _reminderTimetable;
  Timetable? get reminderTimetable => _reminderTimetable;
  int _reminderSync = 0;

  bool isCurrentSession(QzApi session) =>
      identical(_api, session) && !loggingOut;

  Future<T> _write<T>(Future<T> Function() work) {
    final Future<T> result = _writes.then((_) => work());
    _writes = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> init() async {
    await PrefStore.init();
    await PageCache.removeLegacyProfiles();
    semesterStart = PrefStore.loadSemesterStart();
    _reminderSemester = PrefStore.getText(kKeySemesterStartTerm);
    if (semesterStart.isNotEmpty && _reminderSemester.isEmpty) {
      _reminderSemester = PrefStore.loadLastSemester();
      await PrefStore.putText(kKeySemesterStartTerm, _reminderSemester);
    }
    _account = PrefStore.loadAccount();
    currentWeek = PrefStore.loadWeekAlignValue();
    notifyListeners();
  }

  /// 先恢复本地会话，让离线课表可以立即打开。校验放在后台。
  Future<bool> restoreSession() async {
    final String saved = PrefStore.loadCookie();
    if (saved.isEmpty || account.isEmpty || loggingOut) {
      return false;
    }
    jar.deserialize(saved);
    _loggedIn = true;
    studentId = account;
    notifyListeners();
    unawaited(verifySessionInBackground());
    return true;
  }

  /// 网络不通和会话过期都保留已恢复的离线状态。
  Future<void> verifySessionInBackground() async {
    final QzApi session = api;
    final SessionProbe probe = await probeSession();
    if (!isCurrentSession(session) || probe.networkError || probe.alive) {
      return;
    }
    final bool saved = await CredentialStore.exists();
    if (isCurrentSession(session)) {
      hasCredential = saved;
      notifyListeners();
    }
  }

  Future<SessionProbe> probeSession() async {
    final QzApi session = api;
    try {
      final bool alive = await session.isSessionAlive();
      if (!isCurrentSession(session)) {
        return const SessionProbe(false, true);
      }
      if (alive) {
        await persistSession();
      }
      return SessionProbe(alive && isCurrentSession(session), false);
    } catch (_) {
      return const SessionProbe(false, true);
    }
  }

  /// 初次登录和同账号续期共用一个提交点。退出后旧 API 的响应无法提交。
  Future<bool> onLoggedIn(
    String acct, {
    required QzApi session,
    String? password,
    bool? rememberPassword,
  }) => _write(() async {
    if (!isCurrentSession(session) ||
        acct.isEmpty ||
        (loggedIn && account != acct)) {
      return false;
    }
    // 首次登录页可从旧账号切到新账号，此时丢弃旧的页面数据和选择。
    if (account.isNotEmpty && account != acct) {
      await PrefStore.clearCookie();
      await _clearAccount(account);
      if (!isCurrentSession(session)) {
        return false;
      }
    }
    if (rememberPassword != null) {
      await PrefStore.saveRemember(false);
      await CredentialStore.clear();
      if (rememberPassword && password != null && isCurrentSession(session)) {
        bool stored = false;
        try {
          await CredentialStore.save(acct, password);
          stored = true;
        } catch (_) {
          await CredentialStore.clear();
        }
        if (isCurrentSession(session)) {
          await PrefStore.saveRemember(stored);
        } else if (stored) {
          await CredentialStore.clear();
        }
      }
    }
    if (!isCurrentSession(session)) {
      return false;
    }
    await PrefStore.saveAccount(acct);
    await PrefStore.saveCookie(session.jar.serialize());
    final bool saved = await CredentialStore.exists();
    if (!isCurrentSession(session)) {
      return false;
    }
    _account = acct;
    studentId = acct;
    hasCredential = saved;
    _loggedIn = true;
    reauthPending = false;
    notifyListeners();
    return true;
  });

  Future<void> persistSession() {
    final QzApi session = api;
    return _write(() async {
      if (loggedIn && isCurrentSession(session)) {
        await PrefStore.saveCookie(session.jar.serialize());
      }
    });
  }

  /// 供依赖旧接口的调用方读取当前账号。
  Future<String> resolveAccount() async => account;

  Future<void> saveScheduleWeek(String week, QzApi session) => _write(() async {
    if (isCurrentSession(session)) await PrefStore.saveLastWeek(week);
  });

  Future<void> saveScoreSemester(String semester, QzApi session) =>
      _write(() async {
        if (isCurrentSession(session)) {
          await PrefStore.saveLastScoreSemester(semester);
        }
      });

  /// 先换掉网络会话，再清理持久化状态。按账号保存的课表和本地编辑会保留。
  Future<void> logout() {
    final Future<void>? running = _logoutInFlight;
    if (running != null) {
      return running;
    }
    final String oldAccount = account;
    PageCache.invalidateAll();
    jar.clear();
    _api = QzApi(CookieJar());
    _loggedIn = false;
    _account = '';
    studentName = '';
    studentId = '';
    hasCredential = false;
    reauthPending = false;
    _timetable = null;
    _reminderTimetable = null;
    _reminderSync++;
    // Stop alarms immediately, even if an earlier Keystore write is still finishing.
    final Future<void> stopped = _cancelNotifications();
    final Future<void> cardCleared = CardSnapshotStore.clear().catchError((
      Object _,
    ) {
      debugPrint('[session] widget cleanup failed');
    });
    final Future<void> cleanup = _write(() async {
      try {
        await Future.wait<void>(<Future<void>>[
          PrefStore.clearCookie(),
          _clearAccount(oldAccount, clearOutputs: false),
          stopped,
          cardCleared,
        ]);
      } catch (_) {
        debugPrint('[session] logout cleanup incomplete');
      }
    });
    _logoutInFlight = cleanup.whenComplete(() {
      _logoutInFlight = null;
      notifyListeners();
    });
    notifyListeners();
    return _logoutInFlight!;
  }

  Future<void> _cancelNotifications() async {
    try {
      await ReminderService.cancelCourseReminders();
    } catch (_) {
      debugPrint('[session] notification cleanup failed');
    }
  }

  Future<void> _clearAccount(
    String oldAccount, {
    bool clearOutputs = true,
  }) async {
    await Future.wait(<Future<void>>[
      if (clearOutputs) _cancelNotifications(),
      if (clearOutputs) CardSnapshotStore.clear(),
      // 头像文件是全局固定路径（不按账号分片），换账号 / 退出必须清掉，
      // 否则下一个账号会在「我的」页看到上一位用户的照片。
      AvatarStore.clear().catchError((Object _) {}),
      PageCache.clearAccount(oldAccount),
      ElectiveRequirementStore.clearAccount(oldAccount),
      CredentialStore.clear(),
      PrefStore.clearAccountScoped(),
    ]);
  }

  void markReauthPending() {
    if (loggedIn && !reauthPending) {
      reauthPending = true;
      notifyListeners();
    }
  }

  void clearReauthPending() {
    if (reauthPending) {
      reauthPending = false;
      notifyListeners();
    }
  }

  Future<void> setSemesterStart(String date, {String? semester}) async {
    // 本地周次设置不依赖登录；仅网络会话提交需要 session guard。
    final QzApi session = api;
    final String term =
        semester ??
        (reminderSemester.isNotEmpty
            ? reminderSemester
            : timetable?.semester ?? '');
    if (_reminderSemester != term) {
      _reminderTimetable = null;
    }
    semesterStart = date;
    _reminderSemester = term;
    notifyListeners();
    await _write(() async {
      if (isCurrentSession(session)) {
        await PrefStore.saveSemesterStart(date);
        await PrefStore.putText(kKeySemesterStartTerm, term);
      }
    });
    if (loggedIn && isCurrentSession(session)) {
      await syncScheduleOutputs();
    }
  }

  void setCurrentWeek(int week) {
    if (currentWeek != week) {
      currentWeek = week;
      unawaited(PrefStore.saveWeekAlignValue(week));
      notifyListeners();
    }
  }

  /// 只允许发起读取或编辑的会话提交课表。
  Future<bool> applyTimetable(
    Timetable tt,
    QzApi session, {
    required bool save,
    bool requireSaved = false,
    bool Function()? isCurrent,
  }) async {
    bool current() =>
        loggedIn && isCurrentSession(session) && (isCurrent?.call() ?? true);
    if (!current() || account.isEmpty) return false;
    final String acct = account;
    final bool saved = await _write(() async {
      if (!current()) return false;
      final bool written =
          !save ||
          tt.semester.isNotEmpty &&
              await TimetableStore.save(acct, tt.semester, tt);
      if (!current() || (requireSaved && !written)) return false;
      if (tt.semester.isNotEmpty) await PrefStore.saveLastSemester(tt.semester);
      if (!current()) return false;
      if (semesterStart.isNotEmpty &&
          reminderSemester.isEmpty &&
          tt.semester.isNotEmpty) {
        _reminderSemester = tt.semester;
        await PrefStore.putText(kKeySemesterStartTerm, tt.semester);
        if (!current()) return false;
      }
      _timetable = tt;
      if (tt.semester == reminderSemester) _reminderTimetable = tt;
      return written;
    });
    if (current()) {
      // 手机系统的排期与桌面卡片不阻塞课表首屏。
      unawaited(syncScheduleOutputs());
    }
    return saved && current();
  }

  Future<void> pushCardSnapshot({
    Timetable? timetable,
    QzApi? session,
    int? generation,
  }) async {
    final QzApi expectedSession = session ?? api;
    final int expectedGeneration = generation ?? _reminderSync;
    bool current() =>
        loggedIn &&
        isCurrentSession(expectedSession) &&
        expectedGeneration == _reminderSync;
    if (!current()) {
      return;
    }
    final Timetable? tt =
        timetable ??
        (reminderSemester.isEmpty ? this.timetable : _reminderTimetable);
    final String startMonday = semesterStart;
    await CardSnapshotStore.refresh(tt, startMonday, isCurrent: current);
  }

  Future<void> syncReminders() => _syncCalendarOutputs(includeCard: false);

  Future<void> syncScheduleOutputs() async {
    try {
      await _syncCalendarOutputs(includeCard: true);
    } catch (_) {
      debugPrint('[reminder] timetable sync failed');
    }
  }

  Future<void> _syncCalendarOutputs({required bool includeCard}) async {
    if (!loggedIn || loggingOut) return;
    final QzApi session = api;
    final int generation = ++_reminderSync;
    final String term = reminderSemester;
    final String start = semesterStart;
    Timetable? tt = timetable?.semester == term
        ? timetable
        : _reminderTimetable;
    if (tt == null &&
        (includeCard || PrefStore.loadReminderOn()) &&
        term.isNotEmpty) {
      tt = await TimetableStore.load(account, term);
    }
    if (!isCurrentSession(session) || generation != _reminderSync) return;
    _reminderTimetable = tt;
    final List<Future<void>> operations = <Future<void>>[];
    if (includeCard) {
      operations.add(
        pushCardSnapshot(
          timetable: tt,
          session: session,
          generation: generation,
        ),
      );
    }
    // Do this check immediately before creating the reminder operation. There
    // is no await between the check and the call, so logout cannot interleave
    // in the middle of that handoff. ReminderService then serializes the
    // operation with the logout cancellation.
    if (isCurrentSession(session) && generation == _reminderSync) {
      operations.add(ReminderService.reschedule(tt, start));
    }
    await Future.wait<void>(operations);
  }
}
