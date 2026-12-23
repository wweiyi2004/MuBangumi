import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/api/bangumi_api.dart';
import '../../core/auth/auth_provider.dart';
import '../../core/models/bangumi_models.dart';
import '../../core/navigation/koma_navigator.dart';
import '../../core/theme/koma_theme.dart';
import '../../core/widgets/bangumi_smiles.dart';
import '../../core/widgets/koma_brand.dart';
import '../../core/widgets/koma_ui.dart';
import 'data/draft_repository.dart';
import 'data/pm_outbox_repository.dart';

class PmSyncStatusNotifier extends Notifier<PmFetchResult?> {
  @override
  PmFetchResult? build() {
    ref.watch(
      authProvider.select(
        (s) => '${s.isAuthenticated}|${s.user?.handle ?? ''}|${s.hasPmCookie}',
      ),
    );
    return null;
  }

  void update(PmFetchResult result) => state = result;
  void reset() => state = null;
}

final pmSyncStatusProvider =
    NotifierProvider<PmSyncStatusNotifier, PmFetchResult?>(
  PmSyncStatusNotifier.new,
);

class ChatConversationsNotifier extends Notifier<List<BgmChatConversation>> {
  Future<PmFetchResult>? _inFlightSync;
  String? _inFlightAuthKey;
  int _epoch = 0;

  @override
  List<BgmChatConversation> build() {
    ref.watch(
      authProvider.select(
        (s) => '${s.isAuthenticated}|${s.user?.handle ?? ''}|${s.hasPmCookie}',
      ),
    );
    _epoch++;
    _inFlightSync = null;
    _inFlightAuthKey = null;
    ref.onDispose(() {
      _epoch++;
      _inFlightSync = null;
      _inFlightAuthKey = null;
    });
    return const <BgmChatConversation>[];
  }

  static BgmUser _mergePeerInfo(BgmUser base, BgmUser incoming) {
    return BgmUser(
      id: incoming.id > 0 ? incoming.id : base.id,
      username: incoming.username.isNotEmpty ? incoming.username : base.username,
      nickname: incoming.nickname.isNotEmpty ? incoming.nickname : base.nickname,
      avatar: incoming.avatar.isNotEmpty ? incoming.avatar : base.avatar,
      sign: incoming.sign.isNotEmpty ? incoming.sign : base.sign,
    );
  }

  static bool _matchesPeer(BgmChatConversation conv, BgmUser peer) {
    if (peer.id > 0 && conv.peer.id == peer.id) return true;
    final a = conv.peer.handle.toLowerCase();
    final b = peer.handle.toLowerCase();
    return a.isNotEmpty && b.isNotEmpty && a == b;
  }

  Future<PmFetchResult> syncFromServer(BangumiApiClient api) {
    final authKey =
        '${api.auth.webCookie ?? ''}|${api.auth.webUserAgent ?? ''}|${api.auth.accessToken ?? ''}';
    if (_inFlightSync != null && _inFlightAuthKey == authKey) {
      return _inFlightSync!;
    }
    _inFlightAuthKey = authKey;
    final future = _doSyncFromServer(api);
    _inFlightSync = future;
    future.whenComplete(() {
      if (identical(_inFlightSync, future)) {
        _inFlightSync = null;
        _inFlightAuthKey = null;
      }
    });
    return future;
  }

