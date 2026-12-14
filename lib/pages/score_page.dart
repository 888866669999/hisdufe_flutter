/// 成绩查询、学期汇总与课程搜索。
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../common/constants.dart';
import '../common/result.dart';
import '../data/app_state.dart';
import '../data/page_cache.dart';
import '../data/pref_store.dart';
import '../data/re_auth_service.dart';
import '../model/models.dart';
import '../network/qz_api.dart';
import '../parser/score_parser.dart';
import '../theme/theme.dart';
import '../widgets/app_refresh.dart';
import '../widgets/glass_picker.dart';
import '../widgets/score_filter_bar.dart';
import '../widgets/score_record_card.dart';
import '../widgets/score_summary_card.dart';
import '../widgets/state_views.dart';

class ScorePage extends StatefulWidget {
  const ScorePage({super.key});

  @override
  State<ScorePage> createState() => _ScorePageState();
}

class _ScorePageState extends State<ScorePage> {
  final AppState _app = AppState.instance;
  final TextEditingController _search = TextEditingController();
  final ScrollController _scroll = ScrollController(keepScrollOffset: false);

  String _error = '';
  String _semester = '';
  int _requestGeneration = 0;
  List<ScoreRecord>? _records;
  List<ChoiceItem> _semesters = const <ChoiceItem>[];

