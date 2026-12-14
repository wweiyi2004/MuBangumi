import 'package:dio/dio.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;

import '../../models/bangumi_models.dart';
import '../json_parse.dart';
import '../storage/community_cache.dart';
import 'bangumi_user_agent.dart';

class MoegirlEntry {
  const MoegirlEntry({
    required this.pageId,
    required this.title,
    required this.extract,
    required this.url,
    this.revisionId = 0,
    this.sections = const [],
  });

  final int pageId;
  final String title;
  final String extract;
  final String url;
  final int revisionId;
  final List<MoegirlSection> sections;

  factory MoegirlEntry.fromJson(Map<String, dynamic> json) => MoegirlEntry(
    pageId: jsonInt(json['page_id']),
    title: jsonString(json['title'], trim: false),
    extract: jsonString(json['extract'], trim: false),
    url: jsonString(json['url'], trim: false),
    revisionId: jsonInt(json['revision_id']),
    sections: [
      for (final section in jsonMapList(json['sections']))
        MoegirlSection.fromJson(section),
    ],
  );

  Map<String, dynamic> toJson() => {
    'page_id': pageId,
    'title': title,
    'extract': extract,
    'url': url,
    'revision_id': revisionId,
    'sections': [for (final section in sections) section.toJson()],
  };
}

class MoegirlSection {
  const MoegirlSection({
    required this.title,
    required this.body,
    required this.level,
  });

  final String title;
  final String body;
  final int level;

  factory MoegirlSection.fromJson(Map<String, dynamic> json) => MoegirlSection(
    title: jsonString(json['title'], trim: false),
    body: jsonString(json['body'], trim: false),
    level: jsonInt(json['level']).clamp(2, 6),
  );

  Map<String, dynamic> toJson() => {
    'title': title,
    'body': body,
    'level': level,
  };
}

