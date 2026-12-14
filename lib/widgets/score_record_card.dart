import 'package:flutter/material.dart';

import '../model/models.dart';
import '../theme/theme.dart';
import 'state_views.dart';

/// 成绩列表中的单门课程卡片。
///
/// 成绩区域使用固定的最小宽度，课程名称占用剩余空间并限制行数。
/// 元数据显示在下一行，长课程名称和「不及格」这类文本不会互相挤压。
class ScoreRecordCard extends StatelessWidget {
  const ScoreRecordCard({required this.record, super.key});

  final ScoreRecord record;

  @override
  Widget build(BuildContext context) {
    final TextStyle metadata = TextStyle(
      fontSize: 12,
      color: context.textSecondary,
    );
    final String score = record.score.isEmpty ? '—' : record.score;
    return SectionCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Text(
                  record.courseName,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                    color: context.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: Gaps.m),
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 72, maxWidth: 96),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: <Widget>[
                    Text(
                      score,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        fontSize: 22,
                        height: 1.05,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                        color: record.isFail
                            ? context.dangerColor
                            : context.textPrimary,
                      ),
                    ),
                    if (record.gpaNumber() >= 0)
                      Text(
                        '绩点 ${record.gpa}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: metadata,
                      ),
                  ],
                ),
              ),
            ],
          ),
          if (_metadata.isNotEmpty) ...<Widget>[
            const SizedBox(height: 7),
            Wrap(
              spacing: 8,
              runSpacing: 3,
              children: <Widget>[
                for (final String item in _metadata)
                  Text(item, style: metadata),
              ],
            ),
          ],
        ],
      ),
    );
  }

  List<String> get _metadata => <String>[
    if (record.credit.isNotEmpty) '${record.credit} 学分',
    if (record.courseNature.isNotEmpty) record.courseNature,
    if (record.examType.isNotEmpty && record.examType != '正常考试')
      record.examType,
    if (record.courseCode.isNotEmpty) record.courseCode,
  ];
}
