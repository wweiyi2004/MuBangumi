import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;
import '../models/bangumi_models.dart';

/// Structured DOM parser for Bangumi classic website pages (PM V2, legacy PM,
/// signed-in header check, Cloudflare challenge detection, and CSRF form params).
class BgmHtmlPage {
  final String source;
  late final Document document = html_parser.parse(source);

  BgmHtmlPage(this.source);

  static final _bgUrlRe = RegExp(
    r'''url\((?:['"])?([^)'";]+)''',
    caseSensitive: false,
  );
  static final _convIdRe = RegExp(r'/conversation/(\d+)');
  static final _failureNoticeRe = RegExp(
    r'失败|未成功|不成功|错误|无效|过期|重试|无法|不能|请勿|禁止|拒绝|频繁|间隔|仅接收好友|\berror\b|\bfailed\b|\bfail\b',
    caseSensitive: false,
  );
  static final _successNoticeRe = RegExp(
    r'(?:短信|私信|消息).{0,12}已(?:成功)?(?:发送|發送)|(?:发送|發送)成功|\bmessage (?:was |has been )?sent\b',
    caseSensitive: false,
  );

  /// Reads the signed-in Bangumi username from official chrome navigation only.
  late final String? signedInUser = _parseSignedInUser();

  String? _parseSignedInUser() {
    final links = document.querySelectorAll(
      '#headerNeue2 > div > .idBadgerNeue a.avatar[href], #badgeUserPanel a.avatar[href], #dock a[href]',
    );
    final ids = <String>{};
    for (final link in links) {
      final uri = Uri.tryParse(link.attributes['href'] ?? '');
      if (uri == null) continue;
      if (uri.hasScheme && !const ['http', 'https'].contains(uri.scheme)) {
        continue;
      }
      if (uri.hasAuthority &&
          !const ['bgm.tv', 'bangumi.tv', 'chii.in']
              .contains(uri.host.toLowerCase())) {
        continue;
      }
      if (uri.pathSegments.length >= 2 &&
          uri.pathSegments.first == 'user' &&
          uri.pathSegments[1].isNotEmpty) {
        ids.add(uri.pathSegments[1]);
      }
    }
    return ids.length == 1 ? ids.single : null;
  }

  /// Detects Cloudflare interstitial / Turnstile challenge pages without
  /// falsely flagging ordinary pages that merely include Cloudflare's JSD script.
  bool isCloudflareChallenge({String? cfMitigated}) {
    if (cfMitigated?.trim().toLowerCase() == 'challenge') return true;
    final lower = source.toLowerCase();
    if (!lower.contains('cloudflare') &&
        !lower.contains('cf-chl-') &&
        !lower.contains('challenge-platform') &&
        !lower.contains('_cf_chl_opt') &&
        !lower.contains('challenge-form')) {
      return false;
    }
    if (signedInUser != null) return false;
    final title = document.querySelector('title')?.text.toLowerCase() ?? '';
    final challengeTitle = title.contains('just a moment') ||
        title.contains('checking your browser') ||
        title.contains('attention required');
    final challengeForm = document.querySelector(
          '#challenge-form, #cf-challenge-running, #cf-challenge-error',
        ) !=
        null;
    final scripts = document.querySelectorAll('script');
    final hasChlScript = scripts.any((s) {
      final src = (s.attributes['src'] ?? '').toLowerCase();
      return (src.contains('/cdn-cgi/challenge-platform/') &&
              !src.contains('/scripts/jsd/')) ||
          RegExp(r'\b(?:window\.)?_cf_chl_opt\s*=').hasMatch(s.text);
    });
    return challengeForm || (challengeTitle && (hasChlScript || lower.contains('cloudflare')));
  }

