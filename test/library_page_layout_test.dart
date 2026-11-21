import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/screens/library_page.dart';
import 'package:mubangumi/state/background_controller.dart';
import 'package:mubangumi/state/session_controller.dart';
import 'package:mubangumi/state/subject_view_controller.dart';
import 'package:mubangumi/widgets/app_background.dart';
import 'package:mubangumi/widgets/subject_widgets.dart';

import 'support/background_fixtures.dart';
import 'support/library_batch_fixtures.dart';
import 'support/ux_visuals.dart';

const _stage = String.fromEnvironment('LIBRARY_RENDER');
const _renderPath = '.dart_tool/library-page-refactor/render';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory scratch;
  late File wallpaper;
  setUpAll(() async {
    scratch = await Directory.systemTemp.createTemp('library-page-layout-');
    wallpaper = await backgroundTestImage(scratch, patterned: true);
  });
  tearDownAll(() async {
    await wallpaper.delete();
    await scratch.delete();
  });
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  for (final width in [320.0, 390.0, 1200.0]) {
    for (final scale in [1.0, 1.8]) {
      for (final dark in [false, true]) {
        for (final custom in [false, true]) {
          final label =
              '${width.toInt()}-$scale-${dark ? 'dark' : 'light'}-'
              '${custom ? 'wallpaper' : 'plain'}';
          testWidgets('library renders all modes at $label', (tester) async {
            tester.view.physicalSize = Size(width, width < 500 ? 900 : 1000);
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            final key = GlobalKey();
            final base = await uxTheme(tester, dark: dark);
            final settings = AppBackgroundSettings(
              enabled: custom,
              imagePath: wallpaper.path,
              blur: 22,
              dim: .22,
            );
            final session = BatchTestSession(
              BatchTestApi([
                for (var id = 1; id <= 8; id++) batchFixtureCollection(id),
              ]),
              MemoryBatchQueue(),
            );
            await tester.pumpWidget(
              ProviderScope(
                overrides: [sessionProvider.overrideWith((ref) => session)],
                child: MaterialApp(
                  theme: applyBackgroundTheme(base, settings),
                  builder: (context, child) => MediaQuery(
                    data: MediaQuery.of(
                      context,
                    ).copyWith(textScaler: TextScaler.linear(scale)),
                    child: RepaintBoundary(
                      key: key,
                      child: custom
                          ? BackgroundWallpaper(
                              settings: settings,
                              child: child!,
                            )
                          : child!,
                    ),
                  ),
                  home: const Scaffold(
                    body: LibraryPage(
                      initialSubjectType: null,
                      initialCollectionType: null,
                      rememberFilters: false,
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();
            if (custom) await _waitForWallpaper(tester);
            final scroll = tester
                .widget<CustomScrollView>(find.byType(CustomScrollView))
                .controller;
            expect(find.byType(SubjectTile), findsWidgets);
            await _capture(tester, key, '$label-default');

            await _selectView(tester, '列表视图');
            expect(_columns(tester), 1);
            expect(find.byType(SubjectPosterCard), findsNothing);
            await _capture(tester, key, '$label-list');

            await _selectView(tester, '一行 2 个');
            expect(_columns(tester), 2);
            expect(find.byType(SubjectPosterCard), findsWidgets);
            await _capture(tester, key, '$label-two');

            await _selectView(tester, '一行 3 个');
            expect(_columns(tester), 3);
            expect(find.byType(SubjectPosterCard), findsWidgets);
            await _capture(tester, key, '$label-three');

            await tester.tap(
              find.byKey(const ValueKey('library-selection-toggle')),
            );
            await tester.pumpAndSettle();
            final select = find.byKey(const ValueKey('library-select-1'));
            await tester.ensureVisible(select);
            await tester.pumpAndSettle();
            await tester.tap(select);
            await tester.pumpAndSettle();
            expect(find.text('已选 1 部'), findsOneWidget);
            expect(_columns(tester), 1);
            await _capture(tester, key, '$label-selection');

            await tester.tap(find.text('退出多选'));
            scroll!.jumpTo(0);
            await tester.pumpAndSettle();
            await tester.tap(
              width < 500 ? find.byTooltip('筛选') : find.text('筛选'),
            );
            await tester.pumpAndSettle();
            expect(find.text('筛选与排序'), findsOneWidget);
            await _capture(tester, key, '$label-filters');
            expect(tester.takeException(), isNull);
            expect(
              tester
                  .widget<CustomScrollView>(find.byType(CustomScrollView))
                  .controller,
              same(scroll),
            );
          });
        }
      }
    }
  }
}

int _columns(WidgetTester tester) =>
    (tester.widget<SliverGrid>(find.byType(SliverGrid)).gridDelegate
            as SliverGridDelegateWithFixedCrossAxisCount)
        .crossAxisCount;

Future<void> _selectView(WidgetTester tester, String label) async {
  await tester.tap(find.byTooltip('切换视图'));
  await tester.pumpAndSettle();
  await tester.tap(
    find.widgetWithText(CheckedPopupMenuItem<SubjectView>, label),
  );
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
  await tester.pumpAndSettle();
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String label) async {
  if (_stage.isEmpty) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    try {
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final bytes = png.buffer.asUint8List();
      final output = File('$_renderPath/$_stage/$label.png');
      await output.parent.create(recursive: true);
      await output.writeAsBytes(bytes);
      if (_stage == 'after') {
        final before = await File(
          '$_renderPath/before/$label.png',
        ).readAsBytes();
        expect(
          listEquals(await _pixels(before), await _pixels(bytes)),
          isTrue,
          reason: '$label must match the baseline pixels',
        );
      }
    } finally {
      image.dispose();
    }
  });
}

Future<Uint8List> _pixels(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  try {
    final frame = await codec.getNextFrame();
    try {
      return (await frame.image.toByteData())!.buffer.asUint8List();
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}
