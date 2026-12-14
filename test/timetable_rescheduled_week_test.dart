/// 教务处调课导致「周次变成多段」时的解析回归
///
/// 真实页面（强智教务「学期理论课表」2026-2027-1，2026-12-14 实采）里，
/// 被部分调课过的课程周次写成逗号分隔的多段：
///   `<font title="周次(节次)">1-5,7-18(周)</font>`   （周一 1-2 节 高等数学A）
///   `<font title="周次(节次)">1-13,15-18(周)</font>` （周一 7-8 节 毛概）
/// 教务处把一节课调到别的日期、又调回原日期之后，强智**不会**把周次合并回
/// `1-18(周)`，仍是多段写法。
///
/// 旧解析 `_applyWeek` 只取第一段正则匹配（1-5 / 1-13），于是从被摘出的
/// 那一周之后，课程在课表 / 提醒 / 桌面卡片上全部判定为「不活跃」——
/// 用户看到的是一整门课凭空消失。
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hisdufe_jw/data/card_snapshot_store.dart';
import 'package:hisdufe_jw/data/pref_store.dart';
import 'package:hisdufe_jw/data/section_time_store.dart';
import 'package:hisdufe_jw/model/models.dart';
import 'package:hisdufe_jw/parser/timetable_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 真实页面里一格的两层结构：`kbcontent1`（隐藏、无教师）与 `kbcontent`（可见、带教师）
String _cell(
  String name,
  String teacher,
  String week,
  String room,
  String campus,
) {
  return '<td>'
      '<div class="kbcontent1" style="display: none;">$name<br>'
      '<font title="周次(节次)">$week</font>'
      '<font title="教室">$room($campus)</font></div>'
      '<div class="kbcontent" style="">$name'
      '<font title="老师">$teacher</font>'
      '<font title="周次(节次)">$week</font><br>'
      '<font title="教室">$room($campus)</font></div>'
      '</td>';
}

String _emptyCell() => '<td>&nbsp;</td>';

String _pageWithMondayFirst(String cell) {
  final String rest = List<String>.filled(6, _emptyCell()).join();
  return '<html><body>'
      '<select id="xnxq01id">'
      '<option value="2026-2027-1" selected="selected">2026-2027-1</option>'
      '</select>'
      '<table id="kbtable">'
      '<tr><th>&nbsp;</th><th>星期一</th><th>星期二</th><th>星期三</th>'
      '<th>星期四</th><th>星期五</th><th>星期六</th><th>星期日</th></tr>'
      '<tr><th>第一、二节</th>$cell$rest</tr>'
      '</table></body></html>';
}

CourseEntry _parseMondayFirst(String weekText) {
  final String html = _pageWithMondayFirst(
    _cell('高等数学A', '陈砚', weekText, '3-201', '章丘'),
  );
  final Timetable tt =
      TimetableParser.parse(html, '2026-2027-1', '').timetable;
  return tt.findCell(0, 0)!.entries.single;
}

