import 'package:flutter_test/flutter_test.dart';
import 'package:hisdufe_jw/network/qz_api.dart';

void main() {
  group('登录重定向地址', () {
    test('允许学校入口的相对与同源 HTTP 地址', () {
      expect(QzApi.isAllowedLoginRedirect('/jsxsd/ticket?x=1'), isTrue);
      expect(
        QzApi.isAllowedLoginRedirect('http://jw.sdufe.edu.cn/jsxsd/'),
        isTrue,
      );
    });

    test('拒绝跨协议、跨主机和跨端口地址', () {
      for (final String location in <String>[
        'https://jw.sdufe.edu.cn/jsxsd/',
        'http://evil.example/jsxsd/',
        'http://jw.sdufe.edu.cn:8080/jsxsd/',
      ]) {
        expect(
          QzApi.isAllowedLoginRedirect(location),
          isFalse,
          reason: location,
        );
      }
    });

    test('拒绝 user-info、环回、私有地址和非法 URL', () {
      for (final String location in <String>[
        'http://user:junk@jw.sdufe.edu.cn/jsxsd/',
        'http://127.0.0.1/jsxsd/',
        'http://192.168.1.1/jsxsd/',
        'http://[::1',
        '%zz',
      ]) {
        expect(
          QzApi.isAllowedLoginRedirect(location),
          isFalse,
          reason: location,
        );
      }
    });
  });
}
