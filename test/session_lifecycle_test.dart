import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisdufe_jw/common/constants.dart';
import 'package:hisdufe_jw/data/app_state.dart';
import 'package:hisdufe_jw/data/credential_store.dart';
import 'package:hisdufe_jw/data/page_cache.dart';
import 'package:hisdufe_jw/data/pref_store.dart';
import 'package:hisdufe_jw/data/re_auth_service.dart';
import 'package:hisdufe_jw/data/session_cookie_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
const _notifications = MethodChannel(
  'dexterous.com/flutter/local_notifications',
);
const String _sessionKey = 'sdufe_jw_session';
const String _passwordKey = 'sdufe_jw_password';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final AppState app = AppState.instance;
  late Map<String, String> encrypted;
  late List<int> cancelled;
  late Set<String> failWrites;
  late bool failDelete;

  Future<void> restart({Map<String, Object>? preferences}) async {
    if (preferences != null) {
      SharedPreferences.setMockInitialValues(preferences);
    }
    PrefStore.resetCacheForTest();
    SessionCookieStore.resetForTest();
    await PrefStore.init();
  }

  setUp(() {
    encrypted = <String, String>{};
    cancelled = <int>[];
    failWrites = <String>{};
    failDelete = false;
    messenger.setMockMethodCallHandler(_storage, (MethodCall call) async {
      final String key = call.arguments['key'] as String;
      switch (call.method) {
        case 'read':
          return encrypted[key];
        case 'write':
          if (failWrites.contains(key)) {
            throw PlatformException(code: 'write_failed');
          }
          encrypted[key] = call.arguments['value'] as String;
          return null;
        case 'delete':
          if (failDelete) throw PlatformException(code: 'delete_failed');
          encrypted.remove(key);
          return null;
        default:
          throw MissingPluginException(call.method);
      }
    });
    messenger.setMockMethodCallHandler(_notifications, (MethodCall call) async {
      switch (call.method) {
        case 'initialize':
          return true;
        case 'createNotificationChannel':
          return null;
        case 'pendingNotificationRequests':
          return <Object>[
            <String, Object>{'id': 20001},
            <String, Object>{'id': 8},
          ];
        case 'getActiveNotifications':
          return <Object>[
            <String, Object>{'id': 20002},
          ];
        case 'cancel':
          cancelled.add(call.arguments['id'] as int);
          return null;
        default:
          throw MissingPluginException(call.method);
      }
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(_storage, null);
    messenger.setMockMethodCallHandler(_notifications, null);
  });

  test('升级后将旧明文会话迁到密钥库并移除旧键', () async {
    await restart(
      preferences: <String, Object>{kKeySessionCookie: 'JSESSIONID=legacy'},
    );
    expect(PrefStore.loadCookie(), 'JSESSIONID=legacy');
    expect(PrefStore.getText(kKeySessionCookie), isEmpty);
    expect(encrypted[_sessionKey], 'JSESSIONID=legacy');
    expect(PrefStore.loadRemember(), isFalse);
    await restart();
    expect(PrefStore.loadCookie(), 'JSESSIONID=legacy');
  });

  test('密钥库无法写入或删除时只用内存会话，重启不恢复旧密文', () async {
    encrypted[_sessionKey] = 'JSESSIONID=old';
    await restart(preferences: <String, Object>{});
    failWrites.add(_sessionKey);
    failDelete = true;
    await PrefStore.saveCookie('JSESSIONID=fresh');
    expect(PrefStore.loadCookie(), 'JSESSIONID=fresh');
    expect(PrefStore.getText(kKeySessionCookie), isEmpty);
    expect(encrypted[_sessionKey], 'JSESSIONID=old');
    await restart();
    expect(PrefStore.loadCookie(), isEmpty);
    failWrites.clear();
    failDelete = false;
    await PrefStore.saveCookie('JSESSIONID=recovered');
    await restart();
    expect(PrefStore.loadCookie(), 'JSESSIONID=recovered');
    await PrefStore.clearCookie();
    await restart();
    expect(PrefStore.loadCookie(), isEmpty);
  });

  test('密码写入失败仍可登录，重新验证退出统一清理账号数据', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    await restart(preferences: <String, Object>{});
    final Directory dir = await Directory.systemTemp.createTemp(
      'logout_cache_test',
    );
    PageCache.debugSetDirForTest(dir);
    addTearDown(() async {
      PageCache.invalidateAll();
      PageCache.debugSetDirForTest(null);
      await for (final FileSystemEntity entry in dir.list(followLinks: false)) {
        await entry.delete();
      }
      await dir.delete();
    });
    await app.init();
    final session = app.api;
    session.jar.absorbOne('JSESSIONID=fake');
    failWrites.add(_passwordKey);
    expect(
      await app.onLoggedIn(
        '20250001',
        session: session,
        password: 'example',
        rememberPassword: true,
      ),
      isTrue,
    );
    expect(PrefStore.loadRemember(), isFalse);
    expect(encrypted.keys, <String>[_sessionKey]);
    failWrites.clear();
    expect(
      await app.onLoggedIn(
        '20250001',
        session: session,
        password: 'example',
        rememberPassword: true,
      ),
      isTrue,
    );
    expect(await CredentialStore.exists(), isTrue);
    await PrefStore.saveLastScoreSemester('2025-2026-1');
    await PrefStore.putText(kKeyCardSnapshot, 'old summary');
    await PrefStore.putText(kKeyCardWeek, 'old week');
    final String key = PageCache.keyOf(app.account, kCacheScoreList);
    await PageCache.write(key, 'old grades');
    app.markReauthPending();

    await ReAuthService.giveUp();
    expect(app.loggedIn, isFalse);
    expect(app.isCurrentSession(session), isFalse);
    expect(app.reauthPending, isFalse);
    expect(session.jar.isEmpty, isTrue);
    expect(encrypted, isEmpty);
    expect(PrefStore.loadCookie(), isEmpty);
    expect(PrefStore.loadAccount(), isEmpty);
    expect(PrefStore.loadRemember(), isFalse);
    expect(PrefStore.loadLastScoreSemester(), isEmpty);
    expect(PrefStore.getText(kKeyCardSnapshot), isEmpty);
    expect(PrefStore.getText(kKeyCardWeek), isEmpty);
    expect(await PageCache.readDisk(key), isNull);
    expect(cancelled, <int>[20001, 20002]);
  });
}
