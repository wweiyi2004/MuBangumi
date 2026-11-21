import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mubangumi/core/auth/website_identity.dart';
import 'package:mubangumi/core/auth/website_session.dart';
import 'package:mubangumi/core/network/community_service.dart';
import 'package:mubangumi/models/bangumi_index.dart';
import 'package:mubangumi/models/community_models.dart';
import 'package:mubangumi/models/community_topic_submission.dart';

import 'support/memory_community_cache.dart';

const _alice = CommunityUser(id: 1, username: 'alice', nickname: 'Alice');
const _blog = CommunityBlog(id: 7, title: '标题', user: _alice);
const _index = BangumiIndex(id: 7, ownerId: 1, title: '目录', isPrivate: false);
const _topic = CommunityTopic(
  id: 7,
  kind: CommunityTopicKind.group,
  title: '话题',
  url: 'https://bgm.tv/group/topic/7',
  webUrl: 'https://bgm.tv/group/topic/7',
);
const _reply = CommunityPost(
  id: 'post_8',
  author: 'Alice',
  body: '回复',
  userUrl: 'https://bgm.tv/user/alice',
  canEdit: true,
);
final _status = CommunityTimelineItem(
  id: 7,
  user: _alice,
  description: '动态',
  createdAt: DateTime.utc(2026),
  isStatus: true,
);

typedef _Write = (
  String name,
  String method,
  String path,
  Future<Object?> Function(CommunityService) invoke,
);

final _writes = <_Write>[
  ('NSFW preference', 'PATCH', '/privacy', (s) => s.setNsfwPreference(true)),
  (
    'index creation',
    'POST',
    '/indexes',
    (s) => s.saveIndex(title: '目录', description: '', isPrivate: false),
  ),
  (
    'index edit',
    'PATCH',
    '/indexes/7',
    (s) => s.saveIndex(
      original: _index,
      title: '目录',
      description: '',
      isPrivate: false,
    ),
  ),
  (
    'index collect',
    'PUT',
    '/collections/indexes/7',
    (s) => s.collectIndex(7, true),
  ),
  ('index delete', 'DELETE', '/indexes/7', (s) => s.deleteIndex(7)),
  (
    'index entry add',
    'PUT',
    '/indexes/7/related',
    (s) => s.addIndexSubject(7, 8),
  ),
  for (final collected in [true, false])
    (
      'mono collection $collected',
      collected ? 'PUT' : 'DELETE',
      '/collections/characters/7',
      (s) => s.setMonoCollection(
        CommunityTimelineTargetKind.character,
        7,
        collected: collected,
      ),
    ),
  for (final original in [null, _blog])
    (
      'blog ${original == null ? 'creation' : 'edit'}',
      original == null ? 'POST' : 'PATCH',
      original == null ? '/blogs' : '/blogs/7',
      (s) => s.saveBlog(
        original: original,
        title: '标题',
        content: '正文',
        tags: const [],
        isPublic: true,
        turnstileToken: 'once',
      ),
    ),
  ('notice clear', 'POST', '/clear-notify', (s) => s.clearNotices(ids: [7])),
  (
    'group topic',
    'POST',
    '/groups/fixture/topics',
    (s) => s.createGroupTopic(
      slug: 'fixture',
      title: '标题',
      content: '正文',
      turnstileToken: 'once',
    ),
  ),
  (
    'group reply',
    'POST',
    '/groups/-/topics/7/replies',
    (s) => s.replyToTopic(topic: _topic, content: '回复', turnstileToken: 'once'),
  ),
  (
    'subject topic',
    'POST',
    '/subjects/7/topics',
    (s) => s.createSubjectTopic(
      subjectId: 7,
      title: '标题',
      content: '正文',
      turnstileToken: 'once',
    ),
  ),
  (
    'post edit',
    'PUT',
    '/groups/-/posts/8',
    (s) => s.editPost(topic: _topic, post: _reply, content: '回复'),
  ),
  (
    'post delete',
    'DELETE',
    '/groups/-/posts/8',
    (s) => s.deletePost(topic: _topic, post: _reply),
  ),
  for (final value in [54, null])
    (
      'post reaction $value',
      value == null ? 'DELETE' : 'PUT',
      '/groups/-/posts/8/like',
      (s) => s.updatePostReaction(topic: _topic, post: _reply, value: value),
    ),
  (
    'timeline post',
    'POST',
    '/timeline',
    (s) => s.postTimeline(content: '动态', turnstileToken: 'once'),
  ),
  (
    'timeline reply',
    'POST',
    '/timeline/7/replies',
    (s) =>
        s.replyToTimeline(timelineId: 7, content: '回复', turnstileToken: 'once'),
  ),
  (
    'timeline delete',
    'DELETE',
    '/timeline/7',
    (s) => s.deleteTimeline(_status),
  ),
  for (final value in [54, null])
    (
      'timeline reaction $value',
      value == null ? 'DELETE' : 'PUT',
      '/timeline/7/like',
      (s) => s.updateTimelineReaction(_status, value),
    ),
];

void _reject401(
  RequestOptions request,
  RequestInterceptorHandler handler, {
  required String code,
}) {
  handler.reject(
    DioException(
      requestOptions: request,
      type: DioExceptionType.badResponse,
      response: Response(
        requestOptions: request,
        statusCode: 401,
        data: {'code': code},
      ),
    ),
  );
}

