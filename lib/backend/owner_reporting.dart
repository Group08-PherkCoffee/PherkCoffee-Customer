part of 'api.dart';

Never _invalidReportField(String field, String message) {
  throw ApiException(
    400,
    'VALIDATION_ERROR',
    message,
    fields: {field: message},
  );
}

class _ReportPeriod {
  _ReportPeriod(Map<String, String> query) {
    final start = query['startDate'];
    final end = query['endDate'];
    if (start == null && end == null) return;
    final first = _date('startDate', start);
    final last = _date('endDate', end);
    if (first.isAfter(last)) {
      _invalidReportField(
        'endDate',
        'End date must be on or after start date.',
      );
    }
    startDay = first;
    endDay = last;
    bounds = [
      utcTimestamp(first.subtract(phnomPenhOffset)),
      utcTimestamp(last.add(const Duration(days: 1)).subtract(phnomPenhOffset)),
    ];
  }

  List<String> bounds = const [];
  DateTime? startDay;
  DateTime? endDay;

  String where(String timestamp) =>
      bounds.isEmpty ? '' : ' AND $timestamp >= ? AND $timestamp < ?';

  static DateTime _date(String field, String? value) {
    final date = value == null ? null : DateTime.tryParse('${value}T00:00:00Z');
    if (date == null ||
        date.year < 1000 ||
        date.year > 9998 ||
        date.toIso8601String().substring(0, 10) != value) {
      _invalidReportField(field, 'Provide both dates in YYYY-MM-DD format.');
    }
    return date;
  }
}

extension _OwnerReporting on _LoyaltyRequest {
  Future<Response> _dashboard(int cafeId, Map<String, String> query) async {
    final period = _ReportPeriod(query);
    final members = (await db.select(
      'SELECT COUNT(*) AS members FROM memberships WHERE cafe_id=?',
      [cafeId],
    )).single;
    final purchases = (await db.select(
      '''
      SELECT COUNT(*) AS count, COALESCE(SUM(amount_cents),0) AS cents,
             COALESCE(SUM(awarded_points),0) AS points
      FROM purchases WHERE cafe_id=?${period.where('created_at')}
      ''',
      [cafeId, ...period.bounds],
    )).single;
    final redemptions = (await db.select(
      '''
      SELECT COUNT(*) AS count, COALESCE(SUM(points_spent),0) AS points
      FROM redemptions WHERE cafe_id=?${period.where('confirmed_at')}
      ''',
      [cafeId, ...period.bounds],
    )).single;
    final recent =
        [
          ...await _reportRows(cafeId, period, purchases: true, limit: 10),
          ...await _reportRows(cafeId, period, purchases: false, limit: 10),
        ]..sort((a, b) {
          final date = (b['occurred_at'] as String).compareTo(
            a['occurred_at'] as String,
          );
          if (date != 0) return date;
          final type = (a['kind'] as String).compareTo(b['kind'] as String);
          return type != 0 ? type : (b['id'] as int).compareTo(a['id'] as int);
        });
    return _json(200, {
      'metrics': {
        'totalMembers': _wholeNumber(members['members']),
        'recordedPurchases': _wholeNumber(purchases['count']),
        'totalPurchaseCents': _wholeNumber(purchases['cents']),
        'totalPointsIssued': _wholeNumber(purchases['points']),
        'confirmedRedemptions': _wholeNumber(redemptions['count']),
        'totalPointsRedeemed': _wholeNumber(redemptions['points']),
      },
      'timeSeries': await _dashboardTimeSeries(cafeId, period),
      'recentActivity': [
        for (final row in recent.take(10))
          {
            'type': row['kind'],
            'transactionId': row['id'],
            'description': row['description'],
            'delta': row['delta'],
            'memberId': row['public_member_id'],
            'createdAt': row['occurred_at'],
            if (row['kind'] == 'purchase') 'amountCents': row['amount_cents'],
          },
      ],
    });
  }

