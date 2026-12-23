import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/app/koma_shell.dart';
import 'package:mubangumi/core/models/bangumi_models.dart';
import 'package:mubangumi/core/theme/koma_theme.dart';
import 'package:mubangumi/features/community/chat_room_screen.dart';
import 'package:mubangumi/features/community/notify_screen.dart';
import 'package:mubangumi/features/discover/search_screen.dart';
import 'package:mubangumi/features/mono/mono_detail_screen.dart';
import 'package:mubangumi/features/profile/profile_screen.dart';
import 'package:mubangumi/features/qr/user_qr_dialog.dart';
import 'package:mubangumi/features/settings/font_studio_screen.dart';
import 'package:mubangumi/features/settings/settings_screen.dart';
import 'package:mubangumi/features/share/share_studio_sheet.dart';
import 'package:mubangumi/features/updater/update_dialog.dart';

void main() {
  const sampleSubject = BgmSubject(
    id: 400602,
    type: 2,
    name: '葬送のフリーレン',
    nameCn: '葬送的芙莉莲',
    eps: 28,
    airdate: '2023-09-29',
    platform: 'TV',
    metaTags: ['奇幻', '治愈', '漫改', '公路片'],
    rating: BgmRating(
      score: 8.6,
      total: 18420,
      rank: 12,
      counts: [40, 30, 50, 80, 190, 620, 2100, 5120, 6890, 3300],
    ),
  );

  const sampleUser = BgmUser(
    id: 1001,
    username: 'koma_friend',
    nickname: '雪团雀',
    sign: '把喜欢的番剧一格一格点亮',
    stats: BgmUserStats(
      collectCount: 168,
      doingCount: 9,
      wishCount: 42,
      friendsCount: 24,
      groupsCount: 11,
    ),
  );

  const sampleUpdate = AppUpdateInfo(
    version: '1.1.0',
    buildNumber: 2,
    releaseDate: '2026-12-20',
    changelog: '- 强化点格子弹簧触觉动效\n- 升级 HTTP Range 断点续传校验\n- 新增更多 B 站风发现筛选标签',
    apkUrl: 'https://example.com/koma-1.1.0.apk',
    fileSize: 28412928,
    isDemo: true,
  );

  Future<void> pumpAtPhoneSize(
    WidgetTester tester,
    Widget child, {
    Brightness brightness = Brightness.light,
    Size size = const Size(390, 844),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildKomaTheme(brightness, const ThemeSettings()),
          home: child,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 450));
  }

  testWidgets('KomaShell boots and switches all 5 tabs cleanly with zero overflow',
      (tester) async {
    await pumpAtPhoneSize(tester, const KomaShell());

    // Switch through all 5 bottom dock tabs
    for (final label in ['发现', '时光', '超展开', '我的', '追番']) {
      await tester.tap(find.text(label).last);
      await tester.pump(const Duration(milliseconds: 350));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('ProfileScreen compact one-screen layout fits 390x844 and 360x780 cleanly',
      (tester) async {
    await pumpAtPhoneSize(
      tester,
      const ProfileScreen(initialUser: sampleUser, isRootTab: true),
      size: const Size(360, 780),
    );
    expect(find.text('在看'), findsWidgets);
    expect(find.text('最近动态'), findsOneWidget);
    expect(find.text('分类概览'), findsOneWidget);

    // Switch to 分类概览 and verify single-screen fit with zero downward scroll tendency
    await tester.tap(find.text('分类概览'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('全站 5 大品类分布'), findsOneWidget);
    expect(find.text('完整数据洞察 →'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tab_categories')),
        matching: find.byType(SingleChildScrollView),
      ),
      findsNothing,
    );

    // Switch to 最近动态 tab cleanly
    await tester.tap(find.text('最近动态'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);

    // Also audit friend profile with QR scan add-friend banner & 最近动态 tab
    await pumpAtPhoneSize(
      tester,
      const ProfileScreen(
        username: 'koma_friend',
        initialUser: sampleUser,
        isRootTab: false,
        promptAddFriend: true,
      ),
      size: const Size(360, 780),
    );
    expect(find.text('最近动态'), findsOneWidget);
    await tester.tap(find.text('最近动态'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(tester.takeException(), isNull);
  });

  testWidgets('ProfileScreen renders cleanly in dark mode', (tester) async {
    await pumpAtPhoneSize(
      tester,
      const ProfileScreen(initialUser: sampleUser, isRootTab: true),
      brightness: Brightness.dark,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('ChatRoomScreen renders minimalist bubbles & composer with zero overflow',
      (tester) async {
    await pumpAtPhoneSize(
      tester,
      const ChatRoomScreen(peer: sampleUser, initialAttachSubject: sampleSubject),
    );
    expect(find.text('雪团雀'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SettingsScreen & FontStudioScreen render cleanly with zero overflow',
      (tester) async {
    await pumpAtPhoneSize(tester, const SettingsScreen());
    expect(tester.takeException(), isNull);

    await pumpAtPhoneSize(tester, const FontStudioScreen());
    expect(tester.takeException(), isNull);
  });

  testWidgets('ShareStudioSheet, UserQrDialog, and UpdateDialog open cleanly',
      (tester) async {
    await pumpAtPhoneSize(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ElevatedButton(
                  onPressed: () => showShareStudioSheet(
                    context,
                    sampleSubject,
                    userScore: 9,
                    userComment: '温柔得像一场漫长的散步。',
                  ),
                  child: const Text('OPEN_SHARE'),
                ),
                ElevatedButton(
                  onPressed: () => showUserQrDialog(context, sampleUser),
                  child: const Text('OPEN_QR'),
                ),
                ElevatedButton(
                  onPressed: () => showUpdateDialog(context, sampleUpdate),
                  child: const Text('OPEN_UPDATE'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OPEN_SHARE'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('精美卡片'), findsOneWidget);
    expect(find.text('卡片+二维码'), findsOneWidget);
    await tester.ensureVisible(find.text('卡片+二维码'));
    await tester.tap(find.text('卡片+二维码'));
    await tester.pump(const Duration(milliseconds: 250));
    Navigator.of(tester.element(find.text('精美卡片'))).pop();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('OPEN_QR'));
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('@koma_friend'), findsWidgets);
    Navigator.of(tester.element(find.text('@koma_friend').first)).pop();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.text('OPEN_UPDATE'));
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('立即更新'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Notify, Character, Person, and multi-scope Search screens fit 360x780 cleanly',
      (tester) async {
    await pumpAtPhoneSize(
      tester,
      const NotifyScreen(),
      size: const Size(360, 780),
    );
    expect(find.text('电波提醒'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await pumpAtPhoneSize(
      tester,
      const CharacterDetailScreen(
        characterId: 112233,
        initial: BgmCharacter(id: 112233, name: 'Frieren', nameCn: '芙莉莲'),
      ),
      size: const Size(360, 780),
    );
    expect(find.text('芙莉莲'), findsWidgets);
    expect(tester.takeException(), isNull);

    await pumpAtPhoneSize(
      tester,
      const PersonDetailScreen(
        personId: 6789,
        initial: BgmPerson(id: 6789, name: '種﨑敦美', nameCn: '种崎敦美'),
      ),
      size: const Size(360, 780),
    );
    expect(find.text('种崎敦美'), findsWidgets);
    expect(tester.takeException(), isNull);

    await pumpAtPhoneSize(
      tester,
      const SearchScreen(),
      size: const Size(360, 780),
    );
    expect(find.text('条目'), findsOneWidget);
    expect(find.text('角色'), findsOneWidget);
    expect(find.text('人物'), findsOneWidget);
    await tester.tap(find.text('角色'));
    await tester.pump(const Duration(milliseconds: 220));
    await tester.tap(find.text('人物'));
    await tester.pump(const Duration(milliseconds: 220));
    expect(tester.takeException(), isNull);
  });
}