void main() {
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    PrefStore.resetCacheForTest();
    await PrefStore.init();
    await SectionTimeStore.resetCacheForTest();
    await SectionTimeStore.load();
  });

  group('多段周次（教务处调课 → 调回）', () {
    test('`1-5,7-18(周)`：第 6 周不上，第 7~18 周都要上', () {
      final CourseEntry e = _parseMondayFirst('1-5,7-18(周)');
      expect(e.weekRanges, <List<int>>[
        <int>[1, 5],
        <int>[7, 18],
      ]);
      expect(e.startWeek, 1, reason: '外包络下限');
      expect(e.endWeek, 18, reason: '外包络上限');
      expect(e.isActiveInWeek(5), isTrue);
      expect(e.isActiveInWeek(6), isFalse, reason: '被摘出的那一周不上');
      expect(e.isActiveInWeek(7), isTrue, reason: '旧解析在这里丢了整段 7-18');
      expect(e.isActiveInWeek(17), isTrue);
      expect(e.isActiveInWeek(18), isTrue);
      expect(e.isActiveInWeek(19), isFalse);
      expect(e.weekSummary(), '1-5,7-18周');
    });

    test('`1-13,15-18(周)`：第 14 周不上，第 15~18 周要上', () {
      final CourseEntry e = _parseMondayFirst('1-13,15-18(周)');
      expect(e.isActiveInWeek(13), isTrue);
      expect(e.isActiveInWeek(14), isFalse);
      expect(e.isActiveInWeek(15), isTrue);
      expect(e.isActiveInWeek(17), isTrue);
      expect(e.isActiveInWeek(18), isTrue);
    });

    test('相邻区间合并：`1-8,9-16(周)` 等价于 `1-16`', () {
      final CourseEntry e = _parseMondayFirst('1-8,9-16(周)');
      expect(e.weekRanges, <List<int>>[
        <int>[1, 16],
      ]);
      expect(e.isActiveInWeek(9), isTrue);
      expect(e.weekSummary(), '1-16周');
    });

    test('离散周次：`1,3,5(周)`', () {
      final CourseEntry e = _parseMondayFirst('1,3,5(周)');
      expect(e.weekRanges, <List<int>>[
        <int>[1, 1],
        <int>[3, 3],
        <int>[5, 5],
      ]);
      expect(e.isActiveInWeek(1), isTrue);
      expect(e.isActiveInWeek(2), isFalse);
      expect(e.isActiveInWeek(3), isTrue);
      expect(e.isActiveInWeek(5), isTrue);
      expect(e.isActiveInWeek(6), isFalse);
    });

    test('单周 `10(周)` 仍正常（调课当周的加课条目）', () {
      final CourseEntry e = _parseMondayFirst('10(周)');
      expect(e.isActiveInWeek(10), isTrue);
      expect(e.isActiveInWeek(9), isFalse);
      expect(e.isActiveInWeek(11), isFalse);
    });

    test('单双周与多段组合：`1-5,7-18(单周)` 仍按奇偶过滤', () {
      final CourseEntry e = _parseMondayFirst('1-5,7-18(单周)');
      expect(e.parity, 1);
      expect(e.isActiveInWeek(7), isTrue);
      expect(e.isActiveInWeek(8), isFalse);
      expect(e.isActiveInWeek(6), isFalse);
    });

    test('没有 <font> 语义标签时的文本兜底也能认出多段周次', () {
      final String cell = '<td><div class="kbcontent">高等数学A<br>'
          '1-5,7-18(周)<br>3-201(章丘)</div></td>';
      final Timetable tt = TimetableParser.parse(
        _pageWithMondayFirst(cell),
        '2026-2027-1',
        '',
      ).timetable;
      final CourseEntry e = tt.findCell(0, 0)!.entries.single;
      expect(e.weekRanges, <List<int>>[
        <int>[1, 5],
        <int>[7, 18],
      ]);
      expect(e.isActiveInWeek(10), isTrue);
      expect(e.isActiveInWeek(6), isFalse);
    });
  });

  group('多段周次的持久化与下游', () {
    test('toJson/fromJson 往返保留分段；老缓存无 ranges 时退回单段', () {
      final CourseEntry e = _parseMondayFirst('1-5,7-18(周)');
      final CourseEntry back = CourseEntry.fromJson(
        jsonDecode(jsonEncode(e.toJson())) as Map<String, dynamic>,
      );
      expect(back.weekRanges, <List<int>>[
        <int>[1, 5],
        <int>[7, 18],
      ]);
      expect(back.isActiveInWeek(10), isTrue);
      expect(back.weekSummary(), '1-5,7-18周');

      // 老版本缓存：只有 startWeek/endWeek，没有 ranges
      final CourseEntry old = CourseEntry.fromJson(<String, dynamic>{
        'id': 'srv-0-0-高等数学A-1-18-0',
        'name': '高等数学A',
        'startWeek': 1,
        'endWeek': 18,
        'parity': 0,
      });
      expect(old.weekRanges, isEmpty);
      expect(old.isActiveInWeek(10), isTrue);
      expect(old.weekSummary(), '1-18周');
    });

    test('桌面卡片周级载荷带上 ranges，且当日快照按多段过滤', () {
      final Timetable tt = Timetable(
        semester: '2026-2027-1',
        cells: <CellData>[
          CellData(row: 0, col: 0, entries: <CourseEntry>[
            _parseMondayFirst('1-5,7-18(周)'),
          ]),
        ],
      );
      final Map<String, dynamic> week = jsonDecode(
        jsonEncode(CardSnapshotStore.buildWeek(tt, '2026-08-24')),
      ) as Map<String, dynamic>;
      final List<dynamic> days = week['days'] as List<dynamic>;
      final Map<String, dynamic> item =
          (days[0] as List<dynamic>).single as Map<String, dynamic>;
      expect(item['ranges'], <dynamic>[
        <dynamic>[1, 5],
        <dynamic>[7, 18],
      ]);

      // 2026-12-14 是第 17 周周一：旧解析 startWeek=1,endWeek=5 会漏掉这节课。
      final CardSnapshot snap =
          CardSnapshotStore.build(tt, '2026-08-24', DateTime(2026, 12, 14, 9));
      expect(snap.week, 17);
      expect(
        snap.courses.map((CardCourse c) => c.name),
        contains('高等数学A'),
      );

      // 第 6 周周一（2026-09-28）：该课不上
      final CardSnapshot w6 =
          CardSnapshotStore.build(tt, '2026-08-24', DateTime(2026, 9, 28, 9));
      expect(w6.week, 6);
      expect(w6.courses, isEmpty);
    });
  });
}