class MoegirlException implements Exception {
  const MoegirlException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Read-only enrichment through Moegirlpedia's public MediaWiki Action API.
class MoegirlService {
  MoegirlService({Dio? dio, CommunityCache? cache, this.cacheEnabled = true})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              baseUrl: 'https://zh.moegirl.org.cn',
              connectTimeout: const Duration(seconds: 30),
              receiveTimeout: const Duration(seconds: 45),
              responseType: ResponseType.json,
              headers: const {
                'Accept': 'application/json',
                'User-Agent':
                    'MuBangumi/$muBangumiUaVersion (https://github.com/wweiyi2004/MuBangumi)',
              },
            ),
          ),
      _cache = cache ?? CommunityCache.shared;

  static final shared = MoegirlService();

  static const pageOrigin = 'https://zh.moegirl.org.cn';
  static const _cacheVersion = 2;
  static const _hitMaxAge = Duration(days: 30);
  static const _missMaxAge = Duration(days: 3);

  final Dio _dio;
  final CommunityCache _cache;
  final bool cacheEnabled;

  Future<MoegirlEntry?> findForSubject(
    Subject subject, {
    bool forceRefresh = false,
  }) async {
    final titles = _candidateTitles(subject);
    if (titles.isEmpty) return null;
    final fingerprint = titles.join('\n');
    if (!forceRefresh) {
      final cached = await _readCache(subject.id, fingerprint);
      if (cached != null) return cached.$1;
    }

    final exact = await _requestPages({
      'action': 'query',
      'titles': titles.join('|'),
      ..._fullExtractQuery,
    });
    var entry = _selectEntry(exact, subject, minimumScore: 90);

    if (entry == null) {
      final prefix = await _requestPages({
        'action': 'query',
        'generator': 'prefixsearch',
        'gpssearch': titles.first,
        'gpsnamespace': 0,
        'gpslimit': 6,
        ..._introExtractQuery,
      }, optional: true);
      entry = _selectEntry(prefix, subject, minimumScore: 100);
      if (entry != null) {
        final full = await _requestPages({
          'action': 'query',
          'titles': entry.title,
          ..._fullExtractQuery,
        });
        // The full re-fetch only enriches the entry; when it yields no usable
        // page, keep the prefix result instead of discarding a trusted match.
        entry = _selectEntry(full, subject, minimumScore: 90) ?? entry;
      }
    }

    await _writeCache(subject.id, fingerprint, entry);
    return entry;
  }

  static const Map<String, dynamic> _queryBase = {
    'prop': 'extracts|pageprops|info',
    'redirects': 1,
    'inprop': 'url',
    'format': 'json',
    'formatversion': 2,
    'origin': '*',
    'maxlag': 5,
  };

  static const Map<String, dynamic> _fullExtractQuery = {
    ..._queryBase,
    'exsectionformat': 'raw',
  };

  static const Map<String, dynamic> _introExtractQuery = {
    ..._queryBase,
    'exintro': 1,
    'explaintext': 1,
  };

  Future<({List<_MoegirlCandidate> pages, List<String> redirectedTitles})>
  _requestPages(
    Map<String, dynamic> query, {
    bool optional = false,
    int attempt = 0,
  }) async {
    const empty = (
      pages: <_MoegirlCandidate>[],
      redirectedTitles: <String>[],
    );
    try {
      final response = await _dio.get<dynamic>(
        '/api.php',
        queryParameters: query,
      );
      if ((response.statusCode ?? 500) >= 400) {
        throw MoegirlException('萌娘百科请求失败（HTTP ${response.statusCode}）');
      }
      final root = jsonMapOrNull(response.data);
      if (root == null) throw const MoegirlException('萌娘百科返回了无法识别的数据');
      final error = jsonMapOrNull(root['error']);
      if (error != null) {
        if (optional && jsonString(error['code']) == 'action-notallowed') {
          return empty;
        }
        throw MoegirlException(
          jsonString(error['info'], fallback: '萌娘百科接口暂时不可用'),
        );
      }
      final resultMap = jsonMapOrNull(root['query']);
      if (resultMap == null) return empty;
      return (
        pages: [
          for (final page in jsonMapList(resultMap['pages']))
            _MoegirlCandidate.fromApi(page),
        ],
        redirectedTitles: [
          for (final redirect in jsonMapList(resultMap['redirects']))
            if (redirect['to'] != null) redirect['to'].toString(),
        ],
      );
    } on MoegirlException {
      rethrow;
    } on DioException catch (error) {
      if (attempt == 0 && _shouldRetry(error)) {
        await Future<void>.delayed(const Duration(milliseconds: 600));
        return _requestPages(query, optional: optional, attempt: 1);
      }
      // Dio rejects 4xx/5xx responses before the status check above, so
      // classify HTTP failures here instead of reporting them as connection
      // errors (the check above still guards injected Dio instances with a
      // non-default validateStatus).
      final statusCode = error.response?.statusCode;
      if (statusCode != null) {
        throw MoegirlException('萌娘百科请求失败（HTTP $statusCode）');
      }
      throw MoegirlException(switch (error.type) {
        DioExceptionType.connectionTimeout => '连接萌娘百科超时，请检查网络后重试',
        DioExceptionType.receiveTimeout => '萌娘百科响应超时，请稍后重试',
        DioExceptionType.connectionError => '无法连接萌娘百科，请检查网络或代理设置',
        _ => '无法连接萌娘百科：${error.message ?? error}',
      });
    }
  }

  bool _shouldRetry(DioException error) {
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.connectionError) {
      return true;
    }
    final status = error.response?.statusCode;
    return status == 429 || status == 502 || status == 503 || status == 504;
  }

  MoegirlEntry? _selectEntry(
    ({List<_MoegirlCandidate> pages, List<String> redirectedTitles}) response,
    Subject subject, {
    required int minimumScore,
  }) {
    final matchTitles = {
      ..._candidateTitles(subject),
      ...response.redirectedTitles,
    };
    _MoegirlCandidate? best;
    var bestScore = -1;
    for (final candidate in response.pages) {
      if (!candidate.isUsable) continue;
      final score = _candidateScore(candidate, subject, matchTitles);
      if (score > bestScore) {
        best = candidate;
        bestScore = score;
      }
    }
    if (best == null || bestScore < minimumScore) return null;
    return best.toEntry();
  }

  int _candidateScore(
    _MoegirlCandidate candidate,
    Subject subject,
    Set<String> matchTitles,
  ) {
    final normalizedMatches = matchTitles.map(_normalizeTitle).toSet();
    final normalizedTitle = _normalizeTitle(candidate.title);
    final normalizedBase = _normalizeTitle(_baseTitle(candidate.title));
    var score = 0;
    if (normalizedMatches.contains(normalizedTitle)) {
      score += 120;
    } else if (normalizedMatches.contains(normalizedBase)) {
      score += 75;
    } else if (normalizedMatches.any(
      (title) => title.length >= 2 && normalizedTitle.startsWith(title),
    )) {
      score += 20;
    }

    final normalizedExtract = _normalizeTitle(candidate.extract);
    final originalName = _normalizeTitle(subject.name);
    final chineseName = _normalizeTitle(subject.nameCn);
    if (originalName.length >= 2 && normalizedExtract.contains(originalName)) {
      score += 25;
    }
    if (chineseName.length >= 2 &&
        chineseName != originalName &&
        normalizedExtract.contains(chineseName)) {
      score += 15;
    }

    final qualifier = _titleQualifier(candidate.title);
    if (qualifier.isNotEmpty) {
      score += _qualifierMatches(subject.type, qualifier) ? 20 : -20;
    }
    if (!normalizedMatches.contains(normalizedTitle) &&
        matchTitles.any((title) => candidate.title.startsWith('$title/'))) {
      score -= 40;
    }
    return score;
  }

  Future<(MoegirlEntry?,)?> _readCache(int subjectId, String fingerprint) async {
    if (!cacheEnabled) return null;
    final json = await _cache.readJson(_cacheKey(subjectId));
    if (json == null ||
        json['version'] != _cacheVersion ||
        json['fingerprint'] != fingerprint) {
      return null;
    }
    final savedAt = DateTime.tryParse(json['saved_at']?.toString() ?? '');
    if (savedAt == null) return null;
    final rawEntry = json['entry'];
    final maxAge = rawEntry is Map ? _hitMaxAge : _missMaxAge;
    if (DateTime.now().difference(savedAt) > maxAge) return null;
    if (rawEntry is! Map) return const (null,);
    final entry = MoegirlEntry.fromJson(jsonMap(rawEntry));
    if (entry.title.isEmpty ||
        (entry.extract.isEmpty && entry.sections.isEmpty) ||
        entry.url.isEmpty) {
      return null;
    }
    return (entry,);
  }

  Future<void> _writeCache(
    int subjectId,
    String fingerprint,
    MoegirlEntry? entry,
  ) async {
    if (!cacheEnabled) return;
    await _cache.writeJson(_cacheKey(subjectId), {
      'version': _cacheVersion,
      'fingerprint': fingerprint,
      'saved_at': DateTime.now().toIso8601String(),
      'entry': entry?.toJson(),
    });
  }

  static String _cacheKey(int subjectId) => 'moegirl_subject:$subjectId';
}