  Future<PmFetchResult> _doSyncFromServer(BangumiApiClient api) async {
    final syncEpoch = _epoch;
    if (!api.auth.isAuthenticated &&
        !api.auth.hasPmCookie &&
        !api.auth.hasWebSession) {
      const loginNeeded = PmFetchResult(needsLogin: true);
      if (syncEpoch == _epoch) {
        ref.read(pmSyncStatusProvider.notifier).update(loginNeeded);
      }
      return loginNeeded;
    }
    try {
      final pmResult = (api.auth.hasPmCookie || api.auth.hasWebSession)
          ? await api.fetchWebPmConversationsDetailed()
          : const PmFetchResult(needsLogin: true);
      if (syncEpoch != _epoch) return pmResult;
      ref.read(pmSyncStatusProvider.notifier).update(pmResult);

      final fetchedPms = pmResult.conversations;
      final list = List<BgmChatConversation>.from(state);

      for (final pm in fetchedPms) {
        final idx = list.indexWhere(
          (c) => c.id == pm.id || _matchesPeer(c, pm.peer),
        );
        if (idx < 0) {
          list.add(pm);
        } else {
          final existing = list[idx];
          final resolvedId = pm.id.startsWith('pm_') ? pm.id : existing.id;
          final hasFullLocalHistory = existing.messages.length > 1 ||
              (existing.messages.isNotEmpty &&
                  !existing.messages.first.id.startsWith('preview_'));
          final List<BgmChatMessage> mergedMessages;
          if (hasFullLocalHistory) {
            final existingIds = existing.messages.map((m) => m.id).toSet();
            mergedMessages = [
              ...existing.messages,
              ...pm.messages.where(
                (m) => !m.id.startsWith('preview_') && !existingIds.contains(m.id),
              ),
            ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
          } else {
            mergedMessages = pm.messages;
          }

          final latestUpdatedAt = pm.updatedAt > existing.updatedAt
              ? pm.updatedAt
              : existing.updatedAt;
          final latestMessage = pm.updatedAt >= existing.updatedAt &&
                  pm.lastMessage.isNotEmpty
              ? pm.lastMessage
              : (mergedMessages.isNotEmpty
                  ? mergedMessages.last.text
                  : existing.lastMessage);
          final resolvedUnread = !existing.isSyncedFromPm ||
                  pm.updatedAt > existing.updatedAt
              ? pm.unreadCount
              : (pm.unreadCount < existing.unreadCount
                  ? pm.unreadCount
                  : existing.unreadCount);

          list[idx] = BgmChatConversation(
            id: resolvedId,
            peer: _mergePeerInfo(existing.peer, pm.peer),
            lastMessage: latestMessage,
            updatedAt: latestUpdatedAt,
            unreadCount: resolvedUnread,
            isOnline: existing.isOnline,
            isSyncedFromPm: true,
            messages: mergedMessages,
          );
        }
      }

      // Only enrich peer metadata (avatar/bio/UID) for real existing or
      // user-opened conversations; never inject unchatted friends as fake chats.
      if (api.auth.isAuthenticated && list.isNotEmpty) {
        try {
          final fetchedFriends = await api.getMyFriends(limit: 40);
          if (syncEpoch != _epoch) return pmResult;
          for (final friend in fetchedFriends) {
            final key = friend.handle.toLowerCase();
            if (key.isEmpty) continue;
            final idx = list.indexWhere((c) => _matchesPeer(c, friend));
            if (idx >= 0) {
              final existing = list[idx];
              list[idx] = BgmChatConversation(
                id: existing.id,
                peer: _mergePeerInfo(existing.peer, friend),
                lastMessage: existing.lastMessage,
                updatedAt: existing.updatedAt,
                unreadCount: existing.unreadCount,
                isOnline: existing.isOnline,
                isSyncedFromPm: existing.isSyncedFromPm,
                messages: existing.messages,
              );
            }
          }
        } catch (_) {}
      }

      if (syncEpoch != _epoch) return pmResult;
      list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      state = list;
      return pmResult;
    } catch (e) {
      // Keep existing real conversations intact on temporary network error
      final err = PmFetchResult(error: '同步私信失败：$e');
      if (syncEpoch == _epoch) {
        ref.read(pmSyncStatusProvider.notifier).update(err);
      }
      return err;
    }
  }

  /// Replaces a conversation's message history with real Bangumi PM messages
  /// fetched from `/pm/conversation/{id}.chii` and optionally enriches peer info.
  void replaceMessages(
    String convId,
    List<BgmChatMessage> messages, {
    BgmUser? updatedPeer,
    Set<String>? preserveLocalIds,
  }) {
    var idx = state.indexWhere((c) => c.id == convId);
    if (idx < 0 && updatedPeer != null) {
      idx = state.indexWhere((c) => _matchesPeer(c, updatedPeer));
    }
    if (idx < 0) return;

    final current = state[idx];
    final nextPeer = updatedPeer != null
        ? _mergePeerInfo(current.peer, updatedPeer)
        : current.peer;
    final serverIds = messages.map((m) => m.id).toSet();
    final preservedLocal = current.messages.where((m) {
      if (!m.id.startsWith('msg_') || serverIds.contains(m.id)) return false;
      return preserveLocalIds == null || preserveLocalIds.contains(m.id);
    }).toList();
    final List<BgmChatMessage> nextMessages;
    if (messages.isNotEmpty || preservedLocal.isNotEmpty) {
      nextMessages = [...messages, ...preservedLocal]
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    } else {
      nextMessages = current.messages;
    }
    final lastText = nextMessages.isNotEmpty
        ? (nextMessages.last.text.isNotEmpty
            ? nextMessages.last.text
            : (nextMessages.last.sharedSubject != null
                ? '[条目] ${nextMessages.last.sharedSubject!.displayName}'
                : current.lastMessage))
        : current.lastMessage;
    final lastTime = nextMessages.isNotEmpty
        ? nextMessages.last.createdAt
        : current.updatedAt;

    final updated = List<BgmChatConversation>.from(state);
    updated[idx] = BgmChatConversation(
      id: current.id,
      peer: nextPeer,
      lastMessage: lastText,
      updatedAt: lastTime,
      unreadCount: current.unreadCount,
      isOnline: current.isOnline,
      isSyncedFromPm: true,
      messages: nextMessages,
    );
    state = updated;
  }

  /// Restores persisted outbox entries into the active conversation without duplicating.
  void restoreLocalMessages(
    String convId,
    BgmUser peer,
    List<BgmChatMessage> restored,
  ) {
    if (restored.isEmpty) return;
    var idx = state.indexWhere((c) => c.id == convId);
    if (idx < 0) {
      idx = state.indexWhere((c) => _matchesPeer(c, peer));
    }
    if (idx < 0) return;
    final current = state[idx];
    final existingIds = current.messages.map((m) => m.id).toSet();
    final fresh = restored.where((m) => !existingIds.contains(m.id)).toList();
    if (fresh.isEmpty) return;
    final merged = [...current.messages, ...fresh]
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final updated = List<BgmChatConversation>.from(state);
    updated[idx] = current.copyWith(
      lastMessage: merged.last.text.isNotEmpty
          ? merged.last.text
          : current.lastMessage,
      updatedAt: merged.last.createdAt > current.updatedAt
          ? merged.last.createdAt
          : current.updatedAt,
      messages: merged,
    );
    state = updated;
  }

  BgmChatConversation openOrCreateConversation(
    BgmUser peer, {
    String? conversationId,
  }) {
    var idx = -1;
    if (conversationId != null && conversationId.isNotEmpty) {
      idx = state.indexWhere((c) => c.id == conversationId);
    }
    if (idx < 0) {
      idx = state.indexWhere((c) => _matchesPeer(c, peer));
    }
    if (idx >= 0) {
      final found = state[idx];
      if (found.unreadCount > 0) {
        markRead(found.id);
      }
      return found;
    }
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final created = BgmChatConversation(
      id: (conversationId != null && conversationId.isNotEmpty)
          ? conversationId
          : 'conv_${peer.handle}',
      peer: peer,
      lastMessage: '开始对话吧',
      updatedAt: now,
      unreadCount: 0,
      isOnline: false,
      isSyncedFromPm: false,
      messages: const [],
    );
    state = [created, ...state];
    return created;
  }

  void markRead(String id) {
    final idx = state.indexWhere((c) => c.id == id);
    if (idx < 0 || state[idx].unreadCount == 0) return;
    final updated = List<BgmChatConversation>.from(state);
    updated[idx] = updated[idx].copyWith(unreadCount: 0);
    state = updated;
  }

  BgmChatMessage sendMessage({
    required BgmUser peer,
    required String text,
    String? conversationId,
    String? quoteText,
    BgmSubject? sharedSubject,
    String myUsername = 'me',
  }) {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final msg = BgmChatMessage(
      id: 'msg_${DateTime.now().microsecondsSinceEpoch}',
      senderUsername: myUsername,
      isMe: true,
      text: text,
      createdAt: now,
      quoteText: quoteText,
      sharedSubject: sharedSubject,
      isRead: true,
    );

    final preview = text.isNotEmpty
        ? text
        : sharedSubject != null
            ? '[条目] ${sharedSubject.displayName}'
            : '[消息]';

    var idx = -1;
    if (conversationId != null && conversationId.isNotEmpty) {
      idx = state.indexWhere((c) => c.id == conversationId);
    }
    if (idx < 0) {
      idx = state.indexWhere((c) => _matchesPeer(c, peer));
    }
    final updated = List<BgmChatConversation>.from(state);
    if (idx >= 0) {
      final current = updated.removeAt(idx);
      updated.insert(
        0,
        current.copyWith(
          lastMessage: preview,
          updatedAt: now,
          unreadCount: 0,
          messages: [...current.messages, msg],
        ),
      );
    } else {
      updated.insert(
        0,
        BgmChatConversation(
          id: (conversationId != null && conversationId.isNotEmpty)
              ? conversationId
              : 'conv_${peer.handle}',
          peer: peer,
          lastMessage: preview,
          updatedAt: now,
          unreadCount: 0,
          messages: [msg],
        ),
      );
    }
    state = updated;
    return msg;
  }
}

final chatConversationsProvider =
    NotifierProvider<ChatConversationsNotifier, List<BgmChatConversation>>(
  ChatConversationsNotifier.new,
);

enum _MessageDeliveryState {
  local,
  sending,
  delivered,
  failed,
  ambiguous,
}

class ChatRoomScreen extends ConsumerStatefulWidget {
  final BgmUser peer;
  final String? conversationId;
  final BgmSubject? initialAttachSubject;

  const ChatRoomScreen({
    super.key,
    required this.peer,
    this.conversationId,
    this.initialAttachSubject,
  });

  @override
  ConsumerState<ChatRoomScreen> createState() => _ChatRoomScreenState();
}

class _ChatRoomScreenState extends ConsumerState<ChatRoomScreen> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _inputController = TextEditingController();
  final FocusNode _inputFocus = FocusNode();

  String? _conversationId;
  late BgmUser _peer;
  bool _loadingHistory = false;
  bool _needsChallenge = false;
  bool _needsLogin = false;
  bool _showSmilePicker = false;
  String? _syncErrorHint;