  bool get looksLikeLoginPage {
    if (signedInUser != null) return false;
    for (final form in document.querySelectorAll('form')) {
      final action =
          Uri.tryParse(form.attributes['action'] ?? '')?.path.toLowerCase();
      final isLogin = form.id.toLowerCase() == 'loginform' ||
          action == '/login' ||
          action == '/followtherabbit';
      if (isLogin &&
          form.querySelector(
                'input[type="password"], input[name="password"]',
              ) !=
              null) {
        return true;
      }
    }
    if (document.querySelector(
          '#headerNeue2 .idBadgerNeue > .guest, #badgeUserPanel .guest',
        ) !=
        null) {
      return true;
    }
    return document
        .querySelectorAll('#colunmNotice, #columnNotice, .errorMessage')
        .any((el) => el.text.contains('请先登录'));
  }

  List<String> get notices => document
      .querySelectorAll(
        '#colunmNotice .text, #columnNotice .text, .errorMessage, .alert-error, .alert-danger, .message.error',
      )
      .map((e) => e.text.replaceAll(RegExp(r'\s+'), ' ').trim())
      .where((t) => t.isNotEmpty)
      .toList();

  String? get submissionError {
    for (final text in notices) {
      if (_failureNoticeRe.hasMatch(text)) return text;
    }
    return null;
  }

  bool get hasSubmissionSuccess {
    final list = notices;
    if (list.any(_failureNoticeRe.hasMatch)) return false;
    return list.any(_successNoticeRe.hasMatch);
  }

  bool get hasMailboxLayout =>
      document.querySelector('.pm-conversation-list') != null ||
      document.querySelector('table.topic_list') != null ||
      (signedInUser != null &&
          (document.querySelector('#pm_main') != null ||
              (document.querySelector('a[href="/pm/inbox.chii"]') != null &&
                  document.querySelector('a[href="/pm/outbox.chii"]') != null)));

  String? inputValue(String name) {
    final el = document.querySelector('input[name="$name"]');
    return el?.attributes['value']?.trim();
  }

  static final _formhashLogoutRe = RegExp(
    r'/logout/([0-9a-f]{8,})\b',
    caseSensitive: false,
  );

  String? get formhash {
    final fromInput = inputValue('formhash');
    if (fromInput != null && fromInput.isNotEmpty) return fromInput;
    final fromLogout = _formhashLogoutRe.firstMatch(source)?.group(1)?.trim();
    if (fromLogout != null && fromLogout.isNotEmpty) return fromLogout;
    return null;
  }

  /// Parses the classic Bangumi create-topic / create-blog `<form>` that holds
  /// both `title` and `content` fields, preserving its `action`, `submit`
  /// button label (e.g. `加上去`), and hidden fields (`formhash`, etc.).
  ({String action, Map<String, String> fields})? parseCreateForm() {
    for (final form in document.querySelectorAll('form')) {
      if (form.querySelector('[name="title"]') == null ||
          form.querySelector('[name="content"]') == null) {
        continue;
      }
      final fields = <String, String>{};
      for (final input in form.querySelectorAll('input, textarea')) {
        final name = input.attributes['name']?.trim() ?? '';
        if (name.isEmpty) continue;
        final type = (input.attributes['type'] ?? '').toLowerCase();
        if (type == 'submit' || type == 'button' || type == 'image') {
          if (name == 'submit' && !fields.containsKey('submit')) {
            fields['submit'] = input.attributes['value'] ?? '加上去';
          }
          continue;
        }
        if (type == 'checkbox' || type == 'radio') {
          if (input.attributes.containsKey('checked')) {
            fields[name] = input.attributes['value'] ?? '1';
          }
          continue;
        }
        fields[name] = input.attributes['value'] ?? '';
      }
      final action = form.attributes['action']?.trim() ?? '';
      return (action: action, fields: fields);
    }
    return null;
  }

