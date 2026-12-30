import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart' show MyTheme;
import 'package:flutter_hbb/common/widgets/peer_card.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget tile({
    String alias = 'Касса 02',
    String details = 'POS-02',
    bool online = true,
    bool selected = false,
    bool shared = false,
    double width = 220,
    double scale = 1,
    bool dark = false,
    Widget? tags,
    ValueChanged<RelativeRect>? onMenu,
    VoidCallback? onConnect,
    VoidCallback? onSelect,
  }) {
    final peer = Peer.fromJson({
      'id': '123456789?private=hidden',
      'alias': alias,
      'platform': 'Unknown',
    })
      ..online = online;
    return MaterialApp(
      theme: dark ? MyTheme.darkTheme : MyTheme.lightTheme,
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Center(
            child: SizedBox(
              width: width,
              height: 42 * scale,
              child: MotrixBookPeerCard(
                onConnect: selected ? null : onConnect,
                onSelect: onSelect ?? () {},
                peer: peer,
                details: details,
                statusLabel: online ? 'В сети' : 'Не в сети',
                passwordLabel: shared ? 'Пароль' : null,
                selected: selected,
                tags: tags,
                action: selected
                    ? const Icon(Icons.check_box)
                    : MotrixBookMenuButton(
                        tooltip: 'Ещё', onOpen: onMenu ?? (_) {}),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('book tile aligns the name and host and keeps status visible',
      (t) async {
    await t.pumpWidget(tile(shared: true));
    expect(t.getSize(find.byType(MotrixBookPeerCard)), const Size(220, 42));
    expect(t.getTopLeft(find.text('Касса 02')).dx,
        t.getTopLeft(find.text('POS-02')).dx);
    final titleTop = t.getTopLeft(find.text('Касса 02')).dy;
    final hostBottom = t.getBottomLeft(find.text('POS-02')).dy;
    expect((titleTop + hostBottom) / 2,
        closeTo(t.getCenter(find.byType(MotrixBookPeerCard)).dy, 1));
    expect(find.byTooltip('В сети'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    expect(find.byIcon(Icons.key_rounded).hitTestable(), findsOneWidget);
    await t.pumpWidget(tile(online: false, dark: true));
    await t.pumpAndSettle();
    expect(find.byTooltip('Не в сети'), findsOneWidget);
    expect(find.byIcon(Icons.remove_circle_outline), findsOneWidget);
    expect(find.byIcon(Icons.key_rounded), findsNothing);
    await t.pumpWidget(tile(alias: '', details: ''));
    await t.pumpAndSettle();
    expect(t.getCenter(find.byTooltip('123 456 789')).dy,
        closeTo(t.getCenter(find.byType(MotrixBookPeerCard)).dy, 1));
  });

  testWidgets(
      'long aliases keep the identifying suffix with tags at large scale',
      (t) async {
    const name = 'Магазин на центральной площади КСС-017';
    await t.pumpWidget(tile(
      width: 195,
      scale: 1.5,
      alias: name,
      details: 'operator@POS-017 · Основная касса',
      tags: const SizedBox(width: 48, child: Text('+3')),
      selected: true,
      shared: true,
    ));
    expect(find.byTooltip(name), findsOneWidget);
    expect(find.text('КСС-017'), findsOneWidget);
    expect(find.text('+3'), findsOneWidget);
    expect(find.byIcon(Icons.check_box), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('fallback ID is shown once and never exposes connection options',
      (t) async {
    for (final alias in ['', 'Склад']) {
      await t.pumpWidget(tile(alias: alias, details: ''));
      // Narrow layouts can split a long identifier to keep its suffix visible.
      final text = t.widgetList<Text>(find.descendant(
          of: find.byType(MotrixBookPeerCard), matching: find.byType(Text)));
      expect(text.map((item) => item.data).join(), '${alias}123 456 789');
      expect(find.byTooltip('123 456 789'), findsOneWidget);
      expect(find.textContaining('hidden'), findsNothing);
    }
  });

  testWidgets('hover clears on exit while selected tiles retain their accent',
      (t) async {
    final card = find.byType(MotrixBookPeerCard);
    BoxDecoration surface() => t
        .widget<AnimatedContainer>(find
            .descendant(of: card, matching: find.byType(AnimatedContainer))
            .first)
        .decoration as BoxDecoration;
    await t.pumpWidget(tile(dark: true));
    final resting = surface();
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(card));
    await t.pumpAndSettle();
    expect(surface().color, isNot(resting.color));
    await mouse.moveTo(Offset.zero);
    await t.pumpAndSettle();
    expect(surface().color, resting.color);
    await t.pumpWidget(tile(dark: true, selected: true));
    await t.pumpAndSettle();
    expect(surface().color, isNot(resting.color));
    expect(surface().border!.top.color, MyTheme.darkTheme.colorScheme.primary);
  });

  testWidgets('menu uses the button bounds without connecting to the peer',
      (t) async {
    RelativeRect? anchor;
    int connections = 0;
    int selections = 0;
    await t.pumpWidget(tile(
      onMenu: (position) => anchor = position,
      onConnect: () => connections++,
      onSelect: () => selections++,
    ));
    final menu = find.byType(MotrixBookMenuButton);
    final rect = t.getRect(menu);
    await t.tap(menu);
    await t.pump();
    expect(anchor?.left, rect.left);
    expect(anchor?.top, rect.top);
    await t.pump(const Duration(milliseconds: 80));
    await t.tap(menu);
    await t.pumpAndSettle();
    expect(connections, 0);
    expect(selections, 0);
    await t.tap(find.text('Касса 02'));
    await t.pump(const Duration(milliseconds: 80));
    await t.tap(find.text('Касса 02'));
    await t.pumpAndSettle();
    expect(connections, 1);
    expect(selections, 0);
    await t.pumpWidget(tile(selected: true, onSelect: () => selections++));
    await t.tap(find.byIcon(Icons.check_box));
    await t.pumpAndSettle();
    expect(selections, 1);
  });
}
