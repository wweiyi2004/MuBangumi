import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/core/api/bgm_html_parser.dart';
import 'package:mubangumi/core/models/bangumi_models.dart';
import 'package:mubangumi/core/theme/koma_theme.dart';
import 'package:mubangumi/core/widgets/bangumi_smiles.dart';
import 'package:mubangumi/core/widgets/koma_brand.dart';
import 'package:mubangumi/core/widgets/turnstile_page.dart';
import 'package:mubangumi/features/progress/episode_grid_widget.dart';
import 'package:mubangumi/features/updater/update_manager.dart';

void main() {
  group('Bangumi Models & Parsers', () {
    test('BgmSubject parses p1 schema with rating histogram and std dev', () {
      final json = {
        'id': 400602,
        'type': 2,
        'name': '葬送のフリーレン',
        'nameCN': '葬送的芙莉莲',
        'eps': 28,
        'metaTags': ['奇幻', '治愈', '漫改'],
        'rating': {
          'rank': 12,
          'score': 8.6,
          'total': 1000,
          'count': [5, 5, 10, 15, 25, 40, 100, 250, 350, 200],
        },
        'images': {
          'large': 'https://lain.bgm.tv/pic/cover/l/demo.jpg',
        },
      };
      final subject = BgmSubject.fromJson(json);
      expect(subject.id, 400602);
      expect(subject.displayName, '葬送的芙莉莲');
      expect(subject.subtitleName, '葬送のフリーレン');
      expect(subject.rating.score, 8.6);
      expect(subject.rating.total, 1000);
      expect(subject.rating.rank, 12);
      expect(subject.rating.standardDeviation, greaterThan(0.5));
      expect(subject.metaTags, contains('奇幻'));
    });

    test('BgmUser builds native Koma add-friend QR URI and parses nested stats',
        () {
      final user = BgmUser.fromJson({
        'id': 1,
        'username': 'sai',
        'nickname': 'Sai',
        'sign': 'Awesome!',
        'bio': 'Hello Bangumi',
        'joinedAt': 1213860917,
        'stats': {
          'subject': {
            '1': {'1': 39, '2': 141, '3': 8, '4': 5, '5': 1},
            '2': {'1': 168, '2': 251, '3': 30, '4': 42, '5': 19},
            '3': {'1': 23, '2': 229, '3': 1, '4': 0, '5': 0},
            '4': {'1': 94, '2': 232, '3': 25, '4': 20, '5': 3},
            '6': {'1': 22, '2': 168, '3': 24, '4': 19, '5': 29},
          },
          'friend': 382,
          'group': 82,
          'blog': 36,
        },
      });
      expect(user.komaQrUri, 'mubangumi://user/sai?action=add_friend');
      expect(user.profileUrl, 'https://bgm.tv/user/sai');
      expect(user.stats.animeCollectCount, 251);
      expect(user.stats.animeDoingCount, 30);
      expect(user.stats.collectCount, 141 + 251 + 229 + 232 + 168);
      expect(user.stats.doingCount, 8 + 30 + 1 + 25 + 24);
      expect(user.stats.totalForType(2), 168 + 251 + 30 + 42 + 19);
      expect(user.stats.friendsCount, 382);
    });

    test('BgmUser unwraps /p1/friends wrapped Friend JSON and flat SlimUser',
        () {
      final wrappedFriend = BgmUser.fromJson({
        'user': {
          'id': 782754,
          'username': 'elaobaxiaoye',
          'nickname': '水银球',
          'avatar': {
            'small': 'https://lain.bgm.tv/r/100/pic/user/l/000/78/27/782754.jpg',
            'medium': 'https://lain.bgm.tv/r/200/pic/user/l/000/78/27/782754.jpg',
            'large': 'https://lain.bgm.tv/pic/user/l/000/78/27/782754.jpg',
          },
          'sign': '',
          'joinedAt': 1681050667,
          'isFriend': false,
        },
        'grade': 1,
        'createdAt': 1751991790,
        'description': '同好备注',
      });
      expect(wrappedFriend.id, 782754);
      expect(wrappedFriend.username, 'elaobaxiaoye');
      expect(wrappedFriend.handle, 'elaobaxiaoye');
      expect(wrappedFriend.nickname, '水银球');
      expect(
        wrappedFriend.avatar,
        'https://lain.bgm.tv/pic/user/l/000/78/27/782754.jpg',
      );
      expect(wrappedFriend.sign, '同好备注');
      expect(wrappedFriend.isFriend, isTrue);

      final flatUser = BgmUser.fromJson({
        'id': 577192,
        'username': 'py',
        'nickname': '',
        'avatar': {
          'large': '//lain.bgm.tv/pic/user/l/000/57/71/577192.jpg',
        },
        'sign': '秘密小学生',
        'isFriend': false,
      });
      expect(flatUser.id, 577192);
      expect(flatUser.nickname, 'py');
      expect(
        flatUser.avatar,
        'https://lain.bgm.tv/pic/user/l/000/57/71/577192.jpg',
      );
      expect(flatUser.isFriend, isFalse);
    });

    test('BgmEpisode parses p1 collection status and sort labels', () {
      final ep = BgmEpisode.fromJson({
        'id': 1001,
        'subjectID': 400602,
        'sort': 4,
        'type': 0,
        'name': '魂の眠る地',
        'nameCN': '灵魂长眠之地',
        'airdate': '2023-09-29',
        'comment': 142,
        'collection': {'status': 2},
      });
      expect(ep.sortLabel, '4');
      expect(ep.status, BgmEpisodeStatus.done);
      expect(ep.displayName, '灵魂长眠之地');
    });

    test('BgmNotice, Character/Person Detail, NetabaHistory, and KomaDeepLink parse accurately',
        () {
      final notice = BgmNotice.fromJson({
        'id': 88,
        'type': 14,
        'mainID': 0,
        'relatedID': 0,
        'title': '',
        'unread': true,
        'createdAt': 1751991790,
        'sender': {'id': 1, 'username': 'sai', 'nickname': 'Sai'},
      });
      expect(notice.isFriendRequest, isTrue);
      expect(notice.targetKind, BgmNoticeTargetKind.user);

      final ch = BgmCharacterDetail.fromJson({
        'id': 112233,
        'name': 'フリーレン',
        'nameCN': '芙莉莲',
        'role': 1,
        'collects': 9999,
        'collectedAt': 1700000000,
        'infobox': [
          {
            'key': '性别',
            'values': [
              {'v': '女'}
            ]
          }
        ],
      });
      expect(ch.displayName, '芙莉莲');
      expect(ch.isCollected, isTrue);
      expect(ch.infobox.first.key, '性别');
      expect(ch.infobox.first.value, '女');

      final hist = NetabaSubjectHistory.fromJson({
        'history': [
          {'recordedAt': '2025-10-01T00:00:00Z', 'score': 8.50, 'rank': 25},
          {'recordedAt': '2025-10-30T00:00:00Z', 'score': 8.62, 'rank': 12},
        ],
      });
      expect(hist.hasEnoughPoints, isTrue);
      final delta = hist.recentDelta(days: 30);
      expect(delta, isNotNull);
      expect(delta!.scoreDelta, closeTo(0.12, 0.001));
      expect(delta.rankDelta, 13);

      final shared = KomaDeepLink.parse(
        '快看这部神作！https://bgm.tv/subject/400602 太好看了',
      );
      expect(shared?.kind, KomaDeepLinkKind.subject);
      expect(shared?.id, 400602);

      final chLink = KomaDeepLink.parse('https://bangumi.tv/character/12345');
      expect(chLink?.kind, KomaDeepLinkKind.character);
      expect(chLink?.id, 12345);

      final prLink = KomaDeepLink.parse('https://chii.in/person/6789');
      expect(prLink?.kind, KomaDeepLinkKind.person);
      expect(prLink?.id, 6789);

      final qrLink = KomaDeepLink.parse('koma://user/sai?action=add_friend');
      expect(qrLink?.kind, KomaDeepLinkKind.user);
      expect(qrLink?.slug, 'sai');
      expect(qrLink?.promptAddFriend, isTrue);
    });
  });

  group('UpdateNotifier Semantic Version Comparator', () {
    test('detects newer versions across semver formats', () {
      expect(UpdateNotifier.isNewerVersion('1.0.1', '1.0.0'), isTrue);
      expect(UpdateNotifier.isNewerVersion('v1.2.0', '1.0.9'), isTrue);
      expect(UpdateNotifier.isNewerVersion('2.0.0-beta.1', '1.9.9'), isTrue);
      expect(UpdateNotifier.isNewerVersion('1.0.0', '1.0.0'), isFalse);
      expect(UpdateNotifier.isNewerVersion('0.9.9', '1.0.0'), isFalse);
    });
  });

  group('Bangumi Verification, Smiles & HTML DOM Parser', () {
    test('Turnstile parser accepts official bangumi://koma/turnstile token', () {
      final token = 'a' * 64;
      expect(
        parseKomaTurnstileToken('bangumi://koma/turnstile?token=$token'),
        token,
      );
      expect(isPlausibleTurnstileToken(token), isTrue);
      expect(isPlausibleTurnstileToken('null'), isFalse);
    });

    test('BangumiSmiles resolves official (bgm38) and splits inline text', () {
      expect(
        BangumiSmiles.imageUrl('(bgm38)'),
        'https://lain.bgm.tv/img/smiles/tv/15.gif',
      );
      final parts = BangumiSmiles.split('好耶(bgm38)太强了');
      expect(parts.length, 3);
      expect(parts[1].isImage, isTrue);
    });

    test('BgmHtmlPage detects Cloudflare challenge vs signed-in PM V2 page', () {
      final cfPage = BgmHtmlPage(
        '<html><head><title>Just a moment...</title></head><body><form id="challenge-form">cloudflare</form></body></html>',
      );
      expect(cfPage.isCloudflareChallenge(), isTrue);

      final pmPage = BgmHtmlPage('''
        <html><body>
          <div id="headerNeue2"><div><div class="idBadgerNeue"><a class="avatar" href="https://bgm.tv/user/wweiyi"></a></div></div></div>
          <div class="pm-conversation-list">
            <a class="pm-conversation-item" href="/pm/conversation/12345.chii">
              <span class="avatarNeue" style="background-image:url('//lain.bgm.tv/pic/user/m/000/12/34/123456.jpg')"></span>
              <span class="pm-conversation-name">班友A</span>
              <span class="pm-conversation-date">2026-12-20 09:30</span>
              <span class="pm-conversation-desc">Re: 讨论 / 这集太神了</span>
            </a>
          </div>
        </body></html>
      ''');
      expect(pmPage.isCloudflareChallenge(), isFalse);
      expect(pmPage.signedInUser, 'wweiyi');
      final convs = pmPage.parsePmConversations();
      expect(convs.length, 1);
      expect(convs.first.id, 'pm_12345');
      expect(convs.first.peer.nickname, '班友A');
    });

    test('BgmTimelineItem parses collectId and supportsReactions accurately', () {
      final statusItem = BgmTimelineItem.fromJson({
        'id': 1,
        'uid': 2,
        'cat': 5,
        'type': 0,
        'memo': {'status': {'tsukkomi': '今晚追番'}},
        'createdAt': 1700000000,
      });
      expect(statusItem.supportsReactions, isTrue);

      final collectItem = BgmTimelineItem.fromJson({
        'id': 2,
        'uid': 2,
        'cat': 3,
        'type': 6,
        'memo': {
          'subject': [
            {
              'collectID': 998877,
              'rate': 9,
              'comment': '神作',
              'subject': {'id': 400602, 'name': 'Frieren', 'nameCN': '芙莉莲'},
            }
          ]
        },
        'createdAt': 1700000000,
      });
      expect(collectItem.collectId, 998877);
      expect(collectItem.supportsReactions, isTrue);

      final progressItem = BgmTimelineItem.fromJson({
        'id': 3,
        'uid': 2,
        'cat': 4,
        'type': 0,
        'memo': {},
        'createdAt': 1700000000,
      });
      expect(progressItem.supportsReactions, isFalse);
    });
  });

  group('Koma Brand & 点格子 Interactive Widgets', () {
    testWidgets('KomaLogo and MochiLoadingWidget render cleanly in both themes',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: buildKomaTheme(Brightness.light, const ThemeSettings()),
            darkTheme: buildKomaTheme(Brightness.dark, const ThemeSettings()),
            home: const Scaffold(
              body: Column(
                children: [
                  KomaLogo(size: 48),
                  MochiLoadingWidget(label: '团雀加载中...'),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.byType(KomaLogo), findsOneWidget);
      expect(find.text('团雀加载中...'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 300));
    });

    testWidgets('EpisodeGridWidget fires tap callback on episode cell',
        (tester) async {
      BgmEpisode? toggled;
      final episodes = [
        const BgmEpisode(
          id: 1,
          sort: 1,
          nameCn: '第一话',
          airdate: '2025-01-01',
          status: BgmEpisodeStatus.done,
        ),
        const BgmEpisode(
          id: 2,
          sort: 2,
          nameCn: '第二话',
          airdate: '2025-01-08',
          status: BgmEpisodeStatus.none,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: buildKomaTheme(Brightness.light, const ThemeSettings()),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: EpisodeGridWidget(
                subjectId: 400602,
                episodes: episodes,
                onToggleEpisode: (ep) async {
                  toggled = ep;
                },
                onEpisodeLongPress: (_) {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('1'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      await tester.tap(find.text('2'));
      await tester.pumpAndSettle();
      expect(toggled?.id, 2);
    });
  });
}