class _MoegirlCandidate {
  const _MoegirlCandidate({
    required this.pageId,
    required this.title,
    required this.extract,
    required this.sections,
    required this.url,
    required this.revisionId,
    required this.isDisambiguation,
    required this.isMissing,
  });

  factory _MoegirlCandidate.fromApi(Map<String, dynamic> json) {
    final props = jsonMap(json['pageprops']);
    final title = jsonString(json['title']);
    final rawExtract = jsonString(json['extract'], trim: false);
    final parsed = rawExtract.contains(RegExp(r'<h[2-6]\b'))
        ? _parseNativeExtract(rawExtract)
        : (intro: _stripHtml(rawExtract), sections: const <MoegirlSection>[]);
    final fullUrl = jsonString(json['fullurl']);
    final pageId = jsonInt(json['pageid']);
    return _MoegirlCandidate(
      pageId: pageId,
      title: title,
      extract: parsed.intro,
      sections: parsed.sections,
      url: fullUrl.isNotEmpty
          ? fullUrl
          : Uri.https('zh.moegirl.org.cn', '/$title').toString(),
      revisionId: jsonInt(json['lastrevid']),
      isDisambiguation: props.containsKey('disambiguation'),
      isMissing: json.containsKey('missing') || pageId <= 0,
    );
  }

  final int pageId;
  final String title;
  final String extract;
  final List<MoegirlSection> sections;
  final String url;
  final int revisionId;
  final bool isDisambiguation;
  final bool isMissing;

  bool get isUsable =>
      !isMissing &&
      !isDisambiguation &&
      title.isNotEmpty &&
      (extract.isNotEmpty || sections.isNotEmpty);

  MoegirlEntry toEntry() => MoegirlEntry(
    pageId: pageId,
    title: title,
    extract: extract,
    url: url,
    revisionId: revisionId,
    sections: sections,
  );
}

List<String> _candidateTitles(Subject subject) {
  final titles = <String>[];
  for (final raw in [subject.nameCn, subject.name]) {
    final title = raw.trim().replaceAll('|', ' ');
    if (title.isEmpty ||
        titles.any((item) => _normalizeTitle(item) == _normalizeTitle(title))) {
      continue;
    }
    titles.add(title);
  }
  return titles;
}

