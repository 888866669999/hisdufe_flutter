import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hisdufe_jw/common/constants.dart';
import 'package:hisdufe_jw/data/app_state.dart';
import 'package:hisdufe_jw/data/page_cache.dart';
import 'package:hisdufe_jw/data/pref_store.dart';
import 'package:hisdufe_jw/network/cookie_jar.dart';
import 'package:hisdufe_jw/network/qz_api.dart';
import 'package:hisdufe_jw/pages/score_page.dart';
import 'package:hisdufe_jw/theme/theme.dart';
import 'package:hisdufe_jw/widgets/glass_picker_field.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _first = '2025-2026-1';
const String _second = '2025-2026-2';

class _ScoresApi extends QzApi {
  _ScoresApi() : super(CookieJar());

  final Map<String, Completer<String>> responses =
      <String, Completer<String>>{};

  @override
  Future<String> getScoresHtml(String semester) =>
      responses.putIfAbsent(semester, Completer<String>.new).future;

  @override
  Future<String> getScoreSemestersHtml() async =>
      '''
    <select name="kksj">
      <option value="$_first">$_first</option>
      <option value="$_second">$_second</option>
    </select>
  ''';
}

String _scores(List<(String, String, String)> rows) =>
    '''
  <table id="dataList">
    <tr><th>开课学期</th><th>课程编号</th><th>课程名称</th><th>成绩</th><th>学分</th><th>绩点</th></tr>
    ${rows.map(((String, String, String) row) => '<tr><td>${row.$1}</td><td>${row.$2}</td><td>${row.$3}</td><td>83</td><td>3</td><td>3.3</td></tr>').join()}
  </table>
''';

String _scoreWith(String semester, String code, String name, String score) =>
    '''
  <table id="dataList">
    <tr><th>开课学期</th><th>课程编号</th><th>课程名称</th><th>成绩</th><th>学分</th><th>绩点</th></tr>
    <tr><td>$semester</td><td>$code</td><td>$name</td><td>$score</td><td>3</td><td></td></tr>
  </table>
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _ScoresApi api;
  setUp(
    () => messenger.setMockMethodCallHandler(pathProvider, (_) async => null),
  );
  tearDown(() => messenger.setMockMethodCallHandler(pathProvider, null));

  Future<void> openPage(WidgetTester tester, String term) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(() async {
      FlutterSecureStorage.setMockInitialValues(<String, String>{});
      SharedPreferences.setMockInitialValues(<String, Object>{
        kKeyLastScoreSemester: term,
      });
      PrefStore.resetCacheForTest();
      await PrefStore.init();
    });
    PageCache.invalidateAll();
    api = _ScoresApi();
    AppState.instance.useApiForTest(api);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.light),
        home: const Scaffold(body: ScorePage()),
      ),
    );
    await tester.pump();
  }

  Future<void> pick(WidgetTester tester, int index) async {
    await tester.tap(find.byType(GlassPickerField));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    final ListWheelScrollView wheel = tester.widget(
      find.byType(ListWheelScrollView),
    );
    (wheel.controller! as FixedExtentScrollController).jumpToItem(index);
    await tester.pump();
    await tester.tap(find.text('确定'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
  }

  testWidgets('切换学期立即清掉旧成绩，忽略失效的响应和其他学期的行', (tester) async {
    await openPage(tester, _first);
    api.responses[_first]!.complete(_scores([(_first, 'A01', '第一学期成绩')]));
    await tester.pumpAndSettle();
    expect(find.text('第一学期成绩'), findsOneWidget);
    expect(find.text('加权绩点'), findsOneWidget);

    // 切到全部学期，再在加载中切到第二学期。
    await pick(tester, 0);
    expect(find.text('第一学期成绩'), findsNothing);
    expect(find.text('加权绩点'), findsNothing);
    final all = api.responses['']!;
    await pick(tester, 2);
    all.complete(_scores([(_first, 'OLD', '迟到的全部学期成绩')]));
    await tester.pump();
    expect(find.text('迟到的全部学期成绩'), findsNothing);
    api.responses[_second]!.complete(
      _scores([(_first, 'A01', '第一学期成绩'), (_second, 'B01', '第二学期成绩')]),
    );
    await tester.pumpAndSettle();
    expect(find.text('第二学期成绩'), findsOneWidget);
    expect(find.text('第一学期成绩'), findsNothing);
    expect(find.text('加权绩点'), findsOneWidget);
    expect(PrefStore.loadLastScoreSemester(), _second);
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏下超长课程名与不及格成绩不会溢出', (tester) async {
    await openPage(tester, _first);
    api.responses[_first]!.complete(
      _scoreWith(
        _first,
        'LONG-001',
        '这是一门课程名称非常非常长的课程，用来确认成绩卡片在手机窄屏上仍然稳定展示',
        '不及格',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('这是一门课程名称'), findsOneWidget);
    expect(find.text('不及格'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('全部学期倒序分组，可用课程编号搜索', (tester) async {
    await openPage(tester, '');
    api.responses['']!.complete(
      _scores([(_first, 'A01', '第一学期课程'), (_second, 'B01', '第二学期课程')]),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text(_second)).dy,
      lessThan(tester.getTopLeft(find.text(_first)).dy),
    );
    await tester.enterText(find.byType(TextField), 'a01');
    await tester.pumpAndSettle();
    expect(find.text('找到 1 条成绩'), findsOneWidget);
    expect(find.text('第一学期课程'), findsOneWidget);
    expect(find.text('第二学期课程'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
