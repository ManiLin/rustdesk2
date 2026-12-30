import 'dart:convert';

/// Successful logins only. Keep today's local calendar date and the previous 364.
class ConnectionHistory {
  final Map<String, int> _days = {};
  ({String id, DateTime time})? _last;

  ConnectionHistory(String encoded) {
    if (encoded.isEmpty) return;
    final Object? data;
    try {
      data = jsonDecode(encoded);
    } on FormatException {
      return;
    }
    if (data is! Map) return;
    final days = data['days'];
    if (days is Map<String, dynamic>) {
      for (final entry in days.entries) {
        final count = entry.value;
        if (count is int && count > 0) _days[entry.key] = count;
      }
    }
    final last = data['last'];
    if (last case {'id': String id, 'ts': int ts}
        when id.isNotEmpty && ts >= 0 && ts <= 8640000000000000) {
      _last = (id: id, time: DateTime.fromMillisecondsSinceEpoch(ts));
    }
  }

  static String dayKey(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

  static String _oldest(DateTime now) =>
      dayKey(DateTime(now.year, now.month, now.day - 364));

  Map<String, int> days(DateTime now) {
    final oldest = _oldest(now);
    final today = dayKey(now);
    return Map.of(_days)
      ..removeWhere(
          (key, _) => key.compareTo(oldest) < 0 || key.compareTo(today) > 0);
  }

  ({String id, DateTime time})? last(DateTime now, {required bool todayOnly}) {
    final last = _last;
    if (last == null || last.time.isAfter(now)) return null;
    final first = todayOnly ? dayKey(now) : _oldest(now);
    return dayKey(last.time).compareTo(first) >= 0 ? last : null;
  }

  void record(String id, DateTime now) {
    final today = dayKey(now);
    final oldest = _oldest(now);
    _days.removeWhere((key, _) => key.compareTo(oldest) < 0);
    _days[today] = (_days[today] ?? 0) + 1;
    _last = (id: id, time: now);
  }

  String encode() => jsonEncode({
        'days': _days,
        if (_last case final last?)
          'last': {'id': last.id, 'ts': last.time.millisecondsSinceEpoch},
      });
}