  /// Parses a classic Bangumi group topic HTML page (`/group/topic/{id}`) into
  /// a [BgmTopicDetail] with 2-level nested sub-replies preserved under each
  /// parent floor. Used as fallback when P1 denies access to private groups.
  BgmTopicDetail? parseGroupTopicDetail(int topicId) {
    final postTopic = document.querySelector('.postTopic');
    final commentList = document.querySelector('#comment_list');
    final heading =
        document.querySelector('h1.title') ?? document.querySelector('h1');
    if (postTopic == null && commentList == null) return null;

    final contextLink = document.querySelector('h1.nameSingle a') ??
        heading?.querySelector('span a');
    final titleHeading = heading?.clone(true);
    for (final span in titleHeading?.querySelectorAll('span') ?? <Element>[]) {
      span.remove();
    }
    final title = titleHeading?.text.trim() ?? '小组话题 #$topicId';
    final sourceTitle = contextLink?.text.trim() ?? '';

    BgmUser? creator;
    String opContent = '';
    int createdAt = 0;
    if (postTopic != null) {
      creator = _parseClassicPostUser(postTopic, isSub: false);
      final bodyEl = postTopic.querySelector('.topic_content');
      opContent = bodyEl != null ? _extractClassicHtmlText(bodyEl) : '';
      createdAt = _parseClassicPostTime(postTopic);
    }

    final replies = <BgmComment>[];
    for (final row in document.querySelectorAll('#comment_list > .row_reply')) {
      final postId = _parseClassicPostId(row.id);
      final user = _parseClassicPostUser(row, isSub: false);
      final created = _parseClassicPostTime(row);
      final msgEl = row.querySelector('.reply_content > .message') ??
          row.querySelector('.reply_content');
      final cloned = msgEl?.clone(true);
      for (final extra in cloned?.querySelectorAll(
            '.sub_reply_bg, .topic_sub_reply, .likes_grid, .post_actions',
          ) ??
          <Element>[]) {
        extra.remove();
      }
      final content = cloned != null ? _extractClassicHtmlText(cloned) : '';

      final subReplies = <BgmComment>[];
      for (final subRow in row.querySelectorAll('.sub_reply_bg')) {
        final subId = _parseClassicPostId(subRow.id);
        final subUser = _parseClassicPostUser(subRow, isSub: true);
        final subTime = _parseClassicPostTime(subRow);
        final subBodyEl = subRow.querySelector('.cmt_sub_content');
        final subContent =
            subBodyEl != null ? _extractClassicHtmlText(subBodyEl) : '';
        if (subContent.isEmpty) continue;
        subReplies.add(
          BgmComment(
            id: subId,
            user: subUser,
            content: subContent,
            createdAt: subTime,
          ),
        );
      }

      if (content.isEmpty && subReplies.isEmpty) continue;
      replies.add(
        BgmComment(
          id: postId,
          user: user,
          content: content,
          createdAt: created,
          replies: subReplies,
        ),
      );
    }

    return BgmTopicDetail(
      id: topicId,
      kind: 'group',
      title: title,
      sourceTitle: sourceTitle,
      creator: creator,
      createdAt: createdAt,
      content: opContent,
      replies: replies,
    );
  }

  int _parseClassicPostId(String rawId) {
    final m = RegExp(r'(\d+)').firstMatch(rawId);
    return m != null ? (int.tryParse(m.group(1)!) ?? 0) : 0;
  }

  BgmUser? _parseClassicPostUser(Element container, {required bool isSub}) {
    final authorLink = isSub
        ? container.querySelector('strong.userName a')
        : container.querySelector('strong a.l');
    final href = authorLink?.attributes['href'] ?? '';
    final handle = RegExp(r'/user/([^/?#]+)').firstMatch(href)?.group(1) ??
        container.attributes['data-item-user'] ??
        '';
    final nickname = authorLink?.text.trim() ?? handle;
    final avatarStyle =
        container.querySelector('.avatarNeue')?.attributes['style'] ?? '';
    final avatar = _normalizeUrl(
      _bgUrlRe.firstMatch(avatarStyle)?.group(1) ?? '',
    );
    if (handle.isEmpty && nickname.isEmpty) return null;
    return BgmUser(
      id: 0,
      username: handle,
      nickname: nickname.isNotEmpty ? nickname : handle,
      avatar: avatar,
    );
  }

