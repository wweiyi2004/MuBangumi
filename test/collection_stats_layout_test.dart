import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/core/insights/collection_year_review.dart';
import 'package:mubangumi/models/bangumi_models.dart';
import 'package:mubangumi/navigation/app_destination.dart';
import 'package:mubangumi/screens/collection_stats_page.dart';
import 'package:mubangumi/state/background_controller.dart';
import 'package:mubangumi/widgets/app_background.dart';

import 'support/background_fixtures.dart';
import 'support/ux_visuals.dart';

const _stage = String.fromEnvironment('COLLECTION_STATS_RENDER');
const _renderPath = '.dart_tool/collection-stats-refactor/render';

List<UserCollection> _collections() => [
  for (final (id, rate, month, type) in [
    (1, 9, 1, SubjectType.anime),
    (2, 8, 3, SubjectType.anime),
    (3, 0, 3, SubjectType.book),
    (4, 7, 6, SubjectType.anime),
  ])
    UserCollection.fromJson({
      'subject_id': id,
      'subject_type': type.value,
      'type': 2,
      'rate': rate,
      'updated_at': DateTime(2026, month, 12).toIso8601String(),
      'comment': '保留这一段长一点的收藏短评，方便检查文字换行与检索。',
      'tags': ['日常', if (id == 2) '治愈'],
      'subject': {'id': id, 'type': type.value, 'name': '测试作品 $id'},
    }),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory scratch;
  late File wallpaper;

  setUpAll(() async {
    scratch = await Directory.systemTemp.createTemp('collection-stats-layout-');
    wallpaper = await backgroundTestImage(scratch, patterned: true);
  });
  tearDownAll(() => scratch.delete(recursive: true));

  testWidgets('record sorting stays local and opens the tapped subject', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      AppRouteScope(
        resolve: (destination) => switch (destination) {
          SubjectRoute(:final subject) => Scaffold(
            body: Text('已打开条目 ${subject.id}'),
          ),
          _ => throw StateError('Unexpected test destination'),
        },
        child: MaterialApp(
          home: CollectionStatsPage(
            username: 'fixture',
            collections: _collections(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('年度回顾'));
    await tester.pumpAndSettle();
    final memories = find.widgetWithText(ChoiceChip, '收藏片段');
    await _reveal(tester, memories);
    await tester.tap(memories);
    await tester.pumpAndSettle();
    final records = find.text('查看全部 4 条');
    await _reveal(tester, records);
    await tester.tap(records);
    await tester.pumpAndSettle();

    final sort = find.byType(DropdownButton<CollectionMemoryOrder>);
    await tester.tap(sort.hitTestable().last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('最近更新').hitTestable().last);
    await tester.pumpAndSettle();
    expect(
      tester.widget<DropdownButton<CollectionMemoryOrder>>(sort.last).value,
      CollectionMemoryOrder.newest,
    );
    final top = find.text('测试作品 4').hitTestable().last;
    expect(
      tester.getTopLeft(top).dy,
      lessThan(tester.getTopLeft(find.text('测试作品 1').hitTestable().last).dy),
    );
    await tester.tap(top);
    await tester.pumpAndSettle();
    expect(find.text('已打开条目 4'), findsOneWidget);
    Navigator.of(tester.element(find.text('已打开条目 4'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭记录'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<DropdownButton<CollectionMemoryOrder>>(sort).value,
      CollectionMemoryOrder.highest,
    );
  });

  for (final width in [320.0, 390.0, 1200.0]) {
    for (final scale in [1.0, 1.8]) {
      for (final dark in [false, true]) {
        for (final custom in [false, true]) {
          final label =
              '${width.toInt()}-$scale-${dark ? 'dark' : 'light'}-'
              '${custom ? 'wallpaper' : 'plain'}';
          testWidgets('collection stats layout $label', (tester) async {
            tester.view.physicalSize = Size(width, width < 500 ? 800 : 920);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final boundary = GlobalKey();
            final base = await uxTheme(tester, dark: dark);
            final settings = AppBackgroundSettings(
              enabled: custom,
              imagePath: wallpaper.path,
              glass: .42,
              blur: .35,
              dim: .22,
            );
            await tester.pumpWidget(
              MaterialApp(
                theme: applyBackgroundTheme(base, settings),
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(scale)),
                  child: RepaintBoundary(
                    key: boundary,
                    child: custom
                        ? BackgroundWallpaper(settings: settings, child: child!)
                        : child!,
                  ),
                ),
                home: CollectionStatsPage(
                  username: 'fixture',
                  displayName: '小暮',
                  collections: _collections(),
                ),
              ),
            );
            await tester.pumpAndSettle();
            if (custom) {
              await _waitForWallpaper(tester);
              await tester.pumpAndSettle();
              expect(
                Theme.of(
                  tester.element(find.byType(Scaffold)),
                ).scaffoldBackgroundColor,
                Colors.transparent,
              );
            }
            expect(
              find.byKey(const PageStorageKey('stats:false')),
              findsOneWidget,
            );
            await _capture(tester, boundary, '$label-overview');

            final ratings = find.widgetWithText(ChoiceChip, '评分习惯');
            await _reveal(tester, ratings);
            await tester.tap(ratings);
            await tester.pumpAndSettle();
            await _reveal(tester, find.textContaining('评分中位数'));
            expect(find.byTooltip('8 分 · 1 条收藏'), findsOneWidget);
            await _capture(tester, boundary, '$label-ratings');

            tester.state<ScrollableState>(_pageScroll).position.jumpTo(0);
            await tester.pumpAndSettle();
            await tester.tap(find.text('年度回顾'));
            await tester.pumpAndSettle();
            expect(
              find.byKey(const PageStorageKey('stats:true')),
              findsOneWidget,
            );
            final march = find.byTooltip('3月 · 2 条更新');
            await _reveal(tester, march);
            await _capture(tester, boundary, '$label-months');
            await tester.tap(march);
            await tester.pumpAndSettle();
            final records = find.text('查看全部 2 条');
            await _reveal(tester, records);
            await _capture(tester, boundary, '$label-memories');
            await tester.tap(records);
            await tester.pumpAndSettle();
            expect(find.text('2 / 2 条记录'), findsOneWidget);
            expect(
              find.byType(DropdownButton<CollectionMemoryOrder>).last,
              findsOneWidget,
            );

            tester.view.viewInsets = const FakeViewPadding(bottom: 280);
            await tester.enterText(find.byType(TextField), '治愈');
            await tester.pumpAndSettle();
            expect(find.text('测试作品 2').hitTestable(), findsWidgets);
            expect(find.byTooltip('清空搜索'), findsOneWidget);
            await _capture(tester, boundary, '$label-records-keyboard');
            await tester.tap(find.byTooltip('清空搜索'));
            tester.view.resetViewInsets();
            await tester.pumpAndSettle();
            expect(find.text('2 / 2 条记录'), findsOneWidget);
            await tester.tap(find.byTooltip('关闭记录'));
            await tester.pumpAndSettle();
            expect(find.byTooltip('关闭记录'), findsNothing);
            expect(tester.takeException(), isNull);
          });
        }
      }
    }
  }
}

Finder get _pageScroll => find
    .byWidgetPredicate(
      (widget) =>
          widget is Scrollable && widget.axisDirection == AxisDirection.down,
    )
    .first;

Future<void> _reveal(WidgetTester tester, Finder finder) async {
  await tester.scrollUntilVisible(finder, 190, scrollable: _pageScroll);
  await tester.pumpAndSettle();
}

Future<void> _waitForWallpaper(WidgetTester tester) async {
  await tester.runAsync(() async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!tester
        .widgetList<RawImage>(find.byType(RawImage))
        .any((widget) => widget.image != null)) {
      if (DateTime.now().isAfter(deadline)) {
        throw StateError('The test wallpaper did not render');
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await tester.pump();
    }
  });
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String label) async {
  if (_stage.isEmpty) return;
  await tester.runAsync(() async {
    final render =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await render.toImage();
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    image.dispose();
    final output = File('$_renderPath/$_stage/$label.png');
    await output.parent.create(recursive: true);
    final bytes = png.buffer.asUint8List();
    await output.writeAsBytes(bytes);
    if (_stage == 'after') {
      final before = await File('$_renderPath/before/$label.png').readAsBytes();
      expect(
        listEquals(await _pixels(before), await _pixels(bytes)),
        isTrue,
        reason: '$label must render exactly as it did before extraction',
      );
    }
  });
}

Future<Uint8List> _pixels(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  try {
    final frame = await codec.getNextFrame();
    try {
      final pixels = await frame.image.toByteData();
      return pixels!.buffer.asUint8List();
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}
