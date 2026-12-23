import 'dart:convert';

import 'package:charset/charset.dart';
import 'package:dio/dio.dart';
import 'package:xml/xml.dart';

import 'rss_models.dart';

class RssFetchResult {
  const RssFetchResult({
    required this.entries,
    this.etag = '',
    this.lastModified = '',
    this.notModified = false,
  });

  final List<RssFeedEntry> entries;
  final String etag;
  final String lastModified;
  final bool notModified;
}

/// Charset-aware RSS 2.0 / Atom feed fetcher & parser (supports GBK/GB2312/UTF-8,
/// ETag / If-Modified-Since caching, and torrent enclosure extraction).
class RssFetcher {
  static const int maxFeedBytes = 10 * 1024 * 1024;

  RssFetcher({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                connectTimeout: const Duration(seconds: 20),
                receiveTimeout: const Duration(seconds: 30),
                headers: const {
                  'User-Agent': 'MuBangumi/3.0.0 (RSS reminder; +local)',
                  'Accept':
                      'application/rss+xml, application/atom+xml, application/xml, text/xml, */*',
                },
                responseType: ResponseType.bytes,
                validateStatus: (code) =>
                    code != null && ((code >= 200 && code < 300) || code == 304),
              ),
            );

  final Dio _dio;

  static final _httpCharset = RegExp(
    r'charset\s*=\s*"?([A-Za-z0-9_\-]+)',
    caseSensitive: false,
  );
  static final _declaredEncoding = RegExp(
    r'''encoding\s*=\s*["']([A-Za-z0-9_-]+)["']''',
    caseSensitive: false,
  );

  static String decodeFeedBytes(List<int> bytes, {String? contentType}) {
    final encoding = _feedEncoding(bytes, contentType);
    if (identical(encoding, utf8)) {
      return utf8.decode(bytes, allowMalformed: true);
    }
    if (encoding is GbkCodec) {
      return encoding.decode(bytes, allowMalformed: true);
    }
    return encoding.decode(bytes);
  }

  static Encoding _feedEncoding(List<int> bytes, String? contentType) {
    if (contentType != null) {
      final declared = _httpCharset.firstMatch(contentType)?.group(1);
      if (declared != null) {
        final resolved = Charset.getByName(declared);
        if (resolved == null) {
          throw FormatException('暂不支持该 RSS 字符集：$declared');
        }
        return resolved;
      }
    }
    final head = latin1.decode(
      bytes.length > 256 ? bytes.sublist(0, 256) : bytes,
      allowInvalid: true,
    );
    final sniffed = _declaredEncoding.firstMatch(head)?.group(1);
    if (sniffed != null) {
      final resolved = Charset.getByName(sniffed);
      if (resolved == null) {
        throw FormatException('暂不支持该 RSS 字符集：$sniffed');
      }
      return resolved;
    }
    return utf8;
  }

  Future<RssFetchResult> fetch(
    String url, {
    String etag = '',
    String lastModified = '',
  }) async {
    final uri = Uri.tryParse(url.trim());
    final scheme = uri?.scheme.toLowerCase();
    if (uri == null || (scheme != 'http' && scheme != 'https') || uri.host.isEmpty) {
      throw const FormatException('仅支持有效的 http/https RSS 订阅链接');
    }

    final headers = <String, dynamic>{};
    if (etag.isNotEmpty) headers['If-None-Match'] = etag;
    if (lastModified.isNotEmpty) headers['If-Modified-Since'] = lastModified;

    final cancelToken = CancelToken();
    var exceededLimit = false;
    final Response<List<int>> response;
    try {
      response = await _dio.get<List<int>>(
        uri.toString(),
        cancelToken: cancelToken,
        options: Options(
          headers: headers,
          responseType: ResponseType.bytes,
          validateStatus: (code) =>
              code != null && ((code >= 200 && code < 300) || code == 304),
        ),
        onReceiveProgress: (received, total) {
          if (received > maxFeedBytes || (total > 0 && total > maxFeedBytes)) {
            exceededLimit = true;
            if (!cancelToken.isCancelled) {
              cancelToken.cancel('RSS response exceeded $maxFeedBytes bytes');
            }
          }
        },
      );
    } on DioException catch (e) {
      if (exceededLimit && e.type == DioExceptionType.cancel) {
        throw const FormatException('RSS 内容过大，超过 10MB 限制');
      }
      rethrow;
    }

    if (response.statusCode == 304) {
      return RssFetchResult(
        entries: const [],
        etag: etag,
        lastModified: lastModified,
        notModified: true,
      );
    }

    final rawBytes = response.data ?? const <int>[];
    if (rawBytes.length > maxFeedBytes) {
      throw const FormatException('RSS 内容过大，超过 10MB 限制');
    }

    final body = decodeFeedBytes(
      rawBytes,
      contentType: response.headers.value('content-type'),
    );
    if (body.trim().isEmpty) {
      throw const FormatException('RSS 内容为空');
    }

    return RssFetchResult(
      entries: parseFeedXml(body),
      etag: response.headers.value('etag') ?? etag,
      lastModified: response.headers.value('last-modified') ?? lastModified,
    );
  }