  @override
  void initState() {
    super.initState();
    _semester = PrefStore.loadLastScoreSemester();
    unawaited(_load());
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load({
    bool interactive = false,
    bool force = false,
    bool allowRenewal = true,
  }) async {
    interactive = interactive || ReAuthService.consumeUserIntent();
    final int generation = ++_requestGeneration;
    final String semester = _semester;
    final QzApi session = _app.api;
    final String account = _app.account;
    bool current() =>
        mounted &&
        _app.isCurrentSession(session) &&
        generation == _requestGeneration;
    final listLoader = PageDataLoader<List<ScoreRecord>>(
      key: PageCache.keyOf(account, kCacheScoreList, <String>[semester]),
      fetch: () => session.getScoresHtml(semester),
      parse: (String html) => ScoreParser.parse(html, semester: semester),
      ttl: kTtlScoreList,
      isCurrent: current,
    );
    final semesterLoader = PageDataLoader<List<ChoiceItem>>(
      key: PageCache.keyOf(account, kCacheScoreSemesters),
      fetch: session.getScoreSemestersHtml,
      parse: ScoreParser.readSemesters,
      ttl: kTtlScoreSemesters,
      isCurrent: current,
    );
    setState(() {
      _error = '';
      _records ??= listLoader.peek();
      if (_semesters.isEmpty) {
        _semesters = semesterLoader.peek() ?? const <ChoiceItem>[];
      }
    });
    unawaited(_loadSemesters(semesterLoader, current, force: force));

    try {
      if (_records == null) {
        final List<ScoreRecord>? cached = await listLoader.loadCached();
        if (!current()) return;
        if (cached != null) setState(() => _records = cached);
      }
      final List<ScoreRecord> records = (await listLoader.load(
        force: force,
      )).data;
      if (current()) setState(() => _records = records);
    } catch (error) {
      if (!current()) return;
      void showError(String message) {
        setState(() => _error = message.isEmpty ? '需要重新登录' : message);
      }

      if (!allowRenewal) {
        showError(AppError.describe(error));
        return;
      }
      final bool renewed = await ReAuthService.handlePageError(
        error,
        showError,
        interactive: interactive,
        isCurrent: current,
      );
      if (renewed && current()) {
        await _load(force: force, allowRenewal: false);
      }
    }
  }

  Future<void> _loadSemesters(
    PageDataLoader<List<ChoiceItem>> loader,
    bool Function() current, {
    required bool force,
  }) async {
    try {
      final List<ChoiceItem>? cached = await loader.loadCached();
      if (!current()) return;
      if (cached != null && cached.isNotEmpty) {
        setState(() => _semesters = cached);
      }
      final List<ChoiceItem> terms = (await loader.load(force: force)).data;
      if (current() && terms.isNotEmpty) setState(() => _semesters = terms);
    } catch (_) {
      // 学期列表取不到时保留已知选项，成绩查询可以继续。
    }
  }

  Future<void> _pickSemester() async {
    final QzApi session = _app.api;
    final Map<String, String> options = <String, String>{
      '': '全部学期',
      for (final ChoiceItem item in _semesters) item.value: item.label,
    };
    if (_semester.isNotEmpty) options.putIfAbsent(_semester, () => _semester);
    final String? selected = await showGlassPicker<String>(
      context,
      title: '选择学期',
      current: _semester,
      options: <GlassOption<String>>[
        for (final MapEntry<String, String> item in options.entries)
          GlassOption<String>(item.key, item.value),
      ],
    );
    if (selected == null ||
        selected == _semester ||
        !mounted ||
        !_app.isCurrentSession(session)) {
      return;
    }
    setState(() {
      _semester = selected;
      _records = null;
    });
    unawaited(_app.saveScoreSemester(selected, session));
    await _load(interactive: true);
  }

  Future<void> _refresh() => _load(interactive: true, force: true);

  void _updateSearch() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final List<ScoreRecord>? records = _records;
    return Column(
      children: <Widget>[
        _filters(),
        Expanded(
          child: AppRefresh(
            onRefresh: _refresh,
            child: CustomScrollView(
              key: ValueKey<String>(_semester),
              controller: _scroll,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: <Widget>[
                if (records != null && records.isNotEmpty)
                  SliverToBoxAdapter(
                    child: ScoreSummaryCard(
                      summary: ScoreParser.summarize(records),
                    ),
                  ),
                if (_error.isNotEmpty && records != null)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: Gaps.page,
                      ),
                      child: TextButton(
                        onPressed: _refresh,
                        child: Text(
                          '已显示上次成绩 · $_error · 重试',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
                ..._results(records),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _filters() {
    final String label = _semester.isEmpty ? '全部学期' : _semester;
    void pickSemester() {
      FocusManager.instance.primaryFocus?.unfocus();
      unawaited(_pickSemester());
    }

    return ScoreFilterBar(
      semesterLabel: label,
      onPickSemester: pickSemester,
      searchController: _search,
      onSearchChanged: (_) => _updateSearch(),
      onClearSearch: () {
        _search.clear();
        _updateSearch();
      },
    );
  }

  List<Widget> _results(List<ScoreRecord>? records) {
    if (records == null) {
      return <Widget>[
        _fillResults(
          _error.isEmpty
              ? const LoadingView(message: '正在获取成绩…')
              : ErrorView(message: _error, onRetry: _refresh),
        ),
      ];
    }
    if (records.isEmpty) {
      return <Widget>[
        _fillResults(EmptyView(title: _semester.isEmpty ? '暂无成绩' : '所选学期暂无成绩')),
      ];
    }
    final String query = _search.text.trim().toLowerCase();
    final List<ScoreRecord> visible = query.isEmpty
        ? records
        : records
              .where(
                (ScoreRecord record) =>
                    record.courseName.toLowerCase().contains(query) ||
                    record.courseCode.toLowerCase().contains(query),
              )
              .toList();
    if (visible.isEmpty) {
      return <Widget>[_fillResults(const EmptyView(title: '没有匹配的课程'))];
    }
    final groups = <String, List<ScoreRecord>>{};
    for (final ScoreRecord record in visible) {
      final String term = _semester.isEmpty ? record.semester : _semester;
      groups.putIfAbsent(term, () => <ScoreRecord>[]).add(record);
    }
    final List<String> terms = groups.keys.toList()
      ..sort((String a, String b) => b.compareTo(a));
    final bool showTerm =
        _semester.isEmpty && (terms.length > 1 || terms.single.isNotEmpty);
    return <Widget>[
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(
          Gaps.page,
          Gaps.m,
          Gaps.page,
          Gaps.page + Gaps.scrollTail,
        ),
        sliver: SliverMainAxisGroup(
          slivers: <Widget>[
            if (query.isNotEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(bottom: Gaps.s),
                  child: Text(
                    '找到 ${visible.length} 条成绩',
                    style: TextStyle(color: context.textSecondary),
                  ),
                ),
              ),
            for (final String term in terms) ...<Widget>[
              if (showTerm)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(2, Gaps.s, 2, Gaps.s),
                    child: Semantics(
                      header: true,
                      child: Text(
                        term.isEmpty ? '未标明学期' : term,
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          color: context.textSecondary,
                        ),
                      ),
                    ),
                  ),
                ),
              SliverList.separated(
                itemCount: groups[term]!.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (_, int index) =>
                    ScoreRecordCard(record: groups[term]![index]),
              ),
            ],
          ],
        ),
      ),
    ];
  }

  Widget _fillResults(Widget child) => SliverFillRemaining(
    hasScrollBody: false,
    child: Padding(
      padding: const EdgeInsets.only(bottom: Gaps.scrollTail),
      child: child,
    ),
  );
}