  int _parseClassicPostTime(Element container) {
    final infoText = container.querySelector('.post_actions.re_info')?.text ??
        container.querySelector('.re_info')?.text ??
        '';
    final match = RegExp(r'\d{4}[-/]\d{1,2}[-/]\d{1,2}\s+\d{1,2}:\d{2}')
        .firstMatch(infoText);
    if (match == null) return 0;
    return _parseTime(match.group(0)!, 0);
  }

  String _extractClassicHtmlText(Element el) {
    final raw = el.innerHtml
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</p\s*>', caseSensitive: false), '\n')
        .replaceAllMapped(
          RegExp(r'<div class="quote"><q>(.*?)</q></div>', dotAll: true),
          (m) => '[quote]${m.group(1) ?? ''}[/quote]\n',
        )
        .replaceAll(RegExp(r'<[^>]*>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    return raw;
  }

  static final _avatarUidRe = RegExp(
    r'/(\d+)(?:_[^./?]+)?\.(?:jpg|jpeg|png|webp|gif)(?:\?|$)',
    caseSensitive: false,
  );
  static final _userHrefRe = RegExp(r'/user/([^/?#]+)');

  static String _extractUserHandle(String href) {
    final match = _userHrefRe.firstMatch(href);
    if (match != null) return match.group(1)!.trim();
    return '';
  }

  /// Parses PM V2 conversation list (`.pm-conversation-item`) with legacy table fallback.
  List<BgmChatConversation> parsePmConversations() {
    final items = <BgmChatConversation>[];
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    var idx = 0;

    for (final row in document.querySelectorAll('a.pm-conversation-item')) {
      final href = row.attributes['href'] ?? '';
      final convId = _convIdRe.firstMatch(href)?.group(1) ?? '';
      if (convId.isEmpty) continue;

      final avatarStyle =
          row.querySelector('.avatarNeue')?.attributes['style'] ?? '';
      final avatar = _normalizeUrl(_bgUrlRe.firstMatch(avatarStyle)?.group(1) ?? '');
      final name =
          row.querySelector('.pm-conversation-name')?.text.trim() ?? '班友 #$convId';
      final dateStr =
          row.querySelector('.pm-conversation-date')?.text.trim() ?? '';
      var rawDesc = row.querySelector('.pm-conversation-desc')?.text.trim() ?? '';
      rawDesc = rawDesc.replaceAll(RegExp(r'\s+'), ' ').trim();
      final hasRe = rawDesc.startsWith('Re:');
      final clean = hasRe ? rawDesc.substring(3).trim() : rawDesc;
      var preview = clean;
      if (clean.contains(' / ')) {
        final parts = clean.split(' / ');
        preview = parts.skip(1).join(' / ').trim();
      }
      if (hasRe && preview.isNotEmpty) preview = 'Re: $preview';

      final isUnread = row.classes.contains('pm_new') ||
          row.querySelector('.pm_new') != null ||
          row.querySelector('.pm-conversation-unread') != null;

      final uidStr = _avatarUidRe.firstMatch(avatar)?.group(1);
      final uid = int.tryParse(uidStr ?? '') ?? 0;
      final rowUserHandle = row
          .querySelectorAll('a[href*="/user/"]')
          .map((a) => _extractUserHandle(a.attributes['href'] ?? ''))
          .firstWhere((h) => h.isNotEmpty, orElse: () => '');
      final ts = _parseTime(dateStr, nowSec - idx * 60);
      idx++;

      items.add(
        BgmChatConversation(
          id: 'pm_$convId',
          peer: BgmUser(
            id: uid,
            username: rowUserHandle.isNotEmpty
                ? rowUserHandle
                : (uid > 0 ? '$uid' : convId),
            nickname: name,
            avatar: avatar,
          ),
          lastMessage: preview.isNotEmpty ? preview : '点击查看私信对话',
          updatedAt: ts,
          unreadCount: isUnread ? 1 : 0,
          isSyncedFromPm: true,
          messages: [
            BgmChatMessage(
              id: 'preview_$convId',
              senderUsername: name,
              isMe: false,
              text: preview.isNotEmpty ? preview : '点击加载完整对话记录',
              createdAt: ts,
            ),
          ],
        ),
      );
    }

    if (items.isEmpty) {
      for (final row in document.querySelectorAll('table.topic_list > tbody > tr')) {
        final a = row.querySelector('a.avatar');
        final href = a?.attributes['href'] ?? '';
        final id = _convIdRe.firstMatch(href)?.group(1) ??
            RegExp(r'/view/(\d+)').firstMatch(href)?.group(1) ??
            '';
        if (id.isEmpty) continue;
        final userLink = row.querySelector('small.sub_title > a');
        final title = row.querySelector('a.l')?.text.trim() ??
            row.querySelector('td a')?.text.trim() ??
            '私信消息';
        final handle =
            _extractUserHandle(userLink?.attributes['href'] ?? '');
        final nick = userLink?.text.trim() ?? handle;
        final style = row.querySelector('.avatarNeue')?.attributes['style'] ?? '';
        final avatar = _normalizeUrl(_bgUrlRe.firstMatch(style)?.group(1) ?? '');
        final uidStr = _avatarUidRe.firstMatch(avatar)?.group(1);
        final uid = int.tryParse(uidStr ?? '') ?? 0;
        final ts = _parseTime(
          row.querySelector('small.time')?.text.trim() ?? '',
          nowSec - idx * 60,
        );
        idx++;
        items.add(
          BgmChatConversation(
            id: 'pm_$id',
            peer: BgmUser(
              id: uid,
              username: handle.isNotEmpty
                  ? handle
                  : (uid > 0 ? '$uid' : id),
              nickname: nick.isNotEmpty ? nick : '班友',
              avatar: avatar,
            ),
            lastMessage: title,
            updatedAt: ts,
            unreadCount: row.querySelector('td.pm_new') != null ? 1 : 0,
            isSyncedFromPm: true,
            messages: [
              BgmChatMessage(
                id: 'legacy_$id',
                senderUsername: handle,
                isMe: false,
                text: title,
                createdAt: ts,
              ),
            ],
          ),
        );
      }
    }

    return items;
  }

  /// Parses PM V2 conversation detail page (`/pm/conversation/{id}.chii`).
  ({
    List<BgmChatMessage> messages,
    String? peerHandle,
    String? peerName,
    String? formhash,
    String? msgReceivers,
    String? related,
    String? msgTitle,
    String? newTopic,
  }) parsePmConversationDetail(String convId, {String myHandle = 'me'}) {
    final titleLink = document.querySelector('.pm-chat-title strong a.l');
    final peerName = titleLink?.text.trim();
    final peerHandle =
        _extractUserHandle(titleLink?.attributes['href'] ?? '');

    final messages = <BgmChatMessage>[];
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final listRoot = document.querySelector('div.pm-message-list');
    final children = listRoot?.children ?? const <Element>[];
    var i = 0;

    for (final el in children) {
      if (!el.classes.contains('pm-message')) continue;
      i++;
      final isSelf = el.classes.contains('pm-message-self');
      final senderHref = el.querySelector('a.avatar')?.attributes['href'] ?? '';
      final senderHandle = _extractUserHandle(senderHref);
      final bodyEl = el.querySelector('div.pm-message-body');
      final bodyHtml = bodyEl?.innerHtml ?? '';
      final text = bodyHtml
          .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
          .replaceAll(RegExp(r'<[^>]*>'), '')
          .replaceAll('&nbsp;', ' ')
          .replaceAll('&lt;', '<')
          .replaceAll('&gt;', '>')
          .replaceAll('&amp;', '&')
          .replaceAll('&quot;', '"')
          .replaceAll('&#39;', "'")
          .trim();
      if (text.isEmpty) continue;
      final timeRaw = (el.querySelector('div.pm-message-info small')?.text ?? '')
          .replaceAll(RegExp(r'\s*/\s*del\s*$'), '')
          .trim();
      final ts = _parseTime(timeRaw, nowSec - (children.length - i) * 20);

      messages.add(
        BgmChatMessage(
          id: 'pm_${convId}_$i',
          senderUsername: isSelf
              ? myHandle
              : (senderHandle.isNotEmpty
                  ? senderHandle
                  : (peerHandle.isNotEmpty ? peerHandle : 'peer')),
          isMe: isSelf,
          text: text,
          createdAt: ts,
        ),
      );
    }

    // Legacy classic PM view fallback when `div.pm-message-list` is absent.
    if (messages.isEmpty && listRoot == null) {
      final legacyRows = document.querySelectorAll('#pm_main .commentList > div');
      for (final row in legacyRows) {
        final bodyEl = row.querySelector('.text_pm, .message');
        if (bodyEl == null) continue;
        final text = _extractClassicHtmlText(bodyEl);
        if (text.isEmpty) continue;
        i++;
        final senderLink = row.querySelector('a.l, a.avatar');
        final senderHandle =
            _extractUserHandle(senderLink?.attributes['href'] ?? '');
        final isSelf = senderHandle.isNotEmpty &&
            myHandle.isNotEmpty &&
            senderHandle.toLowerCase() == myHandle.toLowerCase();
        final timeText =
            row.querySelector('.re_info, small.grey')?.text.trim() ?? '';
        final ts = _parseTime(timeText, nowSec - (legacyRows.length - i) * 20);
        messages.add(
          BgmChatMessage(
            id: 'pm_${convId}_$i',
            senderUsername: isSelf
                ? myHandle
                : (senderHandle.isNotEmpty
                    ? senderHandle
                    : (peerHandle.isNotEmpty ? peerHandle : 'peer')),
            isMe: isSelf,
            text: text,
            createdAt: ts,
          ),
        );
      }
    }

    return (
      messages: messages,
      peerHandle: peerHandle.isEmpty ? null : peerHandle,
      peerName: (peerName == null || peerName.isEmpty) ? null : peerName,
      formhash: inputValue('formhash'),
      msgReceivers: inputValue('msg_receivers'),
      related: inputValue('related'),
      msgTitle: inputValue('msg_title'),
      newTopic: inputValue('new_topic'),
    );
  }

  static String _normalizeUrl(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return '';
    if (s.startsWith('//')) return 'https:$s';
    if (s.startsWith('http://')) return s.replaceFirst('http://', 'https://');
    return s;
  }

  static int _parseTime(String raw, int fallback) {
    final s = raw.trim();
    if (s.isEmpty) return fallback;
    final dt = DateTime.tryParse(s.replaceAll('/', '-'));
    if (dt != null) return dt.millisecondsSinceEpoch ~/ 1000;
    final m = RegExp(r'(\d{4})-(\d{1,2})-(\d{1,2})(?:\s+(\d{1,2}):(\d{1,2}))?')
        .firstMatch(s);
    if (m != null) {
      return DateTime(
            int.parse(m.group(1)!),
            int.parse(m.group(2)!),
            int.parse(m.group(3)!),
            int.tryParse(m.group(4) ?? '0') ?? 0,
            int.tryParse(m.group(5) ?? '0') ?? 0,
          ).millisecondsSinceEpoch ~/
          1000;
    }
    return fallback;
  }
}
