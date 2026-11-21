import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/insights/collection_insights.dart';
import '../core/insights/collection_summary.dart';
import '../core/insights/collection_year_review.dart';
import '../core/theme/anime_icon.dart';
import '../features/collection/presentation/collection_stats_actions.dart';
import '../features/collection/presentation/collection_stats_annual.dart';
import '../features/collection/presentation/collection_stats_memories_sheet.dart';
import '../features/collection/presentation/collection_stats_overview.dart';
import '../models/bangumi_models.dart';
import '../models/collection_coverage.dart';
import '../navigation/app_destination.dart';
import '../widgets/content_loading.dart';

class CollectionStatsPage extends StatefulWidget {
  const CollectionStatsPage({
    super.key,
    required this.username,
    this.displayName,
    required this.collections,
    this.isLoading = false,
    this.isCached = false,
    this.coverage,
    this.computeSummary,
  });

  final String username;
  final String? displayName;
  final List<UserCollection> collections;
  final bool isLoading;
  final bool isCached;
  final CollectionCoverage? coverage;
  final Future<CollectionSummary> Function(CollectionSummaryInput)?
  computeSummary;

  @override
  State<CollectionStatsPage> createState() => _CollectionStatsPageState();
}

class _CollectionStatsPageState extends State<CollectionStatsPage> {
  CollectionStatistics _statistics = CollectionStatistics([]);
  List<UserCollection> _filtered = const [];
  CollectionYearReview? _review;
  SubjectType? _subjectType;
  bool _annual = false;
  int _overviewSection = 0;
  int _annualSection = 0;
  int? _month;
  int? _year;
  int? _selectedYear;
  CollectionMemoryOrder _order = CollectionMemoryOrder.highest;
  bool _exporting = false;
  bool _choosingExport = false;
  final _exportButtonKey = GlobalKey();
  bool _workerBusy = false, _recomputing = false, _hasSummary = false;
  int _summaryRevision = 0;
  ({int revision, CollectionSummaryInput input})? _pendingSummary;
  String? _summaryError;

  @override
  void initState() {
    super.initState();
    _recompute();
  }

