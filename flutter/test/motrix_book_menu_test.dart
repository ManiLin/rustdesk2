import 'package:flutter/material.dart';
import 'package:flutter_hbb/desktop/widgets/motrix_book_menu.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget frame(List<BookMenuItem> Function() items,
          {IconData icon = Icons.more_vert, bool enabled = true}) =>
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: MotrixBookMenuButton(
              tooltip: 'Ещё',
              fillColor: Colors.white,
              icon: icon,
              enabled: enabled,
              items: items,
            ),
          ),
        ),
      );

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.tap(target);
    await t.pumpAndSettle();
  }

  testWidgets('one aligned menu opens both pages in place at the right edge',
      (t) async {
    final actions = <String>[];
    BookMenuItem choice(String label, bool checked) =>
        BookMenuItem(Icons.computer_rounded, label,
            checked: checked, onTap: () => actions.add(label));
    await t.pumpWidget(frame(() => [
          BookMenuItem(Icons.sort_rounded, 'Сортировка',
              options: [choice('ID', true), choice('Статус', false)]),
          BookMenuItem(Icons.view_list_rounded, 'Вид карточек', options: [
            choice('Большие значки', false),
            choice('Маленькие значки', true),
            choice('Список', false),
          ]),
          BookMenuItem(Icons.checklist_rounded, 'Выбрать устройства',
              onTap: () => actions.add('Выбор')),
        ]));
    await tap(t, find.byIcon(Icons.more_vert));
    final sort = t.getTopLeft(find.text('Сортировка'));
    final view = t.getTopLeft(find.text('Вид карточек'));
    final select = t.getTopLeft(find.text('Выбрать устройства'));
    expect(view.dx, sort.dx);
    expect(select.dx, sort.dx);
    expect(view.dy - sort.dy, select.dy - view.dy);
    expect(t.getTopRight(find.byIcon(Icons.chevron_right_rounded).first).dx,
        lessThan(800));
    await tap(t, find.text('Сортировка'));
    expect(find.text('Вид карточек'), findsNothing);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(t.getTopLeft(find.text('Сортировка')).dx, sort.dx);
    await tap(t, find.byIcon(Icons.arrow_back_rounded));
    expect(actions, isEmpty);
    await tap(t, find.text('Вид карточек'));
    expect(find.text('Сортировка'), findsNothing);
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tap(t, find.text('Большие значки'));
    expect(actions, ['Большие значки']);
    expect(find.text('Вид карточек'), findsNothing);
    expect(find.text('Большие значки'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('small menu scrolls and honors fixed settings', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(240, 180);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    var synced = false;
    await t.pumpWidget(frame(() => [
          const BookMenuItem(Icons.view_list_rounded, 'Вид карточек'),
          const BookMenuItem(Icons.filter_alt_outlined, 'Фильтр по пересечению',
              checked: true),
          for (var i = 0; i < 6; i++)
            BookMenuItem(Icons.dns_outlined, 'Сервер $i', onTap: () {}),
          BookMenuItem(Icons.sync_rounded, 'Синхронизация сеансов',
              checked: synced,
              dividerBefore: true,
              onTap: () => synced = !synced),
        ]));
    await tap(t, find.byIcon(Icons.more_vert));
    await tap(t, find.text('Вид карточек'));
    await tap(t, find.text('Фильтр по пересечению'));
    expect(find.byIcon(Icons.check_box_rounded), findsOneWidget);
    await t.ensureVisible(find.text('Синхронизация сеансов'));
    await t.pumpAndSettle();
    await tap(t, find.text('Синхронизация сеансов'));
    expect(synced, isTrue);
    expect(find.text('Синхронизация сеансов'), findsNothing);
    await tap(t, find.byIcon(Icons.more_vert));
    expect(find.byIcon(Icons.check_box_rounded), findsNWidgets(2));
    expect(t.takeException(), isNull);
  });

  testWidgets('standalone view selector uses the same choice indicator',
      (t) async {
    var selected = false;
    List<BookMenuItem> items() => [
          BookMenuItem(Icons.grid_view_rounded, 'Большие значки',
              checked: !selected, onTap: () => selected = false),
          BookMenuItem(Icons.view_list_rounded, 'Список',
              checked: selected, onTap: () => selected = true),
        ];
    await t.pumpWidget(frame(items, icon: Icons.view_agenda_rounded));
    await tap(t, find.byIcon(Icons.view_agenda_rounded));
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    expect(find.byIcon(Icons.arrow_back_rounded), findsNothing);
    await tap(t, find.text('Список'));
    expect(selected, isTrue);
    await t.pumpWidget(
        frame(items, icon: Icons.view_agenda_rounded, enabled: false));
    await tap(t, find.byIcon(Icons.view_agenda_rounded));
    expect(find.text('Список'), findsNothing);
  });
}
