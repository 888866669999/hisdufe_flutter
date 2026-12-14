import 'package:flutter/material.dart';

import '../theme/glass_kit.dart';
import '../theme/theme.dart';
import 'glass_picker_field.dart';

/// 成绩页的学期筛选与课程搜索。
class ScoreFilterBar extends StatelessWidget {
  const ScoreFilterBar({
    required this.semesterLabel,
    required this.onPickSemester,
    required this.searchController,
    required this.onSearchChanged,
    required this.onClearSearch,
    super.key,
  });

  final String semesterLabel;
  final VoidCallback onPickSemester;
  final TextEditingController searchController;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gaps.page, 4, Gaps.page, 8),
      child: Row(
        children: <Widget>[
          Expanded(
            flex: 5,
            child: GlassPickerField(
              label: '',
              value: semesterLabel,
              compact: true,
              centered: true,
              onTap: onPickSemester,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 6,
            child: GlassKit.fieldBackdrop(
              context,
              child: TextField(
                controller: searchController,
                textInputAction: TextInputAction.search,
                style: TextStyle(fontSize: 14, color: context.textPrimary),
                decoration: InputDecoration(
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  hintText: '搜索课程',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  prefixIconConstraints: const BoxConstraints(minWidth: 36),
                  suffixIcon: searchController.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清除搜索',
                          icon: const Icon(Icons.clear, size: 16),
                          onPressed: onClearSearch,
                        ),
                  suffixIconConstraints: const BoxConstraints(
                    minWidth: 38,
                    minHeight: 38,
                  ),
                ),
                onChanged: onSearchChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
