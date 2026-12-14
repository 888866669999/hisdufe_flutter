/// 用本学期的课程和作息计算待发通知，不依赖系统闹钟或 Flutter。
library;

import '../common/constants.dart';
import '../common/week_calc.dart';
import 'models.dart';

class PendingNotice {
  const PendingNotice({
    required this.at,
    required this.title,
    required this.content,
    required this.key,
  });

  /// 计划触发时刻（毫秒时间戳），不是系统实际送达时刻。
  final int at;
  final String title;
  final String content;
  final String key;
}

class SectionStart {
  const SectionStart(this.label, this.start, this.startMinutes);

  final String label;
  final String start;
  final int startMinutes;
}

class ReminderPlan {
  static int toMinutes(String hhmm) {
    final List<String> parts = hhmm.split(':');
    if (parts.length != 2) return -1;
    final int? hour = int.tryParse(parts[0]);
    final int? minute = int.tryParse(parts[1]);
    if (hour == null ||
        minute == null ||
        hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59) {
      return -1;
    }
    return hour * 60 + minute;
  }

  /// 从第 1 周周一开始按教学周排期，即使现在还未开学也不漏排。
  static List<PendingNotice> buildUpcoming(
    Timetable? timetable,
    String startMonday,
    int advanceMinutes,
    int maxWeeks,
    List<SectionStart> sections,
    DateTime now, {
    DateTime Function(int year, int month, int day, int hour, int minute)?
    classTime,
  }) {
    final DateParts? start = WeekCalc.parse(startMonday);
    if (timetable == null ||
        start == null ||
        maxWeeks <= 0 ||
        sections.isEmpty) {
      return <PendingNotice>[];
    }
    // 教学日期按日历推进，绝不靠 week=0 的课表展示逻辑过滤。
    final DateTime date = DateTime.utc(start.year, start.month, start.day);
    final DateTime monday = date.subtract(Duration(days: date.weekday - 1));
    final DateTime Function(int, int, int, int, int) atTime =
        classTime ??
        (int y, int m, int d, int h, int min) => now.isUtc
            ? DateTime.utc(y, m, d, h, min)
            : DateTime(y, m, d, h, min);
    final List<PendingNotice> out = <PendingNotice>[];
    final Set<String> seen = <String>{};
    for (int offset = 0; offset < maxWeeks * 7; offset++) {
      final DateTime day = monday.add(Duration(days: offset));
      final int week = offset ~/ 7 + 1;
      final int col = offset % 7;
      for (int row = 0; row < kSectionRows && row < sections.length; row++) {
        final CellData? cell = timetable.findCell(row, col);
        final SectionStart section = sections[row];
        if (cell == null ||
            section.startMinutes < 0 ||
            section.startMinutes >= 1440) {
          continue;
        }
        final int at =
            atTime(
                  day.year,
                  day.month,
                  day.day,
                  section.startMinutes ~/ 60,
                  section.startMinutes % 60,
                )
                .subtract(Duration(minutes: advanceMinutes.clamp(0, 1440)))
                .millisecondsSinceEpoch;
        if (at <= now.millisecondsSinceEpoch) continue;
        for (final CourseEntry course in cell.entries) {
          if (course.courseName.isEmpty || !course.isActiveInWeek(week)) {
            continue;
          }
          final String key =
              '${WeekCalc.fromDate(day)}|$row|'
              '${course.courseName}|${course.room}|${course.campus}|${course.teacher}';
          if (!seen.add(key)) continue;
          final String place = <String>[
            course.room,
            course.campus,
          ].where((String s) => s.isNotEmpty).join(' · ');
          final String details = <String>[
            '${section.start} ${section.label}',
            if (place.isNotEmpty) place,
            if (course.teacher.isNotEmpty) course.teacher,
          ].join(' · ');
          out.add(
            PendingNotice(
              at: at,
              title: course.courseName,
              content: details,
              key: key,
            ),
          );
        }
      }
    }
    out.sort((PendingNotice a, PendingNotice b) => a.at.compareTo(b.at));
    return out;
  }

  static List<SectionStart> defaultSections() => kSections
      .map((SectionDef s) => SectionStart(s.label, s.start, toMinutes(s.start)))
      .toList();
}
