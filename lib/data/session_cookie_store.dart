/// 会话 Cookie 存在系统密钥库。密钥库不可用时仅在本次进程内使用。
library;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../common/constants.dart';
import 'pref_store.dart';

class SessionCookieStore {
  static const String _key = 'sdufe_jw_session';
  static const String _restoreBlockedKey = 'session_cookie_restore_blocked';
  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  static String _cached = '';
  static bool _persisted = false;
  static Future<void>? _priming;
  static Future<void> _operations = Future<void>.value();

  /// 密钥库和旧版偏好键必须按同一顺序更新。
  ///
  /// 启动迁移、登录保存和退出清理可能来自不同的生命周期回调。如果各自
  /// 直接操作两个存储，旧迁移很容易在新登录之后才完成，把新会话覆盖掉。
  static Future<T> _enqueue<T>(Future<T> Function() work) {
    final Future<T> result = _operations.then((_) => work());
    _operations = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  static Future<void> prime() {
    return _priming ??= _enqueue(_migrate);
  }

  static Future<void> _migrate() async {
    if (PrefStore.getBool(_restoreBlockedKey)) {
      await _saveNow('');
      return;
    }
    try {
      _cached = await _storage.read(key: _key) ?? '';
    } catch (_) {
      // 旧版会话可以在本次进程内恢复。
    }
    final String legacy = PrefStore.getText(kKeySessionCookie);
    if (_cached.isEmpty && legacy.isNotEmpty) {
      await _saveNow(legacy);
    } else {
      try {
        _persisted =
            await PrefStore.remove(kKeySessionCookie) && _cached.isNotEmpty;
      } catch (_) {
        // 下次写入会重试清理旧键。
      }
    }
  }

  static String cached() => _cached;

  static Future<void> save(String cookie) =>
      _enqueue<void>(() => _saveNow(cookie));

  static Future<void> _saveNow(String cookie) async {
    if (_persisted && _cached == cookie) return;
    _cached = cookie;
    _persisted = false;
    try {
      // 写入或删除中断时，冷启动必须跳过密钥库里可能遗留的旧会话。
      final bool blocked = await PrefStore.putBool(_restoreBlockedKey, true);
      final bool legacyRemoved = await PrefStore.remove(kKeySessionCookie);
      if (!blocked || !legacyRemoved) {
        throw StateError('无法更新本地会话状态');
      }
      if (cookie.isEmpty) {
        await _storage.delete(key: _key);
      } else {
        await _storage.write(key: _key, value: cookie);
      }
      _persisted = await PrefStore.remove(_restoreBlockedKey);
    } catch (_) {
      // 保留内存中的会话，尽量清除旧密文。密钥库恢复后仍可再次写入。
      try {
        await _storage.delete(key: _key);
      } catch (_) {
        // 保留恢复标记，避免冷启动读回旧值。
      }
    }
  }

  static Future<void> clear() => save('');

  @visibleForTesting
  static void resetForTest() {
    _cached = '';
    _persisted = false;
    _priming = null;
    _operations = Future<void>.value();
  }
}
