import '../../../models/community_models.dart';
import 'community_account.dart';
import 'community_requests.dart';
import 'community_snapshots.dart';

class CommunityMonoCollections {
  CommunityMonoCollections({
    required this._account,
    required this._requests,
    required this._snapshots,
  });

  final CommunityAccount _account;
  final CommunityRequests _requests;
  final CommunitySnapshots _snapshots;

  String _monoArea(CommunityTimelineTargetKind kind) => switch (kind) {
    CommunityTimelineTargetKind.character => 'characters',
    CommunityTimelineTargetKind.person => 'persons',
    _ => throw const FormatException('不是人物或角色'),
  };

  Future<CommunityMonoCollection> loadMonoCollection(
    CommunityTimelineTargetKind kind,
    int id, {
    bool refresh = false,
  }) async {
    _account.requireAuthentication();
    if (id <= 0) throw const FormatException('编号无效');
    final json = await _requests.getJson(
      '/${_monoArea(kind)}/$id',
      refresh: refresh,
    );
    return CommunityMonoCollection(
      collected: (json['collectedAt'] as num? ?? 0) > 0,
      count: (json['collects'] as num? ?? 0).toInt(),
    );
  }

  Future<void> setMonoCollection(
    CommunityTimelineTargetKind kind,
    int id, {
    required bool collected,
  }) async {
    if (id <= 0) throw const FormatException('编号无效');
    await _requests.nativeWrite(
      collected ? 'PUT' : 'DELETE',
      '/collections/${_monoArea(kind)}/$id',
    );
    _requests.clearJson();
    await _snapshots.removeTimeline();
  }
}
