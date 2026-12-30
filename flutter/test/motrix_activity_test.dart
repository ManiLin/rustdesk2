import 'package:flutter_hbb/common/connection_history.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Local connection history', () {
    final today = DateTime(2026, 12, 30, 11);

    test('restores several logins, and filters the latest peer by period', () {
      final history = ConnectionHistory('');
      history.record('first', DateTime(2026, 12, 29, 23, 59));
      expect(history.last(today, todayOnly: true), isNull);
      expect(history.last(today, todayOnly: false)?.id, 'first');
      history.record('second', DateTime(2026, 12, 30, 8));
      history.record('third', today);

      final restored = ConnectionHistory(history.encode());
      expect(restored.days(today), {'2026-12-29': 1, '2026-12-30': 2});
      expect(restored.last(today, todayOnly: true), (id: 'third', time: today));
    });

    test('last 365 calendar days expire even without a new login', () {
      final history = ConnectionHistory('');
      final firstDay = DateTime(today.year, today.month, today.day - 364);
      history.record('old', DateTime(today.year, today.month, today.day - 365));
      history.record('included', firstDay);
      expect(history.days(today), {ConnectionHistory.dayKey(firstDay): 1});
      final tomorrow = DateTime(2026, 12, 31);
      expect(history.days(tomorrow), isEmpty);
      expect(history.last(tomorrow, todayOnly: false), isNull);
    });

    test('bad local data does not prevent subsequent recording', () {
      for (final raw in ['{', 'null', '{"days":{"2026-12-30":"invalid"}}']) {
        final history = ConnectionHistory(raw);
        history.record('test', today);
        expect(history.days(today), {'2026-12-30': 1});
      }
    });
  });

  group('Device search', () {
    final peer = Peer.fromJson({
      'id': '123456789',
      'alias': 'Касса Север 17',
      'hostname': 'Office-PC',
      'username': 'Operator',
      'note': 'Бухгалтерия',
    });

    test('accepts raw, displayed and pasted numeric IDs', () {
      for (final text in [
        '123456789',
        '123 456 789',
        ' 123 456 ',
        '456\u00a0789'
      ]) {
        expect(PeerQuery(text).matches(peer), isTrue, reason: text);
      }
      expect(PeerQuery('123 459').matches(peer), isFalse);
    });

    test('preserves spaces in names and respects note visibility', () {
      for (final text in ['касса север', 'OFFICE', 'operator']) {
        expect(PeerQuery(text).matches(peer), isTrue, reason: text);
      }
      expect(PeerQuery('кассасевер').matches(peer), isFalse);
      expect(PeerQuery('бух').matches(peer), isFalse);
      expect(PeerQuery('бух', includeNote: true).matches(peer), isTrue);
    });
  });
}
