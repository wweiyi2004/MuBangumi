import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/core/storage/app_database.dart';
import 'package:mubangumi/core/theme/koma_theme.dart';
import 'package:mubangumi/features/anime_scene/ui/anime_scene_screen.dart';
import 'package:mubangumi/features/backup/ui/backup_screen.dart';
import 'package:mubangumi/features/people/ui/people_prefs_screen.dart';
import 'package:mubangumi/features/rss/ui/rss_center_screen.dart';
import 'package:mubangumi/features/schedule/ui/schedule_screen.dart';

void main() {
  Future<void> pumpNarrow(
    WidgetTester tester,
    Widget child, {
    Brightness brightness = Brightness.light,
  }) async {
    final db = AppDatabase.inMemory();

    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildKomaTheme(brightness, const ThemeSettings()),
          home: child,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(db.close);
  }

  testWidgets('Phase 5: ScheduleScreen renders cleanly at 360x780 (light & dark)',
      (tester) async {
    await pumpNarrow(tester, const ScheduleScreen());
    expect(find.text('加番入表'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await pumpNarrow(
      tester,
      const ScheduleScreen(),
      brightness: Brightness.dark,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Phase 5: RssCenterScreen renders all 3 tabs cleanly at 360x780',
      (tester) async {
    await pumpNarrow(tester, const RssCenterScreen());
    expect(find.text('RSS 追番订阅'), findsOneWidget);
    await tester.tap(find.text('规则 (0)'));
    await tester.pump(const Duration(milliseconds: 250));
    await tester.tap(find.text('订阅源 (0)'));
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Phase 5: AnimeSceneScreen, BackupScreen & PeoplePrefsScreen render cleanly',
      (tester) async {
    await pumpNarrow(tester, const AnimeSceneScreen());
    expect(find.text('截图识番'), findsOneWidget);
    expect(find.text('从相册选图'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await pumpNarrow(tester, const BackupScreen());
    expect(find.text('本地数据备份与恢复'), findsOneWidget);
    expect(find.text('导出 JSON 备份'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await pumpNarrow(tester, const PeoplePrefsScreen());
    expect(find.text('备注与屏蔽名单'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