void main() {
  for (final (name, method, path, invoke) in _writes) {
    for (final code in [
      'TOKEN_INVALID',
      if (name == 'group topic' || name == 'group reply')
        'NOT_JOIN_PRIVATE_GROUP_ERROR',
    ]) {
      test('$name drops a late $code under a replacement account', () async {
        final started = Completer<void>();
        final release = Completer<void>();
        final writes = <(String, String, Object?)>[];
        final cache = MemoryCommunityCache();
        var refreshes = 0, htmlRequests = 0, noticeReads = 0, bioReads = 0;
        final api = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (request, handler) async {
                if (request.method == 'GET') {
                  if (request.path == '/p1/notify') noticeReads++;
                  if (request.path == '/p1/users/bob') bioReads++;
                  handler.resolve(
                    Response(
                      requestOptions: request,
                      data: {'data': [], 'total': 0, 'bio': 'Bob'},
                    ),
                  );
                  return;
                }
                writes.add((
                  request.method,
                  request.path,
                  request.headers['Authorization'],
                ));
                if (writes.length == 1) {
                  started.complete();
                  await release.future;
                  _reject401(request, handler, code: code);
                } else {
                  handler.resolve(
                    Response(requestOptions: request, data: {'id': 7}),
                  );
                }
              },
            ),
          );
        final html = Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (request, handler) {
                htmlRequests++;
                handler.resolve(
                  Response<String>(requestOptions: request, data: ''),
                );
              },
            ),
          );
        final service =
            CommunityService.test(p1Dio: api, htmlDio: html, cache: cache)
              ..setCurrentUsername('alice')
              ..setAccessToken('fixture-alice')
              ..websiteSessionGuard = _websiteSession
              ..onUnauthorizedRefresh = () async {
                refreshes++;
                return true;
              };
        addTearDown(service.dispose);
        final result = expectLater(
          invoke(service),
          throwsA(
            name.startsWith('blog ')
                ? isA<CommunitySubmissionUncertain>()
                : isFormatException,
          ),
        );
        await started.future.timeout(const Duration(seconds: 10));
        service
          ..setCurrentUsername('bob')
          ..setAccessToken('fixture-bob');
        await service.loadNotices();
        await service.loadUserBiography('bob');
        const key = 'community-v2:bob:timeline:all';
        const snapshot = {'data': []};
        await cache.writeJson(key, snapshot);

        release.complete();
        await result;
        expect(writes, [(method, '/p1$path', 'Bearer fixture-alice')]);
        expect(refreshes, 0);
        expect(htmlRequests, 0);
        expect(await cache.readJson(key), snapshot);
        await service.loadNotices();
        await service.loadUserBiography('bob');
        expect(noticeReads, 1);
        expect(bioReads, 1);
      });
    }
  }

  test(
    'an initialized write client reads the current refresh callback',
    () async {
      var requests = 0, originalRefreshes = 0, replacementRefreshes = 0;
      final api = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) {
              if (++requests == 2) {
                _reject401(request, handler, code: 'TOKEN_INVALID');
              } else {
                handler.resolve(
                  Response(requestOptions: request, statusCode: 204),
                );
              }
            },
          ),
        );
      final service = CommunityService.test(p1Dio: api)
        ..setAccessToken('fixture')
        ..onUnauthorizedRefresh = () async {
          originalRefreshes++;
          return false;
        };
      addTearDown(service.dispose);
      await service.clearNotices();
      service.onUnauthorizedRefresh = () async {
        replacementRefreshes++;
        return true;
      };
      await service.clearNotices();
      expect(requests, 3);
      expect(originalRefreshes, 0);
      expect(replacementRefreshes, 1);
    },
  );

  test(
    'an initialized website client reads the current guard and reporter',
    () async {
      final callbacks = <String>[];
      final api = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) => _reject401(
              request,
              handler,
              code: 'NOT_JOIN_PRIVATE_GROUP_ERROR',
            ),
          ),
        );
      final html = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, handler) => handler.resolve(
              Response<String>(
                requestOptions: request,
                statusCode: 401,
                data: '',
              ),
            ),
          ),
        );
      final service = CommunityService.test(p1Dio: api, htmlDio: html)
        ..setAccessToken('fixture');
      addTearDown(service.dispose);
      for (final name in ['original', 'replacement']) {
        service.websiteSessionGuard = () {
          callbacks.add('$name guard');
          return _websiteSession();
        };
        service.onWebsiteSessionFailure = (status, key, {recoveryUri}) {
          callbacks.add('$name reporter');
          return true;
        };
        await expectLater(
          service.createGroupTopic(
            slug: 'fixture',
            title: '标题',
            content: '正文',
            turnstileToken: 'once',
          ),
          throwsA(isA<WebsiteAccessException>()),
        );
      }
      expect(callbacks, [
        'original guard',
        'original reporter',
        'replacement guard',
        'replacement reporter',
      ]);
    },
  );
}

Future<WebsiteSessionSnapshot> _websiteSession() async =>
    WebsiteSessionSnapshot(
      cookies: const [WebsiteCookie(name: 'chii_auth', value: 'fixture')],
      syncedAt: DateTime.utc(2026),
    );