  final Set<String> _sendingIds = <String>{};
  final Set<String> _deliveredIds = <String>{};
  final Set<String> _failedIds = <String>{};
  final Set<String> _ambiguousIds = <String>{};
  final Map<String, String> _failedPayloads = <String, String>{};
  String? _lastFailedMessageId;
  Timer? _draftSaveTimer;
  bool _draftDirty = false;
  late final DraftRepository _draftRepo;
  String _cachedAccountKey = '';
  String _cachedPmDraftKey = '';

  BgmChatMessage? _quotingMessage;
  BgmSubject? _draftSubject;

  String get _pmDraftKey {
    final acc = ref.read(authProvider).accountKey;
    return acc.isEmpty ? '' : DraftRepository.pmReplyKey(acc, _peer.handle);
  }

  @override
  void initState() {
    super.initState();
    _draftRepo = ref.read(draftRepositoryProvider);
    _peer = widget.peer;
    _conversationId = widget.conversationId;
    _draftSubject = widget.initialAttachSubject;
    _cachedAccountKey = ref.read(authProvider).accountKey;
    _cachedPmDraftKey = _pmDraftKey;
    _inputController.addListener(_scheduleDraftSave);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final conv = ref
          .read(chatConversationsProvider.notifier)
          .openOrCreateConversation(_peer, conversationId: _conversationId);
      setState(() {
        _conversationId = conv.id;
        _peer = ChatConversationsNotifier._mergePeerInfo(_peer, conv.peer);
      });
      _cachedAccountKey = ref.read(authProvider).accountKey;
      _cachedPmDraftKey = _pmDraftKey;
      ref.read(chatConversationsProvider.notifier).markRead(conv.id);
      _scrollToBottom(animated: false);
      unawaited(_restoreDraft());
      unawaited(_restoreOutboxEntries());

      final auth = ref.read(authProvider);
      if (conv.isSyncedFromPm || auth.hasPmCookie) {
        _loadPmHistory();
      }
    });
  }

  Future<void> _restoreOutboxEntries() async {
    final acc = ref.read(authProvider).accountKey;
    final rec = _peer.handle;
    if (acc.isEmpty || rec.isEmpty) return;
    try {
      final entries = await ref.read(pmOutboxRepositoryProvider).listForRecipient(
            accountKey: acc,
            recipientKey: rec,
          );
      if (!mounted || entries.isEmpty) return;
      final restoredMsgs = <BgmChatMessage>[];
      final meHandle = ref.read(authProvider).user?.handle ?? 'me';
      for (final entry in entries) {
        restoredMsgs.add(
          BgmChatMessage(
            id: entry.id,
            senderUsername: meHandle,
            isMe: true,
            text: entry.body,
            createdAt: entry.createdAt ~/ 1000,
            isRead: true,
          ),
        );
        _failedPayloads[entry.id] = entry.body;
        if (entry.status == PmOutboxStatus.ambiguous) {
          _ambiguousIds.add(entry.id);
          _failedIds.remove(entry.id);
        } else if (entry.status == PmOutboxStatus.sending) {
          _ambiguousIds.add(entry.id);
        } else {
          _failedIds.add(entry.id);
        }
      }
      final convId = _conversationId ?? 'conv_${_peer.handle}';
      ref
          .read(chatConversationsProvider.notifier)
          .restoreLocalMessages(convId, _peer, restoredMsgs);
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _restoreDraft() async {
    try {
      final key = _pmDraftKey;
      if (key.isEmpty) return;
      final saved = await _draftRepo.load(key);
      if (mounted &&
          saved != null &&
          saved.body.isNotEmpty &&
          _inputController.text.isEmpty) {
        _inputController.text = saved.body;
        _inputController.selection = TextSelection.collapsed(
          offset: saved.body.length,
        );
        _draftDirty = false;
      }
    } catch (_) {}
  }

  void _scheduleDraftSave() {
    _draftDirty = true;
    final acc = ref.read(authProvider).accountKey;
    _cachedAccountKey = acc;
    _cachedPmDraftKey = acc.isEmpty ? '' : DraftRepository.pmReplyKey(acc, _peer.handle);
    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(const Duration(milliseconds: 450), () {
      if (!mounted) return;
      _draftDirty = false;
      if (_cachedAccountKey.isEmpty || _cachedPmDraftKey.isEmpty) return;
      unawaited(
        _draftRepo.save(
          draftKey: _cachedPmDraftKey,
          accountKey: _cachedAccountKey,
          kind: 'pm_reply',
          body: _inputController.text,
        ),
      );
    });
  }

  @override
  void dispose() {
    _draftSaveTimer?.cancel();
    if (_draftDirty &&
        _cachedAccountKey.isNotEmpty &&
        _cachedPmDraftKey.isNotEmpty) {
      unawaited(
        _draftRepo.save(
          draftKey: _cachedPmDraftKey,
          accountKey: _cachedAccountKey,
          kind: 'pm_reply',
          body: _inputController.text,
        ),
      );
    }
    _inputController.removeListener(_scheduleDraftSave);
    _scrollController.dispose();
    _inputController.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  Future<void> _loadPmHistory({bool allowDiscoverySync = false}) async {
    final auth = ref.read(authProvider);
    if (!auth.hasPmCookie && !auth.hasWebSession) {
      if (mounted) {
        setState(() {
          _needsLogin = true;
          _needsChallenge = false;
        });
      }
      return;
    }
    if (_loadingHistory) return;

    final api = ref.read(bangumiApiProvider);
    var convId = _conversationId;

    setState(() {
      _loadingHistory = true;
      _syncErrorHint = null;
    });
    try {
      // If we don't have a real `pm_` ID yet and we have PM cookie, try discovering it
      if ((convId == null || !convId.startsWith('pm_')) &&
          (allowDiscoverySync || auth.hasPmCookie)) {
        final syncRes = await ref
            .read(chatConversationsProvider.notifier)
            .syncFromServer(api);
        if (!mounted) return;
        if (syncRes.needsChallenge) {
          setState(() {
            _needsChallenge = true;
            _needsLogin = false;
          });
          return;
        }
        if (syncRes.needsLogin) {
          setState(() {
            _needsLogin = true;
            _needsChallenge = false;
          });
          return;
        }
        if (syncRes.error != null && syncRes.error!.isNotEmpty) {
          setState(() => _syncErrorHint = syncRes.error);
        }
        final list = ref.read(chatConversationsProvider);
        for (final item in list) {
          if (item.id.startsWith('pm_') &&
              ChatConversationsNotifier._matchesPeer(item, _peer)) {
            convId = item.id;
            _conversationId = item.id;
            break;
          }
        }
      }

      if (convId != null && convId.startsWith('pm_')) {
        final result = await api.fetchPmConversationMessages(convId);
        if (!mounted) return;
        if (result.needsChallenge) {
          setState(() {
            _needsChallenge = true;
            _needsLogin = false;
          });
          return;
        }
        if (result.needsLogin) {
          setState(() {
            _needsLogin = true;
            _needsChallenge = false;
          });
          return;
        }
        setState(() {
          _needsChallenge = false;
          _needsLogin = false;
          _syncErrorHint = null;
        });
        if (result.messages.isNotEmpty || result.peer != null) {
          final preserveIds = <String>{
            ..._sendingIds,
            ..._failedIds,
            ..._ambiguousIds,
          };
          ref.read(chatConversationsProvider.notifier).replaceMessages(
                convId,
                result.messages,
                updatedPeer: result.peer,
                preserveLocalIds: preserveIds,
              );
          if (result.peer != null) {
            setState(() {
              _peer = ChatConversationsNotifier._mergePeerInfo(
                _peer,
                result.peer!,
              );
            });
          }
          if (result.messages.isNotEmpty) {
            _scrollToBottom(animated: true);
          }
        }
      } else {
        setState(() {
          _needsChallenge = false;
          _needsLogin = !auth.hasPmCookie;
        });
      }
    } catch (_) {
      // Keep current messages intact if fetch fails temporarily
    } finally {
      if (mounted) setState(() => _loadingHistory = false);
    }
  }

  void _scrollToBottom({bool animated = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final target = _scrollController.position.maxScrollExtent;
      if (animated) {
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        );
      } else {
        _scrollController.jumpTo(target);
      }
    });
  }

  Future<void> _sendCurrentMessage({BgmSubject? immediateSubject}) async {
    final text = immediateSubject != null ? '' : _inputController.text.trim();
    final subject = immediateSubject ?? _draftSubject;
    if (text.isEmpty && subject == null) return;

    HapticFeedback.lightImpact();

    final auth = ref.read(authProvider);
    final quote = immediateSubject != null ? null : _quotingMessage;
    final quotePreview = quote == null
        ? null
        : (quote.text.isNotEmpty
            ? quote.text
            : (quote.sharedSubject != null
                ? '[条目] ${quote.sharedSubject!.displayName}'
                : null));

    final msg = ref.read(chatConversationsProvider.notifier).sendMessage(
          peer: _peer,
          conversationId: _conversationId,
          text: text,
          quoteText: quotePreview,
          sharedSubject: subject,
          myUsername: auth.user?.handle ?? 'me',
        );

    if (immediateSubject == null) {
      _draftSaveTimer?.cancel();
      _draftDirty = false;
      _inputController.clear();
      setState(() {
        _quotingMessage = null;
        _draftSubject = null;
        _showSmilePicker = false;
      });
    }
    _scrollToBottom();

    if (auth.hasPmCookie) {
      final pmBody = StringBuffer();
      if (quotePreview != null && quotePreview.isNotEmpty) {
        pmBody.writeln('> $quotePreview');
      }
      if (text.isNotEmpty) pmBody.writeln(text);
      if (subject != null) {
        pmBody.writeln(
          'https://bgm.tv/subject/${subject.id} (${subject.displayName})',
        );
      }
      final body = pmBody.toString().trim();
      if (body.isEmpty) return;
      await _deliverPmPayload(msg.id, body);
    }
  }

  Future<void> _deliverPmPayload(String msgId, String body) async {
    final auth = ref.read(authProvider);
    final api = ref.read(bangumiApiProvider);
    final outbox = ref.read(pmOutboxRepositoryProvider);
    final acc = auth.accountKey;

    setState(() {
      _sendingIds.add(msgId);
      _failedIds.remove(msgId);
      _ambiguousIds.remove(msgId);
      _failedPayloads[msgId] = body;
    });

    // Atomically persist send command + clear reply draft before hitting network.
    if (acc.isNotEmpty) {
      try {
        await outbox.enqueueAndClearDraft(
          id: msgId,
          accountKey: acc,
          recipientKey: _peer.handle,
          recipientName: _peer.nickname.isNotEmpty ? _peer.nickname : _peer.handle,
          threadId: _conversationId ?? '',
          body: body,
          draftKeyToClear: _pmDraftKey,
        );
        await outbox.markSending(msgId);
      } catch (_) {}
    }

    final result = await api.sendWebPm(
      peer: _peer,
      message: body,
      conversationId: _conversationId,
    );
    if (!mounted) return;

    final isAmbiguous = !result.ok &&
        !result.needsChallenge &&
        !result.needsLogin &&
        (result.isAmbiguous ||
            (result.statusCode != null && result.statusCode! >= 500));

    if (acc.isNotEmpty) {
      try {
        if (result.ok) {
          await outbox.markDelivered(msgId);
        } else if (isAmbiguous) {
          await outbox.markAmbiguous(
            msgId,
            result.error ?? '网络异常，结果待确认',
          );
        } else {
          await outbox.markFailed(msgId, result.error ?? '发送失败');
        }
      } catch (_) {}
    }

    setState(() {
      _sendingIds.remove(msgId);
      if (result.ok) {
        _deliveredIds.add(msgId);
        _ambiguousIds.remove(msgId);
        _failedIds.remove(msgId);
        _failedPayloads.remove(msgId);
        _needsChallenge = false;
        _needsLogin = false;
        if (_lastFailedMessageId == msgId) _lastFailedMessageId = null;
      } else if (isAmbiguous) {
        _ambiguousIds.add(msgId);
        _failedIds.remove(msgId);
        if (_lastFailedMessageId == msgId) _lastFailedMessageId = null;
      } else {
        _failedIds.add(msgId);
        _lastFailedMessageId = msgId;
        if (result.needsChallenge) {
          _needsChallenge = true;
          _needsLogin = false;
        } else if (result.needsLogin) {
          _needsLogin = true;
          _needsChallenge = false;
        }
      }
    });

    if (!mounted) return;
    if (!result.ok) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              isAmbiguous
                  ? '发送结果待确认（为防重复发送未自动重试），请先刷新会话核对'
                  : (result.error ?? 'Bangumi 私信发送失败，请稍后重试'),
            ),
            action: result.needsChallenge
                ? SnackBarAction(
                    label: '去验证',
                    onPressed: _runPmChallengeVerify,
                  )
                : result.needsLogin
                    ? SnackBarAction(
                        label: '去网页登录',
                        onPressed: _runPmWebLogin,
                      )
                    : isAmbiguous
                        ? SnackBarAction(
                            label: '刷新核对',
                            onPressed: () =>
                                _loadPmHistory(allowDiscoverySync: true),
                          )
                        : SnackBarAction(
                            label: '重试',
                            onPressed: () => _retryFailedMessage(msgId),
                          ),
          ),
        );
    }
  }

  Future<void> _retryFailedMessage(String msgId) async {
    if (_ambiguousIds.contains(msgId)) {
      await _loadPmHistory(allowDiscoverySync: true);
      return;
    }
    final payload = _failedPayloads[msgId];
    if (payload == null || payload.isEmpty) return;
    if (_sendingIds.contains(msgId)) return;
    HapticFeedback.lightImpact();
    await _deliverPmPayload(msgId, payload);
  }

  void _insertSmileToken(String token) {
    final value = _inputController.value;
    final text = value.text;
    final sel = value.selection;
    final start = sel.isValid && sel.start >= 0 ? sel.start : text.length;
    final end = sel.isValid && sel.end >= 0 ? sel.end : text.length;
    final updated = text.replaceRange(start, end, token);
    final nextOffset = start + token.length;
    _inputController.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: nextOffset),
    );
    setState(() {});
  }

  void _openAttachSubjectSheet() {
    HapticFeedback.lightImpact();
    _inputFocus.unfocus();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _AttachSubjectSheet(
        onPickSubject: (subject) {
          Navigator.of(ctx).pop();
          _sendCurrentMessage(immediateSubject: subject);
        },
      ),
    );
  }

  void _showMessageActions(BgmChatMessage msg) {
    HapticFeedback.mediumImpact();
    final c = KomaColors.of(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        margin: const EdgeInsets.fromLTRB(14, 0, 14, 18),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: c.border, width: 0.7),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(Icons.reply_rounded, color: c.accentDeep, size: 20),
                title: Text(
                  '引用回复',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: c.ink,
                  ),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  setState(() => _quotingMessage = msg);
                  _inputFocus.requestFocus();
                },
              ),
              if (msg.text.isNotEmpty) ...[
                Divider(height: 0.6, color: c.border),
                ListTile(
                  leading: Icon(Icons.copy_rounded, color: c.inkSecondary, size: 19),
                  title: Text(
                    '复制文字',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w500,
                      color: c.ink,
                    ),
                  ),
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: msg.text));
                    Navigator.of(ctx).pop();
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(
                        const SnackBar(
                          content: Text('已复制消息'),
                          duration: Duration(milliseconds: 1400),
                        ),
                      );
                  },
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String _formatDividerTime(int unixSec) {
    if (unixSec <= 0) return '刚刚';
    final dt = DateTime.fromMillisecondsSinceEpoch(unixSec * 1000);
    final now = DateTime.now();
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final today = DateTime(now.year, now.month, now.day);
    final msgDay = DateTime(dt.year, dt.month, dt.day);
    final diffDays = today.difference(msgDay).inDays;
    if (diffDays == 0) return '今天 $hh:$mm';
    if (diffDays == 1) return '昨天 $hh:$mm';
    final mo = dt.month.toString().padLeft(2, '0');
    final da = dt.day.toString().padLeft(2, '0');
    return '$mo-$da $hh:$mm';
  }

  static String _formatClockTime(int unixSec) {
    if (unixSec <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(unixSec * 1000);
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  _MessageDeliveryState _deliveryStateFor(BgmChatMessage msg) {
    if (!msg.isMe) return _MessageDeliveryState.local;
    if (_sendingIds.contains(msg.id)) return _MessageDeliveryState.sending;
    if (_ambiguousIds.contains(msg.id)) return _MessageDeliveryState.ambiguous;
    if (_failedIds.contains(msg.id)) return _MessageDeliveryState.failed;
    if (_deliveredIds.contains(msg.id)) return _MessageDeliveryState.delivered;
    return _MessageDeliveryState.local;
  }

  Future<void> _runPmChallengeVerify() async {
    HapticFeedback.lightImpact();
    final ok = await KomaNav.toWebVerify(
      context,
      initialUrl: 'https://bgm.tv/pm',
      title: '私信网页安全验证',
    );
    if (!mounted || !ok) return;
    setState(() {
      _needsChallenge = false;
      _needsLogin = false;
    });
    await _loadPmHistory(allowDiscoverySync: true);
    if (!mounted) return;
    final failedId = _lastFailedMessageId;
    if (failedId != null && _failedPayloads.containsKey(failedId)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('安全验证已通过！点击即可重发未送达的消息'),
            action: SnackBarAction(
              label: '一键重发',
              onPressed: () => _retryFailedMessage(failedId),
            ),
          ),
        );
    }
  }

  Future<void> _runPmWebLogin() async {
    HapticFeedback.lightImpact();
    final ok = await KomaNav.toWebVerify(
      context,
      initialUrl: 'https://bgm.tv/login',
      title: '登录主站解锁私信',
    );
    if (!mounted || !ok) return;
    setState(() {
      _needsLogin = false;
      _needsChallenge = false;
    });
    await _loadPmHistory(allowDiscoverySync: true);
    if (!mounted) return;
    final failedId = _lastFailedMessageId;
    if (failedId != null && _failedPayloads.containsKey(failedId)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: const Text('主站网页登录成功！点击即可重发未送达的消息'),
            action: SnackBarAction(
              label: '一键重发',
              onPressed: () => _retryFailedMessage(failedId),
            ),
          ),
        );
    }
  }

  Widget _maybeBlur(
    KomaColors c, {
    required Widget child,
    double baseSigma = 20,
  }) {
    final style = c.surfaceStyle;
    if (style == KomaSurfaceStyle.solid || style.blurSigma < 0.5) {
      return child;
    }
    final sigma =
        (baseSigma * (style.blurSigma / 22.0)).clamp(0.0, style.blurSigma);
    if (sigma < 0.5) return child;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: child,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final auth = ref.watch(authProvider);
    final conversations = ref.watch(chatConversationsProvider);

    final conv = conversations.firstWhere(
      (item) =>
          (_conversationId != null && item.id == _conversationId) ||
          ChatConversationsNotifier._matchesPeer(item, _peer),
      orElse: () => BgmChatConversation(
        id: _conversationId ?? 'conv_${_peer.handle}',
        peer: _peer,
        lastMessage: '',
        updatedAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      ),
    );

    final displayPeer = ChatConversationsNotifier._mergePeerInfo(_peer, conv.peer);
    final messages = conv.messages;
    final hasPmSession = auth.hasPmCookie;
    final isSynced = conv.isSyncedFromPm || hasPmSession;

    return Scaffold(
      backgroundColor: c.bg,
      body: Column(
        children: [
          _buildFrostedHeader(c, conv, displayPeer, isSynced, hasPmSession),

          // Sleek whisper-thin PM history loading indicator
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: _loadingHistory
                ? LinearProgressIndicator(
                    key: const ValueKey('pm_history_loading'),
                    minHeight: 2,
                    color: c.accent,
                    backgroundColor: c.accentSoft,
                  )
                : const SizedBox.shrink(key: ValueKey('pm_history_idle')),
          ),

          // Frosted recovery strip right below the header for challenge / login / sync states
          if (_needsChallenge)
            _buildChallengeRecoveryBanner(c)
          else if (!hasPmSession || _needsLogin)
            _buildLoginRecoveryBanner(c, expiredSession: hasPmSession && _needsLogin)
          else if (_syncErrorHint != null && _syncErrorHint!.isNotEmpty)
            Container(
              padding: const EdgeInsets.fromLTRB(14, 7, 10, 7),
              decoration: BoxDecoration(
                color: c.amberSoft,
                border: Border(
                  bottom: BorderSide(
                    color: c.amber.withValues(alpha: 0.35),
                    width: 0.7,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Icon(Icons.sync_problem_rounded, size: 15, color: c.amber),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _syncErrorHint!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.4, color: c.ink),
                    ),
                  ),
                  KomaTagPill(
                    label: '重试',
                    color: c.amber,
                    compact: true,
                    onTap: () => _loadPmHistory(allowDiscoverySync: true),
                  ),
                ],
              ),
            ),

          Expanded(
            child: GestureDetector(
              onTap: () {
                _inputFocus.unfocus();
                if (_showSmilePicker) {
                  setState(() => _showSmilePicker = false);
                }
              },
              behavior: HitTestBehavior.translucent,
              child: RefreshIndicator(
                color: c.accent,
                backgroundColor: c.surface,
                onRefresh: () => _loadPmHistory(allowDiscoverySync: true),
                child: messages.isEmpty
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics(),
                        ),
                        children: [
                          SizedBox(
                            height: MediaQuery.of(context).size.height * 0.56,
                            child: _buildEmptyChatState(c, displayPeer),
                          ),
                        ],
                      )
                    : ListView.builder(
                        controller: _scrollController,
                        physics: const AlwaysScrollableScrollPhysics(
                          parent: BouncingScrollPhysics(),
                        ),
                        padding: const EdgeInsets.fromLTRB(14, 14, 14, 18),
                        itemCount: messages.length,
                        itemBuilder: (context, index) {
                          final msg = messages[index];
                          final prev = index > 0 ? messages[index - 1] : null;
                          final showDivider = prev == null ||
                              (msg.createdAt - prev.createdAt).abs() > 300;
                          final sameSenderAsPrev = prev != null &&
                              !showDivider &&
                              prev.isMe == msg.isMe;

                          return Column(
                            children: [
                              if (showDivider)
                                Padding(
                                  padding: EdgeInsets.only(
                                    top: index == 0 ? 4 : 16,
                                    bottom: 12,
                                  ),
                                  child: Text(
                                    _formatDividerTime(msg.createdAt),
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                      color: c.inkMuted,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              Padding(
                                padding: EdgeInsets.only(
                                  top: sameSenderAsPrev ? 4 : 10,
                                ),
                                child: TweenAnimationBuilder<double>(
                                  key: ValueKey('bubble_${msg.id}'),
                                  tween: Tween<double>(begin: 0.0, end: 1.0),
                                  duration: const Duration(milliseconds: 180),
                                  curve: Curves.easeOutCubic,
                                  builder: (context, t, child) {
                                    final slideX =
                                        (msg.isMe ? 12.0 : -12.0) * (1.0 - t);
                                    final slideY = 8.0 * (1.0 - t);
                                    return Opacity(
                                      opacity: t.clamp(0.0, 1.0),
                                      child: Transform.translate(
                                        offset: Offset(slideX, slideY),
                                        child: Transform.scale(
                                          scale: 0.96 + 0.04 * t,
                                          alignment: msg.isMe
                                              ? Alignment.bottomRight
                                              : Alignment.bottomLeft,
                                          child: child,
                                        ),
                                      ),
                                    );
                                  },
                                  child: _ChatMessageBubble(
                                    message: msg,
                                    clockLabel: _formatClockTime(msg.createdAt),
                                    deliveryState: _deliveryStateFor(msg),
                                    onLongPress: () => _showMessageActions(msg),
                                    onRetry: (!_ambiguousIds.contains(msg.id) &&
                                            _failedPayloads.containsKey(msg.id))
                                        ? () => _retryFailedMessage(msg.id)
                                        : null,
                                    onReconcile: _ambiguousIds.contains(msg.id)
                                        ? () => _loadPmHistory(
                                              allowDiscoverySync: true,
                                            )
                                        : null,
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
              ),
            ),
          ),
          _buildMinimalistComposer(c),
        ],
      ),
    );
  }

  Widget _buildChallengeRecoveryBanner(KomaColors c) {
    final bg = c.surfaceStyle == KomaSurfaceStyle.solid
        ? Color.lerp(c.surface, c.amber, c.isDark ? 0.14 : 0.10)!
        : Color.lerp(c.glassFill, c.amber, c.isDark ? 0.15 : 0.11)!;
    return _maybeBlur(
      c,
      baseSigma: 16,
      child: KomaPressScale(
        scaleDown: 0.99,
        onTap: _runPmChallengeVerify,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 8, 12, 8),
          decoration: BoxDecoration(
            color: bg,
            border: Border(
              bottom: BorderSide(
                color: c.amber.withValues(alpha: 0.35),
                width: 0.7,
              ),
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.verified_user_outlined,
                size: 15.5,
                color: c.amber,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Bangumi 私信触发了网页安全核验 · 点此一键通过',
                  style: TextStyle(
                    fontSize: 11.6,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                    color: c.ink,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              KomaTagPill(
                label: '去验证',
                color: c.amber,
                filled: true,
                compact: true,
                onTap: _runPmChallengeVerify,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLoginRecoveryBanner(
    KomaColors c, {
    required bool expiredSession,
  }) {
    final bg = c.surfaceStyle == KomaSurfaceStyle.solid
        ? c.surface
        : c.glassFill;
    return _maybeBlur(
      c,
      baseSigma: 16,
      child: KomaPressScale(
        scaleDown: 0.99,
        onTap: _runPmWebLogin,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 8, 12, 8),
          decoration: BoxDecoration(
            color: bg,
            border: Border(bottom: BorderSide(color: c.border, width: 0.65)),
          ),
          child: Row(
            children: [
              Icon(
                Icons.mark_chat_unread_outlined,
                size: 15,
                color: c.accentDeep,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  expiredSession
                      ? 'Bangumi 主站网页登录已失效 · 重新登录后即可继续收发私信'
                      : '未绑定 bgm.tv 主站网页会话 · 登录后即可收发真实私信',
                  style: TextStyle(
                    fontSize: 11.4,
                    height: 1.35,
                    color: c.inkSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              KomaTagPill(
                label: '去网页登录',
                color: c.accent,
                filled: true,
                compact: true,
                onTap: _runPmWebLogin,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFrostedHeader(
    KomaColors c,
    BgmChatConversation conv,
    BgmUser displayPeer,
    bool isSynced,
    bool hasPmSession,
  ) {
    final subtitleText = _loadingHistory
        ? '同步私信记录中...'
        : _needsChallenge
            ? '需要完成一次网页安全核验'
            : (!hasPmSession || _needsLogin)
                ? '等待主站网页登录'
                : (isSynced ? 'Bangumi 主站私信已连接' : 'Bangumi 班友');
    final subtitleColor = _loadingHistory
        ? c.accentDeep
        : _needsChallenge
            ? c.amber
            : (!hasPmSession || _needsLogin)
                ? c.inkMuted
                : c.mint;

    final headerFill =
        c.surfaceStyle == KomaSurfaceStyle.solid ? c.surface : c.glassFill;

    return _maybeBlur(
      c,
      baseSigma: 22,
      child: Container(
        decoration: BoxDecoration(
          color: headerFill,
          border: Border(bottom: BorderSide(color: c.border, width: 0.6)),
        ),
        child: SafeArea(
          bottom: false,
          child: SizedBox(
            height: 54,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  KomaPressScale(
                    onTap: () => Navigator.of(context).pop(),
                    haptic: true,
                    child: Container(
                      width: 36,
                      height: 36,
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.arrow_back_ios_new_rounded,
                        size: 19,
                        color: c.ink,
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  Expanded(
                    child: KomaPressScale(
                      onTap: () => KomaNav.toUser(
                        context,
                        displayPeer.handle,
                        initialUser: displayPeer,
                      ),
                      scaleDown: 0.98,
                      child: Row(
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              KomaAvatar(
                                url: displayPeer.avatar,
                                name: displayPeer.nickname,
                                size: 34,
                              ),
                              if (conv.isOnline)
                                Positioned(
                                  right: -1,
                                  bottom: -1,
                                  child: Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      color: c.mint,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: c.surface,
                                        width: 1.8,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  displayPeer.nickname.isNotEmpty
                                      ? displayPeer.nickname
                                      : displayPeer.handle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: c.ink,
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  subtitleText,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500,
                                    color: subtitleColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  KomaPressScale(
                    onTap: () => KomaNav.toUser(
                      context,
                      displayPeer.handle,
                      initialUser: displayPeer,
                    ),
                    haptic: true,
                    child: Container(
                      width: 34,
                      height: 34,
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.person_outline_rounded,
                        size: 20,
                        color: c.inkSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyChatState(KomaColors c, BgmUser displayPeer) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            KomaAvatar(
              url: displayPeer.avatar,
              name: displayPeer.nickname,
              size: 56,
              showBorder: true,
            ),
            const SizedBox(height: 12),
            Text(
              displayPeer.nickname.isNotEmpty
                  ? displayPeer.nickname
                  : displayPeer.handle,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 5),
            Text(
              displayPeer.sign.isNotEmpty
                  ? displayPeer.sign
                  : '发条消息，或轻触左下角分享一部正在追的番剧',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMinimalistComposer(KomaColors c) {
    final canSend =
        _inputController.text.trim().isNotEmpty || _draftSubject != null;
    final composerFill =
        c.surfaceStyle == KomaSurfaceStyle.solid ? c.surface : c.glassFill;
    final animMs = (200 * c.motionLevel.scale).round().clamp(50, 220);

    return _maybeBlur(
      c,
      baseSigma: 20,
      child: Container(
        decoration: BoxDecoration(
          color: composerFill,
          border: Border(top: BorderSide(color: c.border, width: 0.6)),
        ),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 9),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedSize(
                duration: Duration(milliseconds: animMs),
                curve: Curves.easeOutCubic,
                child: _showSmilePicker
                    ? Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: BangumiSmilePickerBar(
                          onPick: _insertSmileToken,
                          height: 40,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
              if (_quotingMessage != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 7),
                  padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
                  decoration: BoxDecoration(
                    color: c.surfaceSubtle,
                    borderRadius: BorderRadius.circular(11),
                    border: Border(
                      left: BorderSide(color: c.accent, width: 2.5),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _quotingMessage!.text.isNotEmpty
                              ? _quotingMessage!.text
                              : '[条目] ${_quotingMessage!.sharedSubject?.displayName ?? ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: c.inkSecondary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      GestureDetector(
                        onTap: () => setState(() => _quotingMessage = null),
                        child: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: c.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              if (_draftSubject != null)
                Container(
                  margin: const EdgeInsets.only(bottom: 7),
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
                  decoration: BoxDecoration(
                    color: c.surfaceSubtle,
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: c.border, width: 0.65),
                  ),
                  child: Row(
                    children: [
                      BlurUpNetworkImage(
                        url: _draftSubject!.images.thumb,
                        width: 28,
                        height: 38,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '附带条目卡片',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                                color: c.accentDeep,
                              ),
                            ),
                            Text(
                              _draftSubject!.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: c.ink,
                              ),
                            ),
                          ],
                        ),
                      ),
                      GestureDetector(
                        onTap: () => setState(() => _draftSubject = null),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(
                            Icons.close_rounded,
                            size: 16,
                            color: c.inkMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  KomaPressScale(
                    onTap: _openAttachSubjectSheet,
                    scaleDown: 0.9,
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: c.surfaceSubtle,
                        shape: BoxShape.circle,
                        border: Border.all(color: c.border, width: 0.7),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.add_rounded,
                        size: 21,
                        color: c.inkSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Container(
                      constraints: const BoxConstraints(maxHeight: 100),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: c.surfaceSubtle,
                        borderRadius: BorderRadius.circular(21),
                        border: Border.all(color: c.border, width: 0.7),
                      ),
                      child: TextField(
                        controller: _inputController,
                        focusNode: _inputFocus,
                        minLines: 1,
                        maxLines: 4,
                        onChanged: (_) => setState(() {}),
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _sendCurrentMessage(),
                        style: TextStyle(
                          fontSize: 14.5,
                          height: 1.38,
                          color: c.ink,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: false,
                          hintText: '发消息...',
                          hintStyle: TextStyle(
                            fontSize: 14,
                            color: c.inkMuted,
                          ),
                          border: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding:
                              const EdgeInsets.symmetric(vertical: 8.5),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  KomaPressScale(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _showSmilePicker = !_showSmilePicker);
                    },
                    scaleDown: 0.9,
                    child: AnimatedContainer(
                      duration: Duration(milliseconds: animMs),
                      curve: Curves.easeOutCubic,
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: _showSmilePicker
                            ? c.accentSoft
                            : c.surfaceSubtle,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _showSmilePicker
                              ? c.accent.withValues(alpha: 0.45)
                              : c.border,
                          width: 0.7,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.sentiment_satisfied_alt_rounded,
                        size: 19.5,
                        color: _showSmilePicker
                            ? c.accentDeep
                            : c.inkSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 7),
                  KomaPressScale(
                    onTap: canSend ? () => _sendCurrentMessage() : null,
                    scaleDown: 0.88,
                    child: AnimatedContainer(
                      duration: Duration(milliseconds: animMs),
                      curve: Curves.easeOutCubic,
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: canSend ? c.accent : c.surfaceSubtle,
                        shape: BoxShape.circle,
                        border: canSend
                            ? null
                            : Border.all(color: c.border, width: 0.7),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.arrow_upward_rounded,
                        size: 19,
                        color: canSend ? Colors.white : c.inkMuted,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChatMessageBubble extends StatelessWidget {
  final BgmChatMessage message;
  final String clockLabel;
  final _MessageDeliveryState deliveryState;
  final VoidCallback onLongPress;
  final VoidCallback? onRetry;
  final VoidCallback? onReconcile;

  const _ChatMessageBubble({
    required this.message,
    required this.clockLabel,
    required this.deliveryState,
    required this.onLongPress,
    this.onRetry,
    this.onReconcile,
  });

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final isMe = message.isMe;
    final maxWidth = MediaQuery.of(context).size.width * 0.76;

    // Soft warm Bangumi Sakura blush for sent messages; crisp surface for received
    final bubbleColor = isMe
        ? (c.isDark
            ? c.accent.withValues(alpha: 0.24)
            : Color.lerp(c.surface, c.accent, 0.14)!)
        : c.surface;
    final bubbleBorder = isMe
        ? c.accent.withValues(alpha: c.isDark ? 0.34 : 0.26)
        : c.border;

    final radius = isMe
        ? const BorderRadius.only(
            topLeft: Radius.circular(18),
            topRight: Radius.circular(18),
            bottomLeft: Radius.circular(18),
            bottomRight: Radius.circular(4),
          )
        : const BorderRadius.only(
            topLeft: Radius.circular(18),
            topRight: Radius.circular(18),
            bottomLeft: Radius.circular(4),
            bottomRight: Radius.circular(18),
          );

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: onLongPress,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: Container(
            padding: const EdgeInsets.fromLTRB(13, 9, 13, 7),
            decoration: BoxDecoration(
              color: bubbleColor,
              borderRadius: radius,
              border: Border.all(color: bubbleBorder, width: 0.7),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (message.quoteText != null &&
                    message.quoteText!.isNotEmpty) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 7),
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                    decoration: BoxDecoration(
                      color: (isMe ? c.accent : c.ink)
                          .withValues(alpha: c.isDark ? 0.14 : 0.06),
                      borderRadius: BorderRadius.circular(8),
                      border: Border(
                        left: BorderSide(color: c.accent, width: 2.2),
                      ),
                    ),
                    child: Text(
                      message.quoteText!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.35,
                        color: c.inkSecondary,
                      ),
                    ),
                  ),
                ],
                if (message.sharedSubject != null) ...[
                  _BubbleSubjectCard(subject: message.sharedSubject!),
                  if (message.text.isNotEmpty) const SizedBox(height: 8),
                ],
                if (message.text.isNotEmpty)
                  BBCodeText(
                    message.text,
                    style: TextStyle(
                      fontSize: 14.5,
                      height: 1.46,
                      color: c.ink,
                    ),
                  ),
                const SizedBox(height: 3),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      clockLabel,
                      style: TextStyle(
                        fontSize: 10,
                        color: c.inkMuted,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (isMe) ...[
                      const SizedBox(width: 4),
                      if (deliveryState == _MessageDeliveryState.sending) ...[
                        SizedBox(
                          width: 10,
                          height: 10,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.4,
                            color: c.inkMuted,
                          ),
                        ),
                        const SizedBox(width: 3),
                        Text(
                          '发送中',
                          style: TextStyle(fontSize: 9.5, color: c.inkMuted),
                        ),
                      ] else if (deliveryState ==
                          _MessageDeliveryState.delivered) ...[
                        Icon(
                          Icons.done_all_rounded,
                          size: 12.5,
                          color: c.mint,
                        ),
                        const SizedBox(width: 2.5),
                        Text(
                          '已送达 Bangumi 私信',
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w600,
                            color: c.mint,
                          ),
                        ),
                      ] else if (deliveryState ==
                          _MessageDeliveryState.ambiguous) ...[
                        GestureDetector(
                          onTap: onReconcile,
                          behavior: HitTestBehavior.opaque,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.help_outline_rounded,
                                size: 12,
                                color: c.amber,
                              ),
                              const SizedBox(width: 2),
                              Text(
                                '待确认 · 点此刷新',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.amber,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else if (deliveryState ==
                          _MessageDeliveryState.failed) ...[
                        GestureDetector(
                          onTap: onRetry,
                          behavior: HitTestBehavior.opaque,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.error_outline_rounded,
                                size: 12,
                                color: c.danger,
                              ),
                              const SizedBox(width: 2),
                              Text(
                                onRetry != null ? '未送达 · 点此重试' : '未送达',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w600,
                                  color: c.danger,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else
                        Icon(
                          Icons.done_all_rounded,
                          size: 13,
                          color: message.isRead ? c.accentDeep : c.inkMuted,
                        ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BubbleSubjectCard extends StatelessWidget {
  final BgmSubject subject;
  const _BubbleSubjectCard({required this.subject});

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    return KomaPressScale(
      onTap: () => KomaNav.toSubject(context, subject),
      haptic: true,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 236),
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(13),
            border: Border.all(color: c.border, width: 0.7),
          ),
          child: Row(
            children: [
              BlurUpNetworkImage(
                url: subject.images.card,
                width: 44,
                height: 62,
                borderRadius: BorderRadius.circular(8),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      subject.displayName,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                        color: c.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${subject.subjectType.label}${subject.airdate.isNotEmpty ? ' · ${subject.airdate}' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: c.inkMuted),
                    ),
                    const SizedBox(height: 5),
                    KomaScoreBadge(
                      score: subject.rating.score,
                      rank: subject.rating.rank,
                      compact: true,
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: 16,
                color: c.inkMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AttachSubjectSheet extends ConsumerStatefulWidget {
  final ValueChanged<BgmSubject> onPickSubject;

  const _AttachSubjectSheet({required this.onPickSubject});

  @override
  ConsumerState<_AttachSubjectSheet> createState() =>
      _AttachSubjectSheetState();
}

class _AttachSubjectSheetState extends ConsumerState<_AttachSubjectSheet> {
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _debounce;
  List<BgmSubject> _results = [];
  bool _isLoading = true;
  bool _isSearching = false;

  @override
  void initState() {
    super.initState();
    _loadTrending();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadTrending() async {
    setState(() {
      _isLoading = true;
      _isSearching = false;
    });
    try {
      final api = ref.read(bangumiApiProvider);
      final list = await api.getTrendingSubjects(type: 2, limit: 14);
      if (!mounted) return;
      setState(() {
        _results = list;
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _onQueryChanged(String raw) {
    _debounce?.cancel();
    final q = raw.trim();
    if (q.isEmpty) {
      _loadTrending();
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 360), () async {
      if (!mounted) return;
      setState(() {
        _isLoading = true;
        _isSearching = true;
      });
      try {
        final api = ref.read(bangumiApiProvider);
        final res = await api.searchSubjects(keyword: q, limit: 14);
        if (!mounted) return;
        setState(() {
          _results = res.items;
          _isLoading = false;
        });
      } catch (_) {
        if (mounted) setState(() => _isLoading = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = KomaColors.of(context);
    final h = MediaQuery.of(context).size.height * 0.72;

    return Container(
      height: h,
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border: Border(top: BorderSide(color: c.border, width: 0.7)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: c.border,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 10),
              child: Row(
                children: [
                  Text(
                    '发送 Bangumi 条目卡片',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const Spacer(),
                  Text(
                    _isSearching ? '搜索结果' : '热门趋势',
                    style: TextStyle(fontSize: 11.5, color: c.inkMuted),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: c.surfaceSubtle,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: c.border, width: 0.7),
                ),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 17, color: c.inkMuted),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: _onQueryChanged,
                        style: TextStyle(fontSize: 13.5, color: c.ink),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: false,
                          hintText: '搜索动画、书籍、游戏或音乐...',
                          hintStyle: TextStyle(fontSize: 13, color: c.inkMuted),
                          border: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                        ),
                      ),
                    ),
                    if (_searchCtrl.text.isNotEmpty)
                      GestureDetector(
                        onTap: () {
                          _searchCtrl.clear();
                          _loadTrending();
                        },
                        child: Icon(
                          Icons.cancel_rounded,
                          size: 16,
                          color: c.inkMuted,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: _isLoading
                  ? const MochiLoadingWidget(size: 72, label: '正在检索条目...')
                  : _results.isEmpty
                      ? Center(
                          child: Text(
                            '未找到相关条目，换个关键词试试',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        )
                      : ListView.separated(
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
                          itemCount: _results.length,
                          separatorBuilder: (_, _) => Divider(
                            height: 0.6,
                            thickness: 0.6,
                            indent: 58,
                            color: c.border,
                          ),
                          itemBuilder: (context, index) {
                            final subject = _results[index];
                            return InkWell(
                              onTap: () => widget.onPickSubject(subject),
                              borderRadius: BorderRadius.circular(12),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(vertical: 9),
                                child: Row(
                                  children: [
                                    BlurUpNetworkImage(
                                      url: subject.images.card,
                                      width: 44,
                                      height: 60,
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            subject.displayName,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700,
                                              color: c.ink,
                                            ),
                                          ),
                                          if (subject.subtitleName.isNotEmpty) ...[
                                            const SizedBox(height: 2),
                                            Text(
                                              subject.subtitleName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: c.inkMuted,
                                              ),
                                            ),
                                          ],
                                          const SizedBox(height: 5),
                                          KomaScoreBadge(
                                            score: subject.rating.score,
                                            total: subject.rating.total,
                                            compact: true,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    KomaTagPill(
                                      label: '发送',
                                      color: c.accent,
                                      compact: true,
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
