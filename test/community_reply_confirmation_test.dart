import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/core/network/community_html_parser.dart';
import 'package:mubangumi/core/network/community_p1_parser.dart';
import 'package:mubangumi/core/storage/community_draft_store.dart';
import 'package:mubangumi/models/community_models.dart';
import 'package:mubangumi/models/community_topic_submission.dart';
import 'package:mubangumi/features/community/presentation/community_composer.dart';

final _attemptedAt = DateTime.utc(2026, 11, 3);
const _content = '相同正文';
CommunityPost _post({
  String id = '42',
  int? replyTo = 10,
  String username = 'alice',
  DateTime? createdAt,
}) => CommunityPost(
  id: id,
  author: username,
  userUrl: 'https://bgm.tv/user/$username',
  body: _content,
  rawBody: _content,
  replyTo: replyTo,
  createdAt: createdAt ?? _attemptedAt,
);
CommunityTopicDraft _draft() => CommunityTopicDraft(kind: 'reply')
  ..attemptedAt = _attemptedAt
  ..baselineIds = {'post_1'};

class _Drafts extends CommunityDraftRepository {
  final data = <String, CommunityDraftData>{};
  @override
  Future<CommunityDraftData?> load(String key) async => data[key];
  @override
  Future<void> save(String key, CommunityDraftData value) async =>
      data[key] = value;
}

void main() {
  test(
    'HTML timestamps cover only their displayed minute; P1 keeps second precision',
    () {
      final detail = CommunityHtmlParser().parseTopicDetail(
        '<div class="row_reply" id="post_42"><strong><a class="l" href="/user/alice">Alice</a></strong>'
        '<div class="post_actions re_info">#2 - 2026-11-03 08:00</div>'
        '<div class="reply_content"><div class="message">$_content</div></div></div>',
        const CommunityTopic(
          kind: CommunityTopicKind.group,
          title: '',
          url: '',
          webUrl: '',
        ),
      );
      final post = detail.posts.single;
      final draft = _draft()
        ..attemptedAt = _attemptedAt.add(const Duration(seconds: 59));
      CommunityPost? confirm(CommunityPost row) => draft.confirmedReply(
        posts: [row],
        username: 'alice',
        content: _content,
        replyTo: 0,
      );
      expect(confirm(post), same(post));
      expect(confirm(_post(replyTo: 0)), isNull);
      draft.attemptedAt = _attemptedAt.add(
        const Duration(minutes: 1, seconds: 5),
      );
      expect(confirm(post), isNull);
    },
  );
  for (final replyTo in [null, 0, 11]) {
    test(
      'same author/body/time with target $replyTo cannot confirm target 10',
      () {
        final draft = _draft();
        expect(
          draft.confirmedReply(
            posts: [_post(replyTo: replyTo)],
            username: 'alice',
            content: _content,
            replyTo: 10,
          ),
          isNull,
        );
        expect(draft.pending, isTrue);
      },
    );
  }
  test('only one new reply with the exact target confirms the attempt', () {
    final draft = _draft();
    final correct = _post();
    final others = [
      _post(id: '1'), // Baseline also recognizes HTML's post_1 anchor.
      _post(id: '43', replyTo: 11),
      _post(id: '44', username: 'bob'),
      _post(
        id: '45',
        createdAt: _attemptedAt.subtract(const Duration(minutes: 1)),
      ),
    ];
    CommunityPost? confirm(List<CommunityPost> posts) => draft.confirmedReply(
      posts: posts,
      username: 'ALICE',
      content: _content,
      replyTo: 10,
    );
    expect(confirm(others), isNull);
    expect(confirm([correct, ...others]), same(correct));
    expect(confirm([correct, _post(id: '46')]), isNull);
  });
  test(
    'P1 retains exact targets and discussion parent IDs without guessing invalid targets',
    () {
      final posts = CommunityP1Parser().parseTopicDetail(
        {
          'replies': [
            {
              'id': 1,
              'content': '正文',
              'replies': [
                {'id': 2, 'content': _content, 'replyTo': 1},
                {'id': 3, 'content': _content, 'replyTo': 2},
                {'id': 4, 'content': _content},
                {'id': 5, 'content': _content, 'replyTo': 'invalid'},
              ],
            },
            {'id': 6, 'content': _content},
          ],
        },
        const CommunityTopic(
          kind: CommunityTopicKind.group,
          title: '',
          url: '',
          webUrl: '',
        ),
      ).posts;
      expect(posts.map((p) => p.replyTo), [0, 1, 2, 1, null, 0]);
    },
  );
  testWidgets(
    'wrong-target read-back preserves pending draft and never sends again',
    (tester) async {
      String keyFor(CommunityPost post) =>
          communityDraftKey('alice', ['topic', 'group', 7, post.canonicalId])!;
      final savedKey = keyFor(_post(id: 'post_10'));
      final store = _Drafts();
      await store.save(savedKey, (
        title: '',
        content: _draft().encode(_content),
      ));
      final submission = CommunityTopicDraft(kind: 'reply');
      var sends = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showCommunityComposer(
                  context,
                  heading: '回复',
                  topicDraft: submission,
                  draftKey: keyFor(_post(id: '10')),
                  draftStore: store,
                  requireVerification: false,
                  onSubmit: (_, _, _) async {
                    sends++;
                  },
                  confirmSubmission: (_, content, _) async =>
                      submission.confirmedReply(
                        posts: [_post(replyTo: 11)],
                        username: 'alice',
                        content: content,
                        replyTo: 10,
                      ) !=
                      null,
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('核对发布结果'));
      await tester.pumpAndSettle();
      expect(sends, 0);
      expect(submission.pending, isTrue);
      expect(store.data[savedKey]!.content, contains(_content));
      expect(find.text('回复'), findsWidgets);
      expect(find.textContaining('暂未找到可确认的帖子'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
