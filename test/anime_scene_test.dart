import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:mubangumi/core/network/bangumi_api.dart';
import 'package:mubangumi/screens/experimental_features_page.dart';
import 'package:mubangumi/features/anime_scene/application/anime_scene_lookup.dart';
import 'package:mubangumi/features/anime_scene/application/trace_moe_client.dart';
import 'package:mubangumi/features/anime_scene/application/scene_image.dart';
import 'package:mubangumi/features/anime_scene/domain/anime_scene_match.dart';
import 'package:mubangumi/features/anime_scene/presentation/anime_scene_page.dart';
import 'package:mubangumi/features/anime_scene/presentation/scene_match_card.dart';
import 'package:mubangumi/models/bangumi_models.dart';
import 'package:mubangumi/navigation/app_destination.dart';
import 'package:mubangumi/state/app_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FilePicker.platform = _Picker());

  test('uses match time and only labels a known episode or range', () {
    final match = AnimeSceneMatch.fromJson({
      'anilist': 99,
      'similarity': .98,
      'at': 754.8,
      'from': 753.5,
      'episode': '7',
      'episode_start': null,
      'episode_end': null,
    })!;
    expect(match.episodeLabel, isNull);
    expect(match.timeLabel, '12 分 34 秒');

    final bundle = AnimeSceneMatch.fromJson({
      'anilist': 99,
      'similarity': .98,
      'from': 3702.1,
      'episode_start': 7,
      'episode_end': 8,
    })!;
    expect(bundle.episodeLabel, '第 7–8 集');
    expect(bundle.singleEpisode, isNull);
    expect(bundle.timeLabel, '合集片源 约 1 小时 1 分 42 秒');
  });

  test('groups nearby frames while retaining other episodes and times', () {
    final duplicate = _scene(at: 752);
    final candidates = sceneCandidates([duplicate, _scene(score: .99)]);
    expect(candidates.single.seconds, 754);
    expect(isClearScene(candidates), isTrue);
    for (final competing in [_scene(episode: 8), _scene(at: 770)]) {
      final competingScenes = sceneCandidates([_scene(score: .99), competing]);
      expect(competingScenes, hasLength(2));
      expect(isClearScene(competingScenes), isFalse);
    }
    expect(sceneCandidates([_scene(score: .89)]), isEmpty);
    expect(isClearScene(sceneCandidates([_scene(score: .94)])), isFalse);
  });

  test(
    'one embedded frame retries once; two distinct panels require selection',
    () async {
      final trace = _RecoveryTrace();
      final result = await trace.recognize(
        _playerScreenshot(),
        cancelToken: CancelToken(),
      );
      expect(trace.calls, 2);
      expect(result.candidates.single.similarity, .98);
      final crop = img.decodePng(result.crop!)!;
      expect((crop.width, crop.height), (160, 90));

      expect(
        await findEmbeddedScene(_playerScreenshot(twoPanels: true)),
        isNull,
      );
      final manual = _RecoveryTrace();
      final manualResult = await manual.recognize(
        _playerScreenshot(),
        cancelToken: CancelToken(),
        tryEmbeddedFrame: false,
      );
      expect(manual.calls, 1);
      expect(isClearScene(manualResult.candidates), isFalse);
    },
  );

  test(
    'failed or cancelled crop retries preserve quota errors and stop stale work',
    () async {
      final bytes = _playerScreenshot();
      final trace = _RecoveryTrace(failCrop: true);
      final result = await trace.recognize(bytes, cancelToken: CancelToken());
      expect(result.notice, contains('额度'));
      expect(result.candidates.single.similarity, .84);
      final token = CancelToken();
      final cancelled = _RecoveryTrace(cancelAfterOriginal: true);
      await expectLater(
        cancelled.recognize(bytes, cancelToken: token),
        throwsA(isA<DioException>()),
      );
      expect(cancelled.calls, 1);
    },
  );

  test(
    'keeps punctuation that distinguishes seasons and asks on ambiguity',
    () async {
      final scene = _scene();
      final firstSeason = _subject(1, title: '物語？');
      final secondSeason = _subject(2, title: '物語??');
      final lookup = await SceneSubjectLookup.find(
        scene,
        (_) async => [firstSeason, secondSeason],
      );
      expect(lookup.exact, secondSeason);
      final sameName = _subject(3, title: '物語？？');
      final ambiguous = await SceneSubjectLookup.find(
        scene,
        (_) async => [secondSeason, sameName],
      );
      expect(ambiguous.exact, isNull);
      expect(ambiguous.candidates, [secondSeason, sameName]);
    },
  );

  test('only suggests a title found by alias', () async {
    final alias = _subject(2, title: '第二季');
    final lookup = await SceneSubjectLookup.find(
      _scene(),
      (title) async => title == '第二季' ? [alias] : [],
    );
    expect(lookup.exact, isNull);
    expect(lookup.candidates, [alias]);
  });

  test(
    'sends raw bytes, parses trace response and distinguishes quota errors',
    () async {
      final adapter = _TraceAdapter();
      final client = TraceMoeClient(dio: Dio()..httpClientAdapter = adapter);
      addTearDown(client.close);
      Future<List<AnimeSceneMatch>> search() => client.search(
        Uint8List.fromList([1, 200, 3]),
        cancelToken: CancelToken(),
      );
      final result = await search();
      expect(adapter.request.method, 'POST');
      expect(adapter.request.uri.host, 'api.trace.moe');
      expect(adapter.request.uri.queryParameters, {
        'cutBorders': '1',
        'anilistInfo': '',
      });
      expect(adapter.request.headers['authorization'], isNull);
      expect(adapter.request.headers['x-trace-key'], isNull);
      expect(adapter.bytes, [1, 200, 3]);
      expect(result.single.timeLabel, '12 分 34 秒');

      for (final (status, error, expected) in [
        (402, 'Search quota depleted', '识图额度已用完'),
        (402, 'Concurrency limit exceeded', '已有识图请求'),
        (400, 'Failed to process image', '无法识别这个图片文件'),
        (429, 'Too many requests', '请求太频繁'),
        (0, '', '连接识图服务失败'),
      ]) {
        adapter.status = status;
        adapter.error = error;
        await expectLater(
          search(),
          throwsA(
            isA<TraceMoeFailure>().having(
              (e) => e.message,
              'message',
              contains(expected),
            ),
          ),
        );
      }
    },
  );

  testWidgets(
    'experiment sends images after confirmation and opens the subject',
    (tester) async {
      final trace = _TraceFake()..response.complete([_scene()]);
      final api = _SearchFake([_subject(2)]);
      await _openExperiment(tester, trace, api);
      expect(trace.calls, 0);
      await _tap(tester, '识别这张截图');
      expect(find.text('条目 2'), findsOneWidget);
      expect(find.text('第 7 集 · 12 分 34 秒'), findsOneWidget);
    },
  );

  testWidgets('weak candidates require reveal and explicit selection', (
    tester,
  ) async {
    final trace = _TraceFake()..response.complete([_scene(score: .84)]);
    final api = _SearchFake([_subject(2)]);
    await _openExperiment(tester, trace, api);
    await _tap(tester, '识别这张截图');
    expect(api.calls, 0);
    expect(find.textContaining('没有可靠匹配'), findsOneWidget);
    expect(find.text(_scene().title), findsNothing);
    await _tap(tester, '查看 1 个低相似度候选');
    expect(api.calls, 0);
    await _tap(tester, _scene().title);
    expect(find.text('条目 2'), findsOneWidget);
  });

  testWidgets(
    'close candidates stay on the page until a scene and a subject are chosen',
    (tester) async {
      final trace = _TraceFake()
        ..response.complete([_scene(), _scene(episode: 8, at: 820)]);
      final api = _SearchFake([_subject(2), _subject(3)]);
      await _openExperiment(tester, trace, api);
      await _tap(tester, '识别这张截图');
      expect(api.calls, 0);
      final option = find.textContaining('第 8 集 · 13 分 40 秒');
      await tester.ensureVisible(option);
      await tester.tap(option);
      await tester.pumpAndSettle();
      await _tap(tester, '番剧 3');
      expect(find.text('条目 3'), findsOneWidget);
      expect(find.text('第 8 集 · 13 分 40 秒'), findsOneWidget);
    },
  );

  testWidgets(
    'manual search keeps the recognized time when no title is mapped',
    (tester) async {
      final trace = _TraceFake()..response.complete([_scene()]);
      final api = _SearchFake([], manual: [_subject(3)]);
      await _openExperiment(tester, trace, api);
      await _tap(tester, '识别这张截图');
      expect(find.text('没有找到对应的 Bangumi 条目。'), findsOneWidget);
      await _tap(tester, '手动搜索 Bangumi');
      final field = find.byType(TextField);
      await tester.ensureVisible(field);
      await tester.enterText(field, '自选');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await _tap(tester, '番剧 3');
      expect(find.text('第 7 集 · 12 分 34 秒'), findsOneWidget);
    },
  );

  for (final leave in [false, true]) {
    testWidgets(
      'late response after ${leave ? 'leaving' : 'changing images'} is ignored',
      (tester) async {
        final trace = _TraceFake();
        final api = _SearchFake([_subject(2)]);
        await _openExperiment(tester, trace, api);
        await tester.tap(find.text('识别这张截图'));
        await tester.pump();
        expect(trace.calls, 1);
        await tester.tap(leave ? find.byType(BackButton) : find.text('换一张'));
        await tester.pump(const Duration(milliseconds: 350));
        trace.response.complete([_scene()]);
        await tester.pumpAndSettle();
        expect(api.calls, 0);
        expect(find.text('条目 2'), findsNothing);
      },
    );
  }
}

