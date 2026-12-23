import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/core/api/bangumi_api.dart';
import 'package:mubangumi/core/api/bgm_html_parser.dart';
import 'package:mubangumi/core/auth/auth_provider.dart';
import 'package:mubangumi/core/models/bangumi_models.dart';
import 'package:mubangumi/core/storage/app_database.dart';
import 'package:mubangumi/core/theme/koma_theme.dart';
import 'package:mubangumi/features/community/topic_detail_screen.dart';
import 'package:mubangumi/features/progress/progress_screen.dart';
import 'package:mubangumi/features/schedule/data/schedule_models.dart';
import 'package:mubangumi/features/schedule/data/schedule_repository.dart';
import 'package:mubangumi/features/schedule/state/schedule_controller.dart';
import 'package:mubangumi/features/schedule/ui/schedule_screen.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('#1 & #2 Timeline parsing & fallbackUser', () {
    test('parses cat == 8 mono characters & persons instead of blank', () {
      const fallback = BgmUser(
        id: 42,
        username: 'darkream',
        nickname: 'Darkream',
      );
      final item = BgmTimelineItem.fromJson(
        {
          'id': 9001,
          'uid': 42,
          'cat': 8,
          'type': 1,
          'createdAt': 1700000000,
          'memo': {
            'mono': {
              'characters': [
                {
                  'id': 1,
                  'name': 'Sakurajima Mai',
                  'nameCN': '樱岛麻衣',
                  'images': {'small': '//lain.bgm.tv/pic/crt/s/01.jpg'},
                },
              ],
              'persons': [
                {
                  'id': 2,
                  'name': 'Seto Asami',
                  'nameCN': '濑户麻沙美',
                  'images': {'medium': '//lain.bgm.tv/pic/crt/m/02.jpg'},
                },
              ],
            },
          },
        },
        fallbackUser: fallback,
      );

      expect(item.user?.nickname, 'Darkream');
      expect(item.actionText, '收藏了人物与角色');
      expect(item.bodyText, contains('樱岛麻衣'));
      expect(item.bodyText, contains('濑户麻沙美'));
      expect(item.extraImages, [
        'https://lain.bgm.tv/pic/crt/s/01.jpg',
        'https://lain.bgm.tv/pic/crt/m/02.jpg',
      ]);
    });

    test('parses cat == 3 exact type verbs and cat == 4 book volsUpdate', () {
      final col = BgmTimelineItem.fromJson({
        'id': 101,
        'uid': 7,
        'cat': 3,
        'type': 14,
        'createdAt': 1700000000,
        'memo': {
          'subject': [
            {
              'collectID': 555,
              'comment': '先弃了',
              'subject': {'id': 10, 'name': 'Test Anime', 'type': 2},
            },
          ],
        },
      });
      expect(col.actionText, '抛弃了');
      expect(col.collectId, 555);
      expect(col.supportsReactions, isTrue);

      final bookProg = BgmTimelineItem.fromJson({
        'id': 102,
        'uid': 7,
        'cat': 4,
        'type': 0,
        'createdAt': 1700000000,
        'memo': {
          'progress': {
            'batch': {
              'subject': {'id': 11, 'name': 'Manga', 'type': 1},
              'volsUpdate': 3,
              'volsTotal': 12,
              'epsUpdate': 25,
            },
          },
        },
      });
      expect(bookProg.actionText, '读过 第 3/12 卷 第 25 话');
    });

    test('parses cat == 1 daily and cat == 7 index create vs collect', () {
      final createdGroup = BgmTimelineItem.fromJson({
        'id': 103,
        'uid': 1,
        'cat': 1,
        'type': 4,
        'createdAt': 1700000000,
        'memo': {
          'daily': {
            'groups': [
              {'title': '沐番研习社'},
            ],
          },
        },
      });
      expect(createdGroup.actionText, '创建了小组');
      expect(createdGroup.bodyText, '沐番研习社');

      final createdIndex = BgmTimelineItem.fromJson({
        'id': 104,
        'uid': 1,
        'cat': 7,
        'type': 0,
        'createdAt': 1700000000,
        'memo': {
          'index': {'title': '2026 春季必看'},
        },
      });
      expect(createdIndex.actionText, '创建了目录');
      expect(createdIndex.bodyText, '2026 春季必看');
    });
  });

  group('#3 Groups membership, HTML fallback & 盖楼 payload', () {
    test('BgmGroup.fromJson checks membership.role in {0, 1, 2}', () {
      final member = BgmGroup.fromJson({
        'id': 1,
        'name': 'g1',
        'title': 'G1',
        'membership': {'role': 0},
      });
      final creator = BgmGroup.fromJson({
        'id': 2,
        'name': 'g2',
        'title': 'G2',
        'membership': {'role': 1},
      });
      final visitor = BgmGroup.fromJson({
        'id': 3,
        'name': 'g3',
        'title': 'G3',
        'membership': {'role': -1},
      });
      final blocked = BgmGroup.fromJson({
        'id': 4,
        'name': 'g4',
        'title': 'G4',
        'membership': {'role': 3},
      });
      expect(member.joined, isTrue);
      expect(creator.joined, isTrue);
      expect(visitor.joined, isFalse);
      expect(blocked.joined, isFalse);
    });

    test('buildTopicReplyPayload keeps parent floor ID and adds quote on 盖楼', () {
      final topLevel = buildTopicReplyPayload(
        content: '  同意楼主  ',
        parentPostId: 2001,
        isSubReply: false,
        quotedAuthor: 'Alice',
        quotedSnippet: '原楼内容',
      );
      expect(topLevel.replyTo, 2001);
      expect(topLevel.content, '同意楼主');

      final nested = buildTopicReplyPayload(
        content: '确实如此',
        parentPostId: 2001,
        isSubReply: true,
        quotedAuthor: 'Bob',
        quotedSnippet: '[quote][b]Alice[/b] 说: 旧内容[/quote] 这一段超神',
      );
      expect(nested.replyTo, 2001);
      expect(nested.content, '[quote][b]Bob[/b] 说: 这一段超神[/quote]\n确实如此');
    });

    test('BgmHtmlPage parses classic private group topic & logout formhash', () {
      const html = '''
      <html>
        <body>
          <a href="/logout/a1b2c3d4">Logout</a>
          <h1 class="title">私密话题测试 <span><a href="/group/secret">秘密基地</a></span></h1>
          <div class="postTopic">
            <strong><a class="l" href="/user/opuser">楼主大人</a></strong>
            <div class="topic_content">一楼正文</div>
          </div>
          <div id="comment_list">
            <div id="post_5001" class="row_reply">
              <strong><a class="l" href="/user/u1">班友甲</a></strong>
              <div class="reply_content"><div class="message">二楼回复</div></div>
              <div id="post_5002" class="sub_reply_bg">
                <strong class="userName"><a href="/user/u2">班友乙</a></strong>
                <div class="cmt_sub_content">楼中楼内容</div>
              </div>
            </div>
          </div>
        </body>
      </html>
      ''';
      final page = BgmHtmlPage(html);
      expect(page.formhash, 'a1b2c3d4');
      final detail = page.parseGroupTopicDetail(777);
      expect(detail, isNotNull);
      expect(detail!.title, '私密话题测试');
      expect(detail.sourceTitle, '秘密基地');
      expect(detail.content, '一楼正文');
      expect(detail.replies.length, 1);
      expect(detail.replies.first.id, 5001);
      expect(detail.replies.first.replies.length, 1);
      expect(detail.replies.first.replies.first.id, 5002);
      expect(detail.replies.first.replies.first.content, '楼中楼内容');
    });
  });

  group('#5 Progress pinning & sorting', () {
    const s1 = BgmSubject(
      id: 1,
      type: 2,
      name: 'Beta',
      nameCn: 'B 番剧',
      eps: 12,
      rating: BgmRating(score: 7.2),
    );
    const s2 = BgmSubject(
      id: 2,
      type: 2,
      name: 'Alpha',
      nameCn: 'A 番剧',
      eps: 12,
      rating: BgmRating(score: 9.1),
    );
    const s3 = BgmSubject(
      id: 3,
      type: 2,
      name: 'Gamma',
      nameCn: 'C 番剧',
      eps: 12,
      rating: BgmRating(score: 8.4),
    );

    test('pinned subjects always sort ahead regardless of sort mode', () {
      final result = sortProgressSubjects(
        const [s1, s2, s3],
        pinnedIds: const [3],
        sortMode: ProgressSortMode.rating,
      );
      expect(result.map((e) => e.id).toList(), [3, 2, 1]);
    });

    test('unwatchedFirst prioritizes aired unwatched episodes', () {
      final epsMap = <int, List<BgmEpisode>>{
        1: const [
          BgmEpisode(
            id: 11,
            sort: 1,
            airdate: '2020-01-01',
            status: BgmEpisodeStatus.none,
          ),
          BgmEpisode(
            id: 12,
            sort: 2,
            airdate: '2020-01-08',
            status: BgmEpisodeStatus.none,
          ),
        ],
        2: const [
          BgmEpisode(
            id: 21,
            sort: 1,
            airdate: '2020-01-01',
            status: BgmEpisodeStatus.done,
          ),
        ],
        3: const [
          BgmEpisode(
            id: 31,
            sort: 1,
            airdate: '2020-01-01',
            status: BgmEpisodeStatus.none,
          ),
        ],
      };
      final result = sortProgressSubjects(
        const [s2, s3, s1],
        pinnedIds: const [],
        sortMode: ProgressSortMode.unwatchedFirst,
        episodesBySubject: epsMap,
      );
      expect(result.map((e) => e.id).toList(), [1, 3, 2]);
    });
  });

  group('#6 & #8 Group posting 500 fallback & 7-column Course Timetable', () {
    test('createGroupTopic falls back to /topic/new with submit=加上去 on P1 500',
        () async {
      final p1 = Dio(BaseOptions(baseUrl: 'https://next.bgm.tv/p1'));
      p1.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.method == 'POST') {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.badResponse,
                  response: Response(
                    requestOptions: options,
                    statusCode: 500,
                    data: const {
                      'message': 'internal error, please contact admin',
                    },
                  ),
                ),
              );
              return;
            }
            // Read-back GET /groups/demo/topics returns empty (not yet created).
            handler.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: options,
                statusCode: 200,
                data: const {'data': <Object>[]},
              ),
            );
          },
        ),
      );

      RequestOptions? webPost;
      final web = Dio(
        BaseOptions(
          baseUrl: 'https://bgm.tv',
          validateStatus: (s) => s != null && s < 600,
        ),
      );
      web.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.method == 'GET') {
              handler.resolve(
                Response<String>(
                  requestOptions: options,
                  statusCode: 200,
                  data:
                      '<form method="post" action="/group/demo/new_topic">'
                      '<input type="hidden" name="formhash" value="deadbeef">'
                      '<input name="title">'
                      '<textarea name="content"></textarea>'
                      '<input type="submit" name="submit" value="加上去">'
                      '</form>',
                ),
              );
              return;
            }
            webPost = options;
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 302,
                headers: Headers.fromMap({
                  'location': ['https://bgm.tv/group/topic/999'],
                }),
                data: '',
              ),
            );
          },
        ),
      );

      final api = BangumiApiClient(
        const AuthState(
          accessToken: 'pat-token',
          webCookie: 'chii_auth=valid_cookie',
          user: BgmUser(id: 7, username: 'alice', nickname: 'Alice'),
        ),
        p1Dio: p1,
        webDio: web,
      );

      final res = await api.createGroupTopic(
        groupName: 'demo',
        title: '新讨论标题',
        content: '正文内容',
        turnstileToken: 'verified-turnstile-token-12345678901234567890',
      );
      expect(res.ok, isTrue);
      expect(res.createdId, 999);
      expect(webPost, isNotNull);
      expect(webPost!.path, '/group/demo/topic/new');
      expect((webPost!.data as Map)['submit'], '加上去');
      expect((webPost!.data as Map)['formhash'], 'deadbeef');
    });

    test('createGroupTopic deduplicates via read-back when P1 500 already committed',
        () async {
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final p1 = Dio(BaseOptions(baseUrl: 'https://next.bgm.tv/p1'));
      p1.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.method == 'POST') {
              handler.reject(
                DioException(
                  requestOptions: options,
                  type: DioExceptionType.badResponse,
                  response: Response(
                    requestOptions: options,
                    statusCode: 500,
                    data: const {'message': 'internal error'},
                  ),
                ),
              );
              return;
            }
            handler.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'data': [
                    {
                      'id': 888,
                      'title': '已落库标题',
                      'updatedAt': nowSec,
                      'creator': {'id': 7, 'username': 'alice', 'nickname': 'Alice'},
                    },
                  ],
                },
              ),
            );
          },
        ),
      );

      var webCalls = 0;
      final web = Dio(BaseOptions(baseUrl: 'https://bgm.tv'));
      web.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            webCalls++;
            handler.resolve(Response<String>(requestOptions: options, statusCode: 200, data: ''));
          },
        ),
      );

      final api = BangumiApiClient(
        const AuthState(
          accessToken: 'pat-token',
          webCookie: 'chii_auth=valid_cookie',
          user: BgmUser(id: 7, username: 'alice', nickname: 'Alice'),
        ),
        p1Dio: p1,
        webDio: web,
      );

      final res = await api.createGroupTopic(
        groupName: 'demo',
        title: '已落库标题',
        content: '正文',
        turnstileToken: 'verified-turnstile-token-12345678901234567890',
      );
      expect(res.ok, isTrue);
      expect(res.createdId, 888);
      expect(webCalls, 0);
    });

    test('ScheduleNotifier moveItem, unschedule & remove/restore work atomically',
        () async {
      final db = AppDatabase.inMemory();
      final container = ProviderContainer(
        overrides: [appDatabaseProvider.overrideWithValue(db)],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      final notifier = container.read(scheduleProvider.notifier);
      await notifier.loadSeason(SeasonKey.current());
      await notifier.addSubject(
        const BgmSubject(id: 501, type: 2, name: 'A', nameCn: '番A'),
        weekday: 1,
      );
      await notifier.addSubject(
        const BgmSubject(id: 502, type: 2, name: 'B', nameCn: '番B'),
        weekday: 1,
      );

      // Move 502 before 501 on Monday
      await notifier.moveItem(502, weekday: 1, insertIndex: 0);
      var mon = container.read(scheduleProvider).schedule.itemsOn(1);
      expect(mon.map((e) => e.subjectId).toList(), [502, 501]);

      // Move 501 to Wednesday and then back to unscheduled pool (clears reminder)
      await notifier.updateItem(
        mon.last.copyWith(weekday: 3, reminderEnabled: true),
      );
      await notifier.moveItem(501, weekday: null);
      final pool = container.read(scheduleProvider).schedule.unscheduled;
      expect(pool.length, 1);
      expect(pool.first.subjectId, 501);
      expect(pool.first.reminderEnabled, isFalse);

      // Remove & restore
      final removed = await notifier.removeSubject(502);
      expect(removed?.subjectId, 502);
      expect(container.read(scheduleProvider).schedule.itemsOn(1), isEmpty);
      await notifier.restoreItem(removed!);
      expect(
        container.read(scheduleProvider).schedule.itemsOn(1).first.subjectId,
        502,
      );
    });

    testWidgets('renders 7-column Course Board at 360x780 and supports quick delete',
        (tester) async {
      final db = AppDatabase.inMemory();
      final repo = ScheduleRepository(db);
      final currentSeason = SeasonKey.current();
      await tester.runAsync(() async {
        await repo.upsertItem(
          currentSeason,
          const ScheduleItem(
            subjectId: 1001,
            name: 'Test Anime',
            nameCn: '测试新番物语',
            weekday: 1,
            episodeCount: 12,
          ),
        );
      });

      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [appDatabaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: buildKomaTheme(Brightness.light, const ThemeSettings()),
            home: const ScheduleScreen(),
          ),
        ),
      );
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pumpAndSettle();

      expect(find.text('课表'), findsOneWidget);
      expect(find.text('列表'), findsOneWidget);
      expect(find.text('一'), findsOneWidget);
      expect(find.text('日'), findsOneWidget);
      expect(find.text('测试新番物语'), findsOneWidget);

      // Open quick actions via cell's explicit ⋮ button and delete
      await tester.tap(find.byIcon(Icons.more_horiz_rounded).first);
      await tester.pumpAndSettle();
      expect(find.text('一键排期 / 改到星期'), findsOneWidget);
      expect(find.text('删除安排（移出本季课表）'), findsOneWidget);

      await tester.ensureVisible(find.text('删除安排（移出本季课表）'));
      await tester.tap(find.text('删除安排（移出本季课表）'));
      await tester.pump();
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('测试新番物语'), findsNothing);
      expect(find.text('撤销'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(db.close);
    });
  });
}