  @override
  void didUpdateWidget(covariant CollectionStatsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.username != widget.username) {
      _hasSummary = false;
      _filtered = const [];
      _statistics = CollectionStatistics([]);
      _year = null;
      _selectedYear = null;
      _review = null;
    }
    if (oldWidget.collections != widget.collections ||
        oldWidget.username != widget.username) {
      _recompute();
    }
  }

  void _recompute() {
    final revision = ++_summaryRevision;
    final input = (
      collections: widget.collections,
      type: _subjectType,
      year: _selectedYear,
      currentYear: DateTime.now().year,
    );
    _summaryError = null;
    if (widget.collections.length < 500) {
      _pendingSummary = null;
      _applySummary(summarizeCollections(input));
      return;
    }
    _recomputing = true;
    _pendingSummary = (revision: revision, input: input);
    if (!_workerBusy) unawaited(_drainSummaries());
  }

  void _applySummary(CollectionSummary summary) {
    _filtered = summary.items;
    _statistics = summary.statistics;
    _review = summary.review;
    _year = summary.review.year;
    _hasSummary = true;
    _recomputing = false;
  }

  Future<void> _drainSummaries() async {
    _workerBusy = true;
    try {
      while (mounted && _pendingSummary != null) {
        final request = _pendingSummary!;
        _pendingSummary = null;
        try {
          final summary =
              await (widget.computeSummary?.call(request.input) ??
                  compute(summarizeCollections, request.input));
          if (mounted && request.revision == _summaryRevision) {
            setState(() => _applySummary(summary));
          }
        } catch (_) {
          if (mounted && request.revision == _summaryRevision) {
            setState(() {
              _recomputing = false;
              _summaryError = '统计暂时未能完成，请重试';
            });
          }
        }
      }
    } finally {
      _workerBusy = false;
    }
  }

  void _selectType(SubjectType? type) {
    if (_subjectType == type) return;
    setState(() {
      _subjectType = type;
      _month = null;
      _recompute();
    });
  }

  void _browse(String title, Iterable<UserCollection> items) {
    showCollectionStatsMemoriesSheet(
      context,
      title: title,
      items: items,
      readOrder: () => _order,
      onOpenSubject: _openSubject,
    );
  }

  void _openSubject(BuildContext context, Subject subject) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => SubjectRoute(subject: subject)),
    );
  }

  Future<void> _exportJson() async {
    if (_exporting || _choosingExport) return;
    return exportCollectionStatsJson(
      context,
      exportButtonKey: _exportButtonKey,
      readUsername: () => widget.username,
      readCollections: () => widget.collections,
      readCoverage: () => widget.coverage,
      isMounted: () => mounted,
      onChoose: () => setState(() => _choosingExport = true),
      onExport: () => setState(() {
        _choosingExport = false;
        _exporting = true;
      }),
      onFinished: () => setState(() {
        _exporting = false;
        _choosingExport = false;
      }),
      showSnackBar: (snackBar) =>
          ScaffoldMessenger.of(context).showSnackBar(snackBar),
    );
  }

  @override
  Widget build(BuildContext context) {
    final years = {DateTime.now().year, ?_year, ..._statistics.years}.toList()
      ..sort((a, b) => b.compareTo(a));
    return Scaffold(
      appBar: collectionStatsAppBar(
        annual: _annual,
        exporting: _exporting,
        exportButtonKey: _exportButtonKey,
        onExport: _exporting || _choosingExport ? null : _exportJson,
        onShare: () => showCollectionStatsShareSheet(
          context,
          username: widget.username,
          displayName: _name,
          collections: widget.collections,
          subjectType: _subjectType,
          year: _annual ? _year : null,
          partial:
              widget.isLoading ||
              widget.isCached ||
              widget.coverage?.isComplete == false,
        ),
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: ListView(
              key: PageStorageKey('stats:$_annual'),
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 40),
              children: [
                LoadingStatus(
                  active: _recomputing,
                  message: _hasSummary ? '正在更新统计，暂时显示上一结果' : '正在整理收藏统计',
                ),
                if (_summaryError != null)
                  TextButton(
                    onPressed: () => setState(_recompute),
                    child: Text(_summaryError!),
                  ),
                if (widget.coverage?.isComplete == false &&
                    !widget.isLoading) ...[
                  Text(
                    widget.coverage!.notice,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.isLoading || widget.isCached) ...[
                  if (widget.isLoading) const LinearProgressIndicator(),
                  const SizedBox(height: 8),
                  Text(
                    widget.isLoading
                        ? '收藏同步中 · 先展示已加载的记录，统计会自动更新'
                        : '当前使用本机收藏快照，联网同步后会自动更新',
                  ),
                  const SizedBox(height: 14),
                ],
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(
                        value: false,
                        icon: AnimeIcon(Icons.donut_small_rounded),
                        label: Text('收藏概览'),
                      ),
                      ButtonSegment(
                        value: true,
                        icon: AnimeIcon(Icons.auto_awesome_rounded),
                        label: Text('年度回顾'),
                      ),
                    ],
                    selected: {_annual},
                    showSelectedIcon: false,
                    onSelectionChanged: (value) => setState(() {
                      _annual = value.first;
                      _month = null;
                    }),
                  ),
                ),
                const SizedBox(height: 14),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      ChoiceChip(
                        label: const Text('全部类型'),
                        selected: _subjectType == null,
                        onSelected: (_) => _selectType(null),
                      ),
                      for (final type in SubjectType.values) ...[
                        const SizedBox(width: 8),
                        ChoiceChip(
                          label: Text(type.label),
                          selected: _subjectType == type,
                          onSelected: (_) => _selectType(type),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                if (_annual) ...[
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '$_name 的这一年',
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      DropdownButton<int>(
                        borderRadius: BorderRadius.circular(16),
                        dropdownColor: Theme.of(context).colorScheme.surface,
                        value: _year ?? DateTime.now().year,
                        underline: const SizedBox.shrink(),
                        items: [
                          for (final year in years)
                            DropdownMenuItem(
                              value: year,
                              child: Text('$year 年'),
                            ),
                        ],
                        onChanged: (year) {
                          if (year == null) return;
                          setState(() {
                            _year = year;
                            _selectedYear = year;
                            _month = null;
                            _recompute();
                          });
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (_hasSummary)
                    ...collectionAnnualSections(
                      review: _review!,
                      undatedTotal: _statistics.undatedTotal,
                      year: _year,
                      month: _month,
                      section: _annualSection,
                      order: _order,
                      onSectionChanged: (value) =>
                          setState(() => _annualSection = value),
                      onMonthSelected: (month) => setState(() {
                        _month = _month == month ? null : month;
                        _annualSection = 1;
                      }),
                      onOrderChanged: (order) => setState(() => _order = order),
                      onClearMonth: () => setState(() => _month = null),
                      onBrowse: _browse,
                      onOpenSubject: _openSubject,
                    )
                  else
                    const ContentSkeleton(),
                ] else if (_hasSummary)
                  ...collectionOverviewSections(
                    name: _name,
                    statistics: _statistics,
                    items: _filtered,
                    subjectType: _subjectType,
                    partial: widget.coverage?.isComplete == false,
                    section: _overviewSection,
                    onSectionChanged: (value) =>
                        setState(() => _overviewSection = value),
                    onBrowse: _browse,
                  )
                else
                  const ContentSkeleton(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String get _name => widget.displayName?.trim().isNotEmpty == true
      ? widget.displayName!.trim()
      : widget.username;
}
