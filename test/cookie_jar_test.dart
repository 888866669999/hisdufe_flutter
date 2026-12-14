import 'package:flutter_test/flutter_test.dart';
import 'package:hisdufe_jw/network/cookie_jar.dart';

void main() {
  group('CookieJar', () {
    test('只保存 Set-Cookie 的第一段 cookie pair', () {
      final CookieJar jar = CookieJar();
      jar.absorbOne('JSESSIONID=abc; Path=/; HttpOnly');
      expect(jar.toHeader(), 'JSESSIONID=abc');
      expect(jar.names(), <String>['JSESSIONID']);
    });

    test('保留 cookie 值中的等号', () {
      final CookieJar jar = CookieJar();
      jar.absorbOne('token=a=b=c; Path=/');
      expect(jar.get('token'), 'a=b=c');
      expect(jar.serialize(), 'token=a=b=c');
    });

    test('空 cookie 值删除同名 cookie', () {
      final CookieJar jar = CookieJar();
      jar.absorbOne('token=abc');
      jar.absorbOne('token=; Max-Age=0; Path=/');
      expect(jar.get('token'), isNull);
      expect(jar.isEmpty, isTrue);
    });

    test('吸收多个 Set-Cookie，并忽略未知属性', () {
      final CookieJar jar = CookieJar();
      jar.absorbAll(<String>[
        'a=1; Path=/; Priority=High',
        'b=2; SameSite=Lax; Unknown=value',
      ]);
      expect(jar.toHeader(), 'a=1; b=2');
      expect(jar.names(), <String>['a', 'b']);
    });

    test('序列化与恢复保留值中的等号', () {
      final CookieJar source = CookieJar();
      source.absorbAll(<String>['a=1=2', 'b=tail=']);
      final CookieJar restored = CookieJar()..deserialize(source.serialize());
      expect(restored.get('a'), '1=2');
      expect(restored.get('b'), 'tail=');
      expect(restored.serialize(), source.serialize());
    });
  });
}
