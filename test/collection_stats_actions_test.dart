import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/models/bangumi_models.dart';
import 'package:mubangumi/models/collection_coverage.dart';
import 'package:mubangumi/screens/collection_stats_page.dart';
import 'package:mubangumi/widgets/content_share_sheet.dart';

typedef _Snapshot = ({
  String username,
  List<UserCollection> items,
  CollectionCoverage coverage,
});

void main() {
  FilePicker.platform = _Picker();

  testWidgets('changing accounts while choosing export cancels the request', (
    tester,
  ) async {
    final picker = _installPicker();
    final snapshot = ValueNotifier(_snapshot('alice', [_item(1)]));
    addTearDown(snapshot.dispose);
    await _show(tester, snapshot);
    await _openExport(tester);
    snapshot.value = _snapshot('bob', [_item(2)]);
    await tester.pump();
    await tester.tap(find.text('另存为 JSON'));
    await _waitForExport(tester);
    expect(picker.calls, 0);
    expect(find.textContaining('导出失败'), findsNothing);
  });

  testWidgets('export uses the latest same-account items and coverage', (
    tester,
  ) async {
    final picker = _installPicker();
    final snapshot = ValueNotifier(_snapshot('alice', [_item(1)]));
    addTearDown(snapshot.dispose);
    await _show(tester, snapshot);
    await _openExport(tester);
    snapshot.value = _snapshot('alice', [_item(2), _item(3)], total: 7);
    await tester.pump();
    await tester.tap(find.text('另存为 JSON'));
    await _waitForExport(tester);
    expect(picker.calls, 1);
    final json = jsonDecode(utf8.decode(picker.bytes!)) as Map;
    expect(json['username'], 'alice');
    expect(json['count'], 2);
    expect(json['coverage'], containsPair('loaded_count', 2));
    expect(json['coverage'], containsPair('source_total', 7));
    expect((json['collections'] as List).map((item) => item['subject_id']), [
      2,
      3,
    ]);
  });

  testWidgets('choosing export after the page is removed does not save', (
    tester,
  ) async {
    final picker = _installPicker();
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder(
          valueListenable: visible,
          builder: (context, show, _) => show
              ? CollectionStatsPage(username: 'alice', collections: [_item(1)])
              : const SizedBox.shrink(),
        ),
      ),
    );
    await _openExport(tester);
    visible.value = false;
    await tester.pump();
    await tester.tap(find.text('另存为 JSON'));
    await tester.pumpAndSettle();
    expect(picker.calls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('overview and annual share keep their public collection scope', (
    tester,
  ) async {
    final snapshot = ValueNotifier(
      _snapshot('alice', [
        _item(1),
        _item(2, private: true),
        _item(3, type: SubjectType.book),
        _item(4, year: 2025),
      ]),
    );
    addTearDown(snapshot.dispose);
    await _show(tester, snapshot);
    await tester.tap(find.byTooltip('分享收藏概览'));
    await tester.pumpAndSettle();
    final overview = tester
        .widget<ContentShareSheet>(find.byType(ContentShareSheet))
        .content;
    expect(overview.fileKey, 'collection-alice-overview');
    expect(overview.metrics.first.value, '3');
    expect(overview.detail, contains('已加载记录'));

    await tester.tap(find.byTooltip('关闭分享'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('年度回顾'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ChoiceChip, '动画'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('分享年度回顾'));
    await tester.pumpAndSettle();
    final annual = tester
        .widget<ContentShareSheet>(find.byType(ContentShareSheet))
        .content;
    expect(annual.fileKey, 'collection-alice-2026');
    expect(annual.metrics.first.value, '1');
    expect(annual.detail, '2026 年 · 动画 · 公开收藏 · 已加载记录');
    expect(annual.title, '爱丽丝 的2026 年回顾');
    expect(annual.linkText, isNot(contains('保密作品')));
    expect(tester.takeException(), isNull);
  });
}

_Snapshot _snapshot(
  String username,
  List<UserCollection> items, {
  int total = 5,
}) => (
  username: username,
  items: items,
  coverage: CollectionCoverage(
    loadedCount: items.length,
    sourceTotal: total,
    completeness: CollectionCompleteness.partial,
  ),
);

UserCollection _item(
  int id, {
  int year = 2026,
  SubjectType type = SubjectType.anime,
  bool private = false,
}) => UserCollection.fromJson({
  'subject_id': id,
  'subject_type': type.value,
  'type': 2,
  'rate': 8,
  'private': private,
  'updated_at': DateTime(year, 3, 5).toIso8601String(),
  'subject': {
    'id': id,
    'type': type.value,
    'name': private ? '保密作品' : '公开作品 $id',
  },
});

Future<void> _show(
  WidgetTester tester,
  ValueNotifier<_Snapshot> snapshot,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: ValueListenableBuilder(
        valueListenable: snapshot,
        builder: (context, value, _) => CollectionStatsPage(
          username: value.username,
          displayName: ' 爱丽丝 ',
          collections: value.items,
          coverage: value.coverage,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _openExport(WidgetTester tester) async {
  await tester.tap(find.byTooltip('导出收藏数据'));
  await tester.pumpAndSettle();
  expect(find.text('另存为 JSON'), findsOneWidget);
}

Future<void> _waitForExport(WidgetTester tester) async {
  final exportButton = find.byWidgetPredicate(
    (widget) => widget is IconButton && widget.tooltip == '导出收藏数据',
  );
  await tester.runAsync(() async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (tester.widget<IconButton>(exportButton).onPressed == null) {
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException('The export button did not recover');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump(const Duration(milliseconds: 20));
    }
  });
  await tester.pumpAndSettle();
}

_Picker _installPicker() {
  final original = FilePicker.platform;
  final picker = _Picker();
  FilePicker.platform = picker;
  addTearDown(() => FilePicker.platform = original);
  return picker;
}

class _Picker extends FilePicker {
  int calls = 0;
  Uint8List? bytes;

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    calls++;
    this.bytes = bytes;
    return null;
  }
}