String _normalizeTitle(String value) => value.toLowerCase().replaceAll(
  RegExp(r'[\s　·・:：!！?？,，.。;；「」『』《》〈〉【】\[\]()（）_\-—–~～/\\]'),
  '',
);

String _baseTitle(String title) =>
    title.replaceFirst(RegExp(r'[\(（][^\)）]+[\)）]\s*$'), '').trim();

String _titleQualifier(String title) =>
    RegExp(r'[\(（]([^\)）]+)[\)）]\s*$').firstMatch(title)?.group(1)?.trim() ??
    '';

bool _qualifierMatches(SubjectType type, String qualifier) {
  final allowed = switch (type) {
    SubjectType.anime => const ['动画', '漫画', '轻小说', '小说', '作品'],
    SubjectType.book => const ['漫画', '轻小说', '小说', '书籍', '绘本'],
    SubjectType.music => const ['歌曲', '音乐', '专辑'],
    SubjectType.game => const ['游戏'],
    SubjectType.real => const ['电视剧', '电影', '真人', '特摄'],
  };
  return allowed.any(qualifier.contains);
}

/// Strips block-level HTML out of a heading-less extract, keeping paragraph
/// breaks and decoding entity references (e.g. `&amp;`).
String _stripHtml(String source) {
  final fragment = html_parser.parseFragment(source);
  final blocks = <String>[
    for (final node in fragment.nodes)
      if (node is Element) _nativeBlockText(node),
  ].where((block) => block.isNotEmpty);
  if (blocks.isNotEmpty) return _compactText(blocks.join('\n\n'));
  // No block elements (e.g. plain text): decode entities via the DOM text.
  return _compactText(fragment.text ?? '');
}

({String intro, List<MoegirlSection> sections}) _parseNativeExtract(
  String source,
) {
  final fragment = html_parser.parseFragment(source);
  final intro = <String>[];
  final sections = <MoegirlSection>[];
  String? currentTitle;
  var currentLevel = 2;
  var currentBlocks = <String>[];

  void flushSection() {
    final title = currentTitle;
    final body = _compactText(currentBlocks.join('\n\n'));
    if (title != null && title.isNotEmpty && body.isNotEmpty) {
      sections.add(
        MoegirlSection(title: title, body: body, level: currentLevel),
      );
    }
    currentBlocks = <String>[];
  }

  for (final node in fragment.nodes) {
    if (node is! Element) continue;
    final headingMatch = RegExp(r'^h([2-6])$').firstMatch(node.localName ?? '');
    if (headingMatch != null) {
      flushSection();
      currentTitle = _compactText(node.text);
      currentLevel = int.parse(headingMatch.group(1)!);
      continue;
    }
    final block = _nativeBlockText(node);
    if (block.isEmpty) continue;
    if (currentTitle == null) {
      intro.add(block);
    } else {
      currentBlocks.add(block);
    }
  }
  flushSection();
  return (intro: _compactText(intro.join('\n\n')), sections: sections);
}

String _nativeBlockText(Element element) {
  switch (element.localName) {
    case 'p':
    case 'blockquote':
      return _compactText(element.text);
    case 'ul':
    case 'ol':
      final ordered = element.localName == 'ol';
      final items = element.children
          .where((child) => child.localName == 'li')
          .toList(growable: false);
      return [
        for (var index = 0; index < items.length; index++)
          '${ordered ? '${index + 1}.' : '•'} ${_compactText(items[index].text)}',
      ].where((line) => line.trim().length > 2).join('\n');
    case 'dl':
      return element.children
          .where((child) => child.localName == 'dt' || child.localName == 'dd')
          .map((child) => _compactText(child.text))
          .where((text) => text.isNotEmpty)
          .join('\n');
    case 'table':
      return element
          .querySelectorAll('tr')
          .map((row) {
            return row
                .querySelectorAll('th, td')
                .map((cell) => _compactText(cell.text))
                .where((text) => text.isNotEmpty)
                .join(' · ');
          })
          .where((row) => row.isNotEmpty)
          .join('\n');
    default:
      return '';
  }
}

String _compactText(String value) {
  final compact = value
      .replaceAll('\r\n', '\n')
      .replaceAll(RegExp(r'[ \t]+'), ' ')
      .replaceAll(RegExp(r' *\n *'), '\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
  final runes = compact.runes.toList(growable: false);
  if (runes.length <= 12000) return compact;
  return '${String.fromCharCodes(runes.take(12000)).trimRight()}…';
}