  Future<List<Map<String, Object>>> _dashboardTimeSeries(
    int cafeId,
    _ReportPeriod period,
  ) async {
    final purchases = await _dailyTransactions(cafeId, period, purchases: true);
    final redemptions = await _dailyTransactions(
      cafeId,
      period,
      purchases: false,
    );
    final dates = {...purchases.keys, ...redemptions.keys}.toList()..sort();
    if (period.startDay == null && dates.isEmpty) return [];
    final first = period.startDay ?? dates.first;
    final last = period.endDay ?? dates.last;
    final days = last.difference(first).inDays + 1;
    // Keep long reports readable and cap the response at 60 buckets.
    final bucketDays = (days + 59) ~/ 60;
    final count = (days + bucketDays - 1) ~/ bucketDays;
    final totals = List.generate(count, (_) => [0, 0, 0]);
    for (final date in dates) {
      final bucket = totals[date.difference(first).inDays ~/ bucketDays];
      bucket[0] += purchases[date]?.cents ?? 0;
      bucket[1] += purchases[date]?.points ?? 0;
      bucket[2] += redemptions[date]?.points ?? 0;
    }
    return [
      for (var index = 0; index < count; index++)
        {
          'startDate': _reportDay(
            first.add(Duration(days: index * bucketDays)),
          ),
          'endDate': _reportDay(
            index == count - 1
                ? last
                : first.add(Duration(days: (index + 1) * bucketDays - 1)),
          ),
          'purchaseCents': totals[index][0],
          'pointsIssued': totals[index][1],
          'pointsRedeemed': totals[index][2],
        },
    ];
  }

  String _reportDay(DateTime date) => date.toIso8601String().substring(0, 10);

  Future<Map<DateTime, ({int cents, int points})>> _dailyTransactions(
    int cafeId,
    _ReportPeriod period, {
    required bool purchases,
  }) async {
    final timestamp = purchases ? 'created_at' : 'confirmed_at';
    final table = purchases ? 'purchases' : 'redemptions';
    final cents = purchases ? 'SUM(amount_cents)' : '0';
    final points = purchases ? 'awarded_points' : 'points_spent';
    // At 17:00 UTC the Phnom Penh calendar advances to the next day.
    // Grouping UTC dates in two parts works with both database adapters.
    final rows = await db.select(
      '''
      SELECT SUBSTR($timestamp, 1, 10) AS utc_day,
             CASE WHEN SUBSTR($timestamp, 12, 2) >= '17' THEN 1 ELSE 0 END AS next_day,
             $cents AS cents, SUM($points) AS points
      FROM $table WHERE cafe_id=?${period.where(timestamp)}
      GROUP BY utc_day, next_day
      ''',
      [cafeId, ...period.bounds],
    );
    final result = <DateTime, ({int cents, int points})>{};
    for (final row in rows) {
      final date = DateTime.parse('${row['utc_day']}T00:00:00Z')
          .add(Duration(days: _wholeNumber(row['next_day'])));
      final previous = result[date];
      result[date] = (
        cents: (previous?.cents ?? 0) + _wholeNumber(row['cents']),
        points: (previous?.points ?? 0) + _wholeNumber(row['points']),
      );
    }
    return result;
  }

