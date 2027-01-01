import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common/widgets/peers_view.dart';
import 'package:flutter_hbb/desktop/widgets/motrix_address_book.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('short device names keep the compact layout', () {
    final devices = [
      Peer.fromJson({'id': '123', 'alias': 'Касса 01'})
    ];
    for (final (width, columns) in [
      (320.0, 1),
      (400.0, 2),
      (660.0, 3),
      (910.0, 4),
      (1024.0, 4),
      (1140.0, 5)
    ]) {
      final grid = motrixTileLayout(width: width, scale: 1, source: devices);
      expect(grid.columns, columns);
      expect(grid.minHeight, 42);
      expect(grid.width, lessThanOrEqualTo(220));
      expect(grid.gap, 10);
      expect(grid.columns * grid.width + grid.gap * (grid.columns - 1),
          lessThanOrEqualTo(width));
    }
    final scaled = motrixTileLayout(width: 720, scale: 1.5, source: devices);
    expect(scaled.minHeight, 63);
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

  const fill = Color(0xFFE7E8EF);
  const books = [
    (name: 'personal', label: 'Личная', count: 12),
    (name: 'staff', label: 'Сотрудники', count: null),
  ];

  testWidgets('book segments use raw names and respect fixed selection',
      (t) async {
    String? selected;
    Widget tabs({bool locked = false}) => MotrixBookTabs(
          books: books,
          fillColor: fill,
          current: 'personal',
          onSelect: locked ? null : (value) => selected = value,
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
  });

  testWidgets('narrow strip hides counts before it starts scrolling',
      (t) async {
    const tabs = MotrixBookTabs(
      books: books,
      fillColor: fill,
      current: 'personal',
      onSelect: null,
    );
    await t.pumpWidget(frame(tabs));
    final fullWidth = t.getSize(find.byType(SingleChildScrollView)).width + 8;
    await t.pumpWidget(frame(tabs, width: fullWidth - 10));
    await t.pumpAndSettle();
    expect(find.text('12'), findsNothing);
    expect(find.byTooltip('Личная · 12'), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    expect(find.text('Сотрудники').hitTestable(), findsOneWidget);
  });

  testWidgets('arrows and mouse wheel scroll book names without selecting',
      (t) async {
    String? selected;
    final tabs = MotrixBookTabs(
      books: books,
      fillColor: fill,
      current: 'personal',
      onSelect: (name) => selected = name,
    );
    await t.pumpWidget(frame(tabs));
    await t.pumpWidget(frame(tabs, width: 150));
    await t.pumpAndSettle();
    final strip = find.byType(SingleChildScrollView);
    final staff = find.text('Сотрудники');
    expect(t.getSize(strip).width, 150 - 8 - 2 * 28);
    expect(t.getSize(find.byType(MotrixBookTabs)).height, 36);
    expect(staff.hitTestable(), findsNothing);
    await t.tap(find.byIcon(Icons.chevron_right));
    await t.pumpAndSettle();
    expect(staff.hitTestable(), findsOneWidget);
    await t.tap(find.byIcon(Icons.chevron_left));
    await t.pumpAndSettle();
    expect(staff.hitTestable(), findsNothing);
    await t.sendEventToBinding(PointerScrollEvent(
        position: t.getCenter(strip), scrollDelta: const Offset(0, 120)));
    await t.pumpAndSettle();
    expect(staff.hitTestable(), findsOneWidget);
    expect(selected, isNull);
    await t.tap(staff);
    expect(selected, 'staff');
  });

  testWidgets('selected book stays visible after resize and external changes',
      (t) async {
    Widget tabs(String current) => MotrixBookTabs(
          books: const [
            ...books,
            (name: 'warehouse', label: 'Склад и логистика', count: 101),
          ],
          fillColor: fill,
          current: current,
          onSelect: (_) {},
        );
    await t.pumpWidget(frame(tabs('warehouse')));
    await t.pumpAndSettle();
    await t.pumpWidget(frame(tabs('warehouse'), width: 200));
    await t.pumpAndSettle();
    expect(find.text('Склад и логистика').hitTestable(), findsOneWidget);
    expect(find.text('Личная').hitTestable(), findsNothing);
    await t.pumpWidget(frame(tabs('personal'), width: 200));
    await t.pumpAndSettle();
    expect(find.text('Личная').hitTestable(), findsOneWidget);
    expect(find.text('Склад и логистика').hitTestable(), findsNothing);
    await t.pumpWidget(frame(tabs('warehouse'), width: 200));
    await t.pumpAndSettle();
    expect(find.text('Склад и логистика').hitTestable(), findsOneWidget);
  });

  testWidgets('tags fit, keep the selected label and allow resetting all',
      (t) async {
    String? selected = 'Южный';
    final tags = MotrixBookTags(
      fillColor: fill,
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

  testWidgets(
      'book toolbar exposes four actions and keeps narrow search usable',
      (t) async {
    final events = <String>[];
    BookAction action(String label) =>
        (label: label, onPressed: () => events.add(label));
    Widget toolbar({bool writable = true, bool refreshing = false}) {
      return frame(
        MotrixBookToolbar(
          fillColor: fill,
          search: MotrixBookSearch(
            query: '',
            hint: 'Поиск в книге',
            closeLabel: 'Закрыть',
            onChanged: events.add,
          ),
          refresh: action('Обновить'),
          refreshing: refreshing,
          addId: writable ? action('Добавить ID') : null,
          addTag: writable ? action('Добавить ключевое слово') : null,
        ),
        width: 210,
      );
    }

    await t.pumpWidget(toolbar());
    expect(t.widgetList<Icon>(find.byType(Icon)).map((icon) => icon.icon), [
      Icons.search_rounded,
      Icons.refresh_rounded,
      Icons.add_to_queue_rounded,
      Icons.new_label_outlined,
    ]);
    await t.tap(find.byTooltip('Поиск в книге (Ctrl+F)'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Касса');
    for (final label in [
      'Обновить',
      'Добавить ID',
      'Добавить ключевое слово'
    ]) {
      await t.tap(find.byTooltip(label));
    }
    expect(events,
        ['Касса', 'Обновить', 'Добавить ID', 'Добавить ключевое слово']);
    expect(t.takeException(), isNull);

    await t.pumpWidget(toolbar(writable: false, refreshing: true));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await t.tap(find.byType(CircularProgressIndicator));
    expect(events, hasLength(4));
    await t.pumpWidget(toolbar(writable: false));
    expect(find.byType(IconButton), findsNWidgets(2));
    expect(find.byIcon(Icons.search_rounded), findsOneWidget);
    expect(find.byIcon(Icons.refresh_rounded), findsOneWidget);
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
