import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/core/storage/browsing_store.dart';
import 'package:mubangumi/models/bangumi_models.dart';
import 'package:mubangumi/screens/library_page.dart';
import 'package:mubangumi/state/session_controller.dart';
import 'package:mubangumi/state/subject_view_controller.dart';
import 'package:mubangumi/widgets/subject_widgets.dart';

import 'support/library_batch_fixtures.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets(
    'typing invalidates a late preference before the search debounce',
    (tester) async {
      final gate = Completer<Map<String, dynamic>?>();
      final prefs = _Preferences()..pending = gate.future;
      await _show(tester, prefs, _session());
      expect(_visibleIds(tester), {1, 2});
      await tester.enterText(find.byType(TextField), '收藏作品 2');
      gate.complete({'subject_type': 1, 'collection_type': 2});
      await tester.pump(const Duration(milliseconds: 179));
      expect(_visibleIds(tester), {1, 2});
      await tester.pump(const Duration(milliseconds: 1));
      expect(_visibleIds(tester), {2});
      expect(prefs.saved, isEmpty);
    },
  );

  testWidgets('opening filters invalidates an old read even when dismissed', (
    tester,
  ) async {
    final gate = Completer<Map<String, dynamic>?>();
    final prefs = _Preferences()..pending = gate.future;
    await _show(tester, prefs, _session());
    await _openFilters(tester);
    gate.complete({'subject_type': 1, 'collection_type': 2, 'sort': 'rating'});
    await tester.pump();
    await tester.tap(find.widgetWithText(ChoiceChip, '按标题'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.text('筛选与排序'))).pop();
    await tester.pumpAndSettle();
    expect(_visibleIds(tester), {1, 2});
    expect(find.text('已启用：'), findsNothing);
    expect(prefs.saved, isEmpty);
  });

  testWidgets('a filter sheet from another account closes without applying', (
    tester,
  ) async {
    final prefs = _Preferences()..byAccount['batch2'] = {'sort': 'rating'};
    final session = _session();
    await _show(tester, prefs, session);
    await _openFilters(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '按标题'));
    await tester.pumpAndSettle();
    session.switchUser(2);
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用筛选'));
    await tester.pumpAndSettle();
    expect(find.text('筛选与排序'), findsNothing);
    expect(find.text('按我的评分'), findsOneWidget);
    expect(find.text('按标题'), findsNothing);
    expect(prefs.saved, isEmpty);
  });

  testWidgets(
    'editing shortcut filters leaves the regular library preference',
    (tester) async {
      final prefs = _Preferences()
        ..byAccount['batch1'] = {
          'subject_type': 1,
          'collection_type': 2,
          'sort': 'rating',
        };
      await _show(
        tester,
        prefs,
        _session(),
        page: Column(
          children: [
            Builder(
              builder: (context) => TextButton(
                onPressed: () => openCollectionLibrary(
                  context,
                  collectionType: CollectionType.doing,
                ),
                child: const Text('打开快捷收藏'),
              ),
            ),
            const Expanded(child: LibraryPage()),
          ],
        ),
      );
      expect(_visibleIds(tester), {3});
      await tester.tap(find.text('打开快捷收藏'));
      await tester.pumpAndSettle();
      expect(_visibleIds(tester), {1, 2});
      await _openFilters(tester);
      await tester.tap(find.widgetWithText(ChoiceChip, '按标题'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('应用筛选'));
      await tester.pumpAndSettle();
      expect(find.text('按标题'), findsOneWidget);
      expect(prefs.reads, ['batch1']);
      expect(prefs.saved, isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(_visibleIds(tester), {3});
      expect(find.text('按我的评分'), findsOneWidget);
    },
  );

  testWidgets('a search without matches uses the existing empty sliver', (
    tester,
  ) async {
    await _show(tester, _Preferences(), _session());
    await tester.enterText(find.byType(TextField), '不存在的条目');
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.text('没有符合条件的收藏'), findsOneWidget);
    expect(find.byType(SliverFillRemaining), findsOneWidget);
    expect(find.byType(SubjectTile), findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await tester.pump(const Duration(milliseconds: 180));
    expect(_visibleIds(tester), {1, 2});
  });

  for (final poster in [false, true]) {
    testWidgets('next episode and undo are connected in poster=$poster', (
      tester,
    ) async {
      final fixture = batchFixtureCollection(
        1,
        type: SubjectType.anime,
      ).copyWith(episodeStatus: 0);
      final session = BatchTestSession(
        BatchTestApi([fixture]),
        MemoryBatchQueue(),
      );
      await _show(tester, _Preferences(), session);
      if (poster) {
        await tester.tap(find.byTooltip('切换视图'));
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(CheckedPopupMenuItem<SubjectView>, '一行 2 个'),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SubjectPosterCard), findsOneWidget);
      }
      await tester.tap(find.byTooltip('看完下一集'));
      await tester.pumpAndSettle();
      expect(session.batchCollection(1)?.episodeStatus, 1);
      expect(
        tester.widget<SnackBar>(find.byType(SnackBar)).duration,
        const Duration(seconds: 10),
      );
      expect(find.text('撤销'), findsOneWidget);
      if (poster) {
        await tester.pump(const Duration(seconds: 11));
        await tester.pumpAndSettle();
        expect(find.text('撤销'), findsNothing);
        expect(session.pendingEpisodeUndo, isNull);
      } else {
        await tester.tap(find.text('撤销'));
        await tester.pumpAndSettle();
        expect(session.batchCollection(1)?.episodeStatus, 0);
      }
    });
  }
}

BatchTestSession _session() => BatchTestSession(
  BatchTestApi([
    batchFixtureCollection(1, type: SubjectType.anime),
    batchFixtureCollection(2, type: SubjectType.anime),
    batchFixtureCollection(
      3,
      type: SubjectType.book,
    ).copyWith(type: CollectionType.done),
  ]),
  MemoryBatchQueue(),
);

Set<int> _visibleIds(WidgetTester tester) => tester
    .widgetList<SubjectTile>(find.byType(SubjectTile))
    .map((tile) => tile.subject.id)
    .toSet();

Future<void> _show(
  WidgetTester tester,
  _Preferences prefs,
  BatchTestSession session, {
  Widget page = const LibraryPage(),
}) async {
  tester.view.physicalSize = const Size(390, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith((ref) => session),
        browsingRepositoryProvider.overrideWithValue(prefs),
      ],
      child: MaterialApp(home: Scaffold(body: page)),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openFilters(WidgetTester tester) async {
  await tester.tap(find.byTooltip('筛选'));
  await tester.pumpAndSettle();
  expect(find.text('筛选与排序'), findsOneWidget);
}

class _Preferences implements BrowsingRepository {
  final byAccount = <String, Map<String, dynamic>>{};
  final reads = <String>[];
  final saved = <String>[];
  Future<Map<String, dynamic>?>? pending;

  @override
  Future<Map<String, dynamic>?> readLibrary(String account) {
    reads.add(account);
    return pending ?? Future.value(byAccount[account]);
  }

  @override
  Future<void> saveLibrary(
    String account,
    Map<String, dynamic> settings,
  ) async {
    saved.add(account);
    byAccount[account] = Map.of(settings);
  }

  @override
  Future<List<RecentSearch>> readSearches(String account) async => const [];

  @override
  Future<void> rememberSearch(String account, RecentSearch search) async {}

  @override
  Future<void> clearSearches(String account) async {}
}