  Future<Response> _transactionRecords(
    int cafeId,
    Map<String, String> query, {
    required bool purchases,
  }) async {
    final period = _ReportPeriod(query);
    final limit = int.tryParse(query['limit'] ?? '25', radix: 10);
    if (limit == null || limit < 1 || limit > 100) {
      _invalidReportField(
        'limit',
        'Page size must be an integer from 1 to 100.',
      );
    }
    (String, int)? after;
    if (query['cursor'] case final cursor?) {
      final parts = cursor.split(',');
      final date = parts.length == 2 ? DateTime.tryParse(parts.first) : null;
      final id = parts.length == 2 ? int.tryParse(parts.last, radix: 10) : null;
      if (date == null ||
          id == null ||
          id < 1 ||
          utcTimestamp(date) != parts.first) {
        _invalidReportField('cursor', 'The transaction cursor is invalid.');
      }
      after = (parts.first, id);
    }
    final rows = await _reportRows(
      cafeId,
      period,
      purchases: purchases,
      limit: limit + 1,
      after: after,
    );
    final page = rows.take(limit).toList();
    return _json(200, {
      'records': [
        for (final row in page)
          {
            'id': row['id'],
            'memberId': row['public_member_id'],
            'staffAccountId': row['cashier_account_id'],
            'staffName': row['staff_name'],
            if (purchases) ...{
              'receiptReference': row['receipt_reference'],
              'amountCents': row['amount_cents'],
              'awardedPoints': row['delta'],
              'pointsPerDollar': row['rate_snapshot'],
              'roundingMode': row['rounding_snapshot'],
              'createdAt': row['occurred_at'],
            } else ...{
              'rewardId': row['reward_id'],
              'rewardName': row['description'],
              'pointsSpent': -(row['delta'] as int),
              'confirmedAt': row['occurred_at'],
            },
          },
      ],
      'nextCursor': rows.length > limit
          ? '${page.last['occurred_at']},${page.last['id']}'
          : null,
    });
  }

  Future<List<Row>> _reportRows(
    int cafeId,
    _ReportPeriod period, {
    required bool purchases,
    required int limit,
    (String, int)? after,
  }) {
    final table = purchases ? 'purchases' : 'redemptions';
    final timestamp = purchases ? 't.created_at' : 't.confirmed_at';
    final fields = purchases
        ? """'purchase' AS kind, 'Counter purchase' AS description,
             t.awarded_points AS delta, t.amount_cents, t.receipt_reference,
             t.rate_snapshot, t.rounding_snapshot"""
        : """'redemption' AS kind, t.reward_name_snapshot AS description,
             -t.points_spent AS delta, t.reward_id""";
    return db.select(
      '''
      SELECT t.id, $timestamp AS occurred_at, t.cashier_account_id,
             a.display_name AS staff_name, m.public_member_id, $fields
      FROM $table t
      JOIN memberships m ON m.id=t.membership_id AND m.cafe_id=t.cafe_id
      JOIN accounts a ON a.id=t.cashier_account_id
      WHERE t.cafe_id=?${period.where(timestamp)}
      ${after == null ? '' : 'AND ($timestamp < ? OR ($timestamp = ? AND t.id < ?))'}
      ORDER BY $timestamp DESC, t.id DESC LIMIT ?
      ''',
      [
        cafeId,
        ...period.bounds,
        if (after != null) ...[after.$1, after.$1, after.$2],
        limit,
      ],
    );
  }

  Future<Response> _subscription(int cafeId, {required bool activate}) async {
    final now = _clock().toUtc();
    final rows = await db.select(
      'SELECT started_at, renews_at FROM cafe_subscriptions WHERE cafe_id=?',
      [cafeId],
    );
    Row? record = rows.firstOrNull;
    // The request already holds the same café row lock as other café writes.
    if (record == null && activate) {
      record = {
        'started_at': utcTimestamp(now),
        'renews_at': utcTimestamp(demoSubscriptionEnd(now)),
      };
      await db.execute(
        '''
        INSERT INTO cafe_subscriptions(cafe_id, started_at, renews_at) VALUES (?,?,?)
        ''',
        [cafeId, record['started_at'], record['renews_at']],
      );
    }
    final renewsAt = record?['renews_at'] as String?;
    final startedAt = record?['started_at'] as String?;
    final status = startedAt == null || DateTime.parse(startedAt).isAfter(now)
        ? 'NOT_ACTIVATED'
        : DateTime.parse(renewsAt!).isAfter(now)
        ? 'ACTIVE'
        : 'EXPIRED';
    return _json(200, {
      'subscription': {
        'planName': 'Monthly café plan',
        'monthlyPriceCents': 1499,
        'currency': 'USD',
        'simulated': true,
        'status': status,
        'startedAt': startedAt,
        'renewsAt': renewsAt,
      },
    });
  }
}