Future<void> _openExperiment(
  WidgetTester tester,
  _TraceFake trace,
  _SearchFake api,
) async {
  tester.view.physicalSize = const Size(420, 950);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        traceMoeClientProvider.overrideWithValue(trace),
        bangumiApiProvider.overrideWithValue(api),
      ],
      child: AppRouteScope(
        resolve: (route) {
          final subjectRoute = route as SubjectRoute;
          return Scaffold(
            appBar: AppBar(title: Text('条目 ${subjectRoute.subject.id}')),
            body: SceneMatchCard(match: subjectRoute.sceneMatch!),
          );
        },
        child: const MaterialApp(home: ExperimentalFeaturesPage()),
      ),
    ),
  );
  await _tap(tester, '截图识番');
  await _tap(tester, '选择截图');
}

Future<void> _tap(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

AnimeSceneMatch _scene({
  double at = 754,
  double score = .98,
  double episode = 7,
}) => AnimeSceneMatch(
  anilistId: 99,
  nativeTitle: '物語？？',
  aliases: const ['第二季'],
  similarity: score,
  seconds: at,
  episodeStart: episode,
  episodeEnd: episode,
);

Subject _subject(int id, {String title = '物語？？'}) => Subject(
  id: id,
  name: title,
  nameCn: '番剧 $id',
  imageUrl: '',
  summary: '',
  episodeCount: 12,
  score: 0,
  rank: 0,
  date: '2019-01-01',
);

class _TraceAdapter implements HttpClientAdapter {
  late RequestOptions request;
  late List<int> bytes;
  int status = 200;
  String error = '';

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancelFuture,
  ) async {
    request = options;
    bytes = [await for (final chunk in body!) ...chunk];
    if (status == 0) {
      throw DioException(
        requestOptions: options,
        type: DioExceptionType.connectionError,
      );
    }
    return ResponseBody.fromString(
      jsonEncode(
        status != 200
            ? {'error': error}
            : {
                'error': '',
                'result': [
                  {'anilist': 99, 'at': 754, 'similarity': .98, 'episode': 7},
                ],
              },
      ),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

Uint8List _playerScreenshot({bool twoPanels = false}) {
  final bitmap = img.Image(width: 160, height: 360);
  for (final top in [35, if (twoPanels) 200]) {
    for (var y = top; y < top + 90; y++) {
      for (var x = 0; x < bitmap.width; x++) {
        bitmap.setPixelRgb(x, y, (x * 13) % 256, y % 256, 170);
      }
    }
  }
  return img.encodePng(bitmap);
}

class _RecoveryTrace extends TraceMoeClient {
  _RecoveryTrace({this.failCrop = false, this.cancelAfterOriginal = false});
  final bool failCrop, cancelAfterOriginal;
  int calls = 0;

  @override
  Future<List<AnimeSceneMatch>> search(
    Uint8List image, {
    required CancelToken cancelToken,
  }) async {
    calls++;
    if (calls == 1) {
      if (cancelAfterOriginal) cancelToken.cancel();
      return [_scene(score: .84)];
    }
    if (failCrop) throw const TraceMoeFailure('识图额度已用完');
    return [_scene()];
  }
}

class _TraceFake extends TraceMoeClient {
  final response = Completer<List<AnimeSceneMatch>>();
  int calls = 0;
  // These widget tests exercise confirmation and navigation. The real native
  // codec and second request are exercised with player screenshots above.
  @override
  Future<SceneSearchResult> recognize(
    Uint8List image, {
    required CancelToken cancelToken,
    bool tryEmbeddedFrame = true,
  }) =>
      super.recognize(image, cancelToken: cancelToken, tryEmbeddedFrame: false);
  @override
  Future<List<AnimeSceneMatch>> search(
    Uint8List image, {
    required CancelToken cancelToken,
  }) {
    calls++;
    return response.future;
  }
}

class _SearchFake extends BangumiApi {
  _SearchFake(this.subjects, {this.manual = const []});
  final List<Subject> subjects, manual;
  int calls = 0;

  @override
  Future<List<Subject>> searchSubjects(
    String keyword, {
    int limit = 24,
    int offset = 0,
    String sort = 'match',
    num minimumRating = 0,
    bool ratingExclusive = false,
    int startYear = 0,
    int endYear = 0,
    List<String> tags = const [],
    List<String> metaTags = const [],
    SubjectType subjectType = SubjectType.anime,
  }) async {
    calls++;
    return keyword == '自选' ? manual : subjects;
  }
}

class _Picker extends FilePicker {
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = false,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLttAAAAABJRU5ErkJggg==',
    );
    return FilePickerResult([
      PlatformFile(name: 'scene.png', size: png.length, bytes: png),
    ]);
  }
}
