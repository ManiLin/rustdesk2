import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common/widgets/peers_view.dart';
import 'package:flutter_hbb/desktop/widgets/motrix_address_book.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('book tiles fit without stretching or changing height', () {
    for (final (width, columns) in [
      (320.0, 1),
      (400.0, 2),
      (660.0, 3),
      (910.0, 4),
      (1024.0, 4),
      (1140.0, 5)
    ]) {
      final grid = motrixAddressBookGrid(width: width, scale: 1);
      expect(grid.columns, columns);
      expect(grid.height, 42);
      expect(grid.width, lessThanOrEqualTo(220));
      expect(grid.gap, 10);
      expect(grid.columns * grid.width + grid.gap * (grid.columns - 1),
          lessThanOrEqualTo(width));
    }
    final scaled = motrixAddressBookGrid(width: 720, scale: 1.5);
    expect(scaled.height, 63);
    expect(scaled.columns, 2);
  });

  test('book search combines a tag with an alias and respects grouped IDs', () {
    final peer = Peer.fromJson({
      'id': '576143264',
      'alias': 'Касса 02',
      'hostname': 'POS-21-02',
      'tags': ['Южный'],
      'note': 'Запасная'
    });
    bool matches(String input) =>
        PeerQuery(input, inAddressBook: true).matches(peer);
    expect(matches('южный КАССА 02'), isTrue);
    expect(matches('Северный касса'), isFalse);
    expect(matches('576 143 264'), isTrue);
    expect(matches('576 264 143'), isFalse);
    expect(matches('запасная'), isFalse);
    expect(PeerQuery('южный').matches(peer), isFalse);
  });

  Widget frame(Widget child, {double width = 720}) => MaterialApp(
        home: Scaffold(
            body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(width: width, child: child))),
      );

  testWidgets(
      'tabs select by raw name and fall back when long names do not fit',
      (t) async {
    String? selected;
    Widget tabs({bool locked = false}) => MotrixBookTabs(
          books: const [
            (name: 'personal', label: 'Личная', count: 12, personal: true),
            (name: 'staff', label: 'Сотрудники', count: null, personal: false),
          ],
          current: 'personal',
          onSelect: locked ? null : (value) => selected = value,
          compact: (_) => const Text('Выбор книги'),
        );
    await t.pumpWidget(frame(tabs()));
    expect(find.text('12'), findsOneWidget);
    expect(find.text('0'), findsNothing);
    await t.tap(find.text('Сотрудники'));
    expect(selected, 'staff');
    selected = null;
    await t.pumpWidget(frame(tabs(locked: true)));
    await t.tap(find.text('Сотрудники'));
    expect(selected, isNull);
    await t.pumpWidget(frame(tabs(), width: 150));
    expect(find.text('Выбор книги'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('tags fit, keep the selected label and allow resetting all',
      (t) async {
    String? selected = 'Южный';
    final tags = MotrixBookTags(
      tags: const ['Кассы', 'Офис', 'Северный', 'Центральный', 'Южный'],
      selected: const {'Южный'},
      allLabel: 'Все',
      moreLabel: 'Ещё',
      collapseLabel: 'Свернуть',
      label: (tag) => tag,
      color: (_) => Colors.blue,
      onSelect: (tag) => selected = tag,
    );
    await t.pumpWidget(frame(tags, width: 310));
    expect(find.text('Южный'), findsOneWidget);
    expect(find.text('Центральный'), findsNothing);
    await t.tap(find.textContaining('Ещё'));
    await t.pump();
    expect(find.text('Центральный'), findsOneWidget);
    await t.tap(find.text('Все'));
    expect(selected, isNull);
    expect(t.takeException(), isNull);
  });

  testWidgets('Ctrl+F, separate queries, Escape and external filter reset',
      (t) async {
    final queries = ['', ''];
    Widget search(int index) => MotrixBookSearch(
          key: ValueKey(index),
          query: queries[index],
          hint: 'Поиск',
          closeLabel: 'Закрыть',
          onChanged: (value) => queries[index] = value,
        );
    await t.pumpWidget(frame(search(0), width: 162));
    await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyF);
    await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await t.pumpAndSettle();
    expect(t.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
        isTrue);
    await t.enterText(find.byType(TextField), 'касса 02');
    await t.pumpWidget(frame(search(1)));
    expect(find.byType(TextField), findsNothing);
    await t.tap(find.byIcon(Icons.search_rounded));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Склад');
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(queries, ['касса 02', '']);
    await t.pumpWidget(frame(search(0)));
    expect(find.text('касса 02'), findsOneWidget);
    queries[0] = '';
    await t.pumpWidget(frame(search(0)));
    expect(find.byType(TextField), findsNothing);
  });
}