  static List<RssFeedEntry> parseFeedXml(String body) {
    final XmlDocument document;
    try {
      document = XmlDocument.parse(body);
    } on XmlException {
      throw const FormatException('RSS 源返回了无法解析的 XML 内容');
    }
    final name = document.rootElement.name.local.toLowerCase();
    if (name == 'rss' || name == 'rdf') return _parseRss(document);
    if (name == 'feed') return _parseAtom(document);
    final rss = _parseRss(document);
    return rss.isNotEmpty ? rss : _parseAtom(document);
  }

  static List<RssFeedEntry> _parseRss(XmlDocument document) {
    final result = <RssFeedEntry>[];
    for (final item in document.findAllElements('item')) {
      final title = _text(item, 'title');
      final enclosure = _enclosureUrl(item);
      final link = enclosure ?? _text(item, 'link');
      final magnet = link.startsWith('magnet:') ? link : '';
      final guidText = _text(item, 'guid');
      final guid = guidText.isNotEmpty
          ? guidText
          : (link.isNotEmpty ? link : _stableGuid(title));
      if (title.isEmpty && link.isEmpty) continue;
      result.add(
        RssFeedEntry(
          guid: guid,
          title: title,
          link: link,
          magnet: magnet,
          publishedAt:
              _parseDate(_text(item, 'pubDate')) ?? _parseDate(_text(item, 'date')),
        ),
      );
    }
    return result;
  }

  static List<RssFeedEntry> _parseAtom(XmlDocument document) {
    final result = <RssFeedEntry>[];
    for (final entry in document.findAllElements('entry')) {
      final title = _text(entry, 'title');
      final link = _atomLink(entry);
      final id = _text(entry, 'id');
      final guid =
          id.isNotEmpty ? id : (link.isNotEmpty ? link : _stableGuid(title));
      if (title.isEmpty && link.isEmpty) continue;
      result.add(
        RssFeedEntry(
          guid: guid,
          title: title,
          link: link,
          magnet: link.startsWith('magnet:') ? link : '',
          publishedAt: _parseDate(_text(entry, 'updated')) ??
              _parseDate(_text(entry, 'published')),
        ),
      );
    }
    return result;
  }

  static String _text(XmlElement parent, String localName) {
    for (final child in parent.childElements) {
      if (child.name.local == localName) return child.innerText.trim();
    }
    return '';
  }

  static String? _enclosureUrl(XmlElement item) {
    for (final child in item.childElements) {
      if (child.name.local == 'enclosure') {
        final url = child.getAttribute('url')?.trim() ?? '';
        if (url.isNotEmpty) return url;
      }
    }
    return null;
  }

  static String _atomLink(XmlElement entry) {
    var alternate = '';
    var any = '';
    for (final child in entry.childElements) {
      if (child.name.local != 'link') continue;
      final href = child.getAttribute('href')?.trim() ?? '';
      if (href.isEmpty) continue;
      final rel = child.getAttribute('rel') ?? 'alternate';
      if (rel == 'enclosure' || rel == 'related') return href;
      if (rel == 'alternate' && alternate.isEmpty) alternate = href;
      if (any.isEmpty) any = href;
    }
    return alternate.isNotEmpty ? alternate : any;
  }

  static String _stableGuid(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16);
  }

  static DateTime? _parseDate(String raw) {
    if (raw.isEmpty) return null;
    try {
      return DateTime.parse(raw);
    } catch (_) {
      final match = RegExp(
        r'(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})'
        r'(?:\s+(UTC|GMT|([+-])(\d{2})(\d{2})))?',
      ).firstMatch(raw);
      if (match == null) return null;
      const months = {
        'Jan': 1, 'Feb': 2, 'Mar': 3, 'Apr': 4, 'May': 5, 'Jun': 6,
        'Jul': 7, 'Aug': 8, 'Sep': 9, 'Oct': 10, 'Nov': 11, 'Dec': 12,
      };
      final month = months[match.group(2)!];
      if (month == null) return null;
      final base = DateTime.utc(
        int.parse(match.group(3)!),
        month,
        int.parse(match.group(1)!),
        int.parse(match.group(4)!),
        int.parse(match.group(5)!),
        int.parse(match.group(6)!),
      );
      final zone = match.group(7);
      if (zone == null || zone == 'UTC' || zone == 'GMT') return base;
      final sign = match.group(8) == '-' ? -1 : 1;
      final offset = Duration(
        hours: sign * int.parse(match.group(9)!),
        minutes: sign * int.parse(match.group(10)!),
      );
      return base.subtract(offset);
    }
  }
}
