part of 'api.dart';

const _activePeriod = 'cs.started_at <= ? AND cs.renews_at > ?';
const _cafeUnavailable = ApiException(
  409,
  'CAFE_UNAVAILABLE',
  'This café is temporarily unavailable for loyalty activity.',
);

extension _CafeAvailability on _LoyaltyRequest {
  Future<bool> _isCafeAvailable(int cafeId) async {
    final now = utcTimestamp(_clock());
    final rows = await db.select(
      'SELECT 1 FROM cafe_subscriptions cs WHERE cs.cafe_id=? AND $_activePeriod',
      [cafeId, now, now],
    );
    return rows.isNotEmpty;
  }

  Future<void> _requireCafeAvailable(int cafeId) async {
    if (!await _isCafeAvailable(cafeId)) throw _cafeUnavailable;
  }
}
