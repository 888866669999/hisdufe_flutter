/// 学籍页面的敏感字段过滤、缓存格式和升级清理。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hisdufe_jw/common/constants.dart';
import 'package:hisdufe_jw/data/page_cache.dart';
import 'package:hisdufe_jw/model/models.dart';
import 'package:hisdufe_jw/parser/profile_parser.dart';

String _fixture() => File('test/fixtures/profile.html').readAsStringSync();

void main() {
  late StudentProfile p;

  setUpAll(() {
    p = ProfileParser.parse(_fixture());
  });

  /// 把所有分组的所有字段拍平成「标签集合」
  Set<String> allLabels() {
    final Set<String> out = <String>{};
    for (final ProfileSection s in p.sections) {
      for (final ProfileField f in s.fields) {
        out.add(f.label);
      }
    }
    return out;
  }

  group('敏感字段被剔除', () {
    test('身份证字段不在解析结果里', () {
      final Set<String> labels = allLabels();
      final Iterable<String> hit = labels.where(
        (String l) => l.contains('身份证'),
      );
      expect(hit, isEmpty, reason: '原文里有「身份证编号」，解析结果里不该出现它');
    });

    test('入学考号不在解析结果里', () {
      final Set<String> labels = allLabels();
      expect(labels.where((String l) => l.contains('考号')), isEmpty);
    });

    test('证书号类字段不在解析结果里', () {
      final Set<String> labels = allLabels();
      expect(labels.where((String l) => l.contains('证书号')), isEmpty);
    });

    test('原文确实含这些字段（否则上面的用例是空跑）', () {
      final String html = _fixture();
      // 先证明「要拦的东西真的在输入里」，否则上面三条无论实现对不对都会过
      expect(html.contains('身份证'), isTrue, reason: '语料里必须有身份证字段，这条用例才有意义');
      expect(html.contains('入学考号'), isTrue);
    });
  });

  group('正常字段不受影响', () {
    test('姓名与学号仍被正确提取', () {
      expect(p.name, isNotEmpty);
      expect(p.studentId, isNotEmpty);
    });

    test('基本信息该有的字段都还在', () {
      final Set<String> labels = allLabels();
      for (final String want in <String>['院系', '专业', '学号', '姓名', '性别']) {
        expect(labels.contains(want), isTrue, reason: '缺少字段：$want');
      }
    });

    test('字段总数与「原文标签数 − 敏感项数」吻合（没有误删）', () {
      final Set<String> labels = allLabels();
      // 语料（脱敏版）里出现的字段标签共 16 个，其中 3 个是敏感项
      // （入学考号、身份证编号、毕(结)业证书号 + 学士证书号 —— 后两者
      // 名字不同但都命中「证书号」，所以实际被剔的是 3 个）。
      // 因此解析结果应是 13 个。这个等式比「大于某个数」更能发现误伤：
      // 少一个正常字段时它会立刻失败。
      expect(labels.length, 13, reason: '原文 16 个字段 − 3 个敏感项 = 13；数字变了说明过滤出了偏差');
    });
  });

  test('实际落盘的是过滤后的字段，并且升级会删除旧 HTML 和临时文件', () async {
    final Directory dir = await Directory.systemTemp.createTemp(
      'profile_cache_test',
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
    final String legacyKey = PageCache.keyOf('20250001', 'profile');
    final String key = PageCache.keyOf('20250001', kCacheProfile);
    final String html = _fixture();
    await PageCache.write(legacyKey, html);
    final File legacy = dir.listSync().whereType<File>().single;
    final File interrupted = await legacy.copy('${legacy.path}.tmp');
    final loader = PageDataLoader<StudentProfile>(
      key: key,
      fetch: () async => html,
      parse: ProfileParser.parse,
      encodeCache: ProfileParser.encodeCache,
      decodeCache: ProfileParser.decodeCache,
      ttl: kTtlProfile,
    );
    await loader.load();
    await PageCache.removeLegacyProfiles();
    expect(PageCache.peek(legacyKey), isNull);
    expect(await legacy.exists(), isFalse);
    expect(await interrupted.exists(), isFalse);
    final String stored = await dir
        .listSync()
        .whereType<File>()
        .single
        .readAsString();
    expect(stored, isNot(contains('<html')));
    expect(stored, isNot(contains('身份证')));
    expect(stored, isNot(contains('110101200001010000')));
    expect(stored, isNot(contains('25110101100001')));
    PageCache.clearMemoryForTest();
    final StudentProfile? restored = await loader.loadCached();
    expect(restored?.name, p.name);
    expect(restored?.studentId, p.studentId);
  });
}
