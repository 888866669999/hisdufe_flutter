import 'package:flutter/material.dart';

import '../model/models.dart';
import '../theme/theme.dart';
import 'state_views.dart';

/// 成绩页顶部的统计面板。
class ScoreSummaryCard extends StatelessWidget {
  const ScoreSummaryCard({required this.summary, super.key});

  final ScoreSummary summary;

  @override
  Widget build(BuildContext context) {
    final double gpaCredit = summary.gpaCredit;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Gaps.page),
      child: SectionCard(
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                _Metric(label: '课程数', value: summary.count.toString()),
                _Metric(label: '总学分', value: _credit(summary.totalCredit)),
                _Metric(
                  label: '加权绩点',
                  value: gpaCredit > 0
                      ? summary.weightedGpa.toStringAsFixed(3)
                      : '—',
                  accent: true,
                ),
              ],
            ),
            if (gpaCredit > 0) ...<Widget>[
              const SizedBox(height: Gaps.s),
              Text(
                '绩点统计覆盖 ${_credit(gpaCredit)} 学分',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: context.textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }

  static String _credit(double value) =>
      value.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.value,
    this.accent = false,
  });

  final String label;
  final String value;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: <Widget>[
          Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: context.textSecondary),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 23,
                fontWeight: FontWeight.w700,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
                color: accent ? context.brandColor : context.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
