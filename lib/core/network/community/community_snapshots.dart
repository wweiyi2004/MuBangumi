import '../../../models/community_models.dart';
import '../../storage/community_cache.dart';

class CommunitySnapshots {
  CommunitySnapshots({
    required CommunityCache cache,
    required this._readIdentity,
    required this._readUsername,
    required this._isAuthenticated,
  }) : _persistentCache = cache;

  final CommunityCache _persistentCache;
  final int Function() _readIdentity;
  final String? Function() _readUsername;
  final bool Function() _isAuthenticated;

  final _cacheOwners = <String>{};
  String _cachePrefix(String owner) =>
      'community-v2:${Uri.encodeComponent(owner.toLowerCase())}:';
  String _snapshotKey(String key) =>
      '${_cachePrefix(_readUsername() ?? 'public')}$key';
  Future<Map<String, dynamic>?> read(String key) async {
    if (_isAuthenticated() && _readUsername() == null) return null;
    final revision = _readIdentity();
    final value = await _persistentCache.readJson(_snapshotKey(key));
    return revision == _readIdentity() ? value : null;
  }

  Future<void> write(
    String key,
    Map<String, dynamic> value, {
    required int identity,
    bool accountScoped = false,
  }) async {
    if (identity != _readIdentity()) return;
    if (_isAuthenticated() && _readUsername() == null) return;
    final scoped = _snapshotKey(key);
    await _persistentCache.writeJson(
      scoped,
      value,
      accountScoped: accountScoped,
    );
    if (identity != _readIdentity()) await _persistentCache.remove(scoped);
  }

  Future<void> removeTimeline() async {
    final keys = [
      for (final mode in CommunityTimelineMode.values)
        _snapshotKey('timeline:${mode.name}'),
    ];
    for (final key in keys) {
      await _persistentCache.remove(key);
    }
  }

  void rememberOwner(String owner) => _cacheOwners.add(owner);

  Future<void> removePrefix(String key) => _persistentCache.removePrefix(
    '${_cachePrefix(_readUsername() ?? 'public')}$key',
  );

  Future<void> clearAccountData({required void Function() afterClear}) async {
    for (final owner in _cacheOwners) {
      await _persistentCache.removePrefix(_cachePrefix(owner));
    }
    _cacheOwners.clear();
    await _persistentCache.clearAccountData();
    afterClear();
  }
}
