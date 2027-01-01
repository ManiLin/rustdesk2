import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_hbb/common.dart' show MyTheme;
import 'package:flutter_hbb/common/widgets/peer_card.dart';
import 'package:flutter_hbb/common/widgets/peers_view.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visibility_detector/visibility_detector.dart';

void main() {
  Widget tile({
    PeerUiType type = PeerUiType.tile,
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
              child: MotrixPeerTileGrid(
                type: type,
                source: [peer],
                itemCount: 1,
                itemBuilder: (_, __) => MotrixPeerTile(
                  type: type,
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
                      : MotrixPeerMenuButton(
                          tooltip: 'Ещё', onOpen: onMenu ?? (_) {}),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  test('address book, discovered devices and groups default to compact tiles',
      () {
    for (final tab in [PeerTabIndex.ab, PeerTabIndex.lan, PeerTabIndex.group]) {
      expect(motrixTileTab(tab), isTrue);
    }
    expect(motrixTileTab(PeerTabIndex.recent), isFalse);
    expect(motrixTileTab(PeerTabIndex.fav), isFalse);
  });

  test('ID and host tiles use the available width on both device pages', () {
    final devices = [
      Peer.fromJson({'id': '123456789', 'hostname': 'PC-02'})
    ];
    for (final (width, count) in [(1018.0, 4), (780.0, 3)]) {
      final layout = motrixTileLayout(width: width, scale: 1, source: devices);
      expect(layout.columns, count);
      expect(
          layout.width * count + layout.gap * (count - 1), closeTo(width, .01));
      expect(layout.minHeight, 42);
    }
  });

  for (final type in PeerUiType.values) {
    testWidgets(
        '${type.name} keeps full names, key, status, tags and selection',
        (t) async {
      const name = 'Соколова-Васильева Александра Константиновна';
      for (final dark in [true, false]) {
        await t.pumpWidget(tile(
          type: type,
          width: 256,
          scale: 1.5,
          alias: name,
          dark: dark,
          selected: true,
          shared: true,
          tags: const SizedBox(width: 42, child: Text('+2')),
        ));
        await t.pumpAndSettle();
        final title = t.renderObject<RenderParagraph>(find.text(name));
        expect(title.maxLines, isNull);
        expect(title.didExceedMaxLines, isFalse);
        expect(t.getBottomLeft(find.text(name)).dy,
            lessThan(t.getTopLeft(find.text('POS-02')).dy));
        expect(find.byTooltip('В сети'), findsOneWidget);
        expect(find.byIcon(Icons.key_rounded), findsOneWidget);
        expect(find.byIcon(Icons.check_box), findsOneWidget);
        expect(find.text('+2'), findsOneWidget);
        expect(find.textContaining('hidden'), findsNothing);
        if (type != PeerUiType.tile) {
          expect(find.text('123 456 789'), findsOneWidget);
        }
        expect(t.takeException(), isNull);
      }
    });
  }

  testWidgets('view changes retain Motrix colours, device identity and actions',
      (t) async {
    Color? firstFill;
    Color? firstBadge;
    int menus = 0;
    int connections = 0;
    final sizes = <PeerUiType, Size>{};
    for (final type in PeerUiType.values) {
      await t.pumpWidget(tile(
        type: type,
        width: 760,
        onMenu: (_) => menus++,
        onConnect: () => connections++,
      ));
      await t.pumpAndSettle();
      final card = find.byType(MotrixPeerTile);
      final surface = t
          .widget<AnimatedContainer>(find
              .descendant(of: card, matching: find.byType(AnimatedContainer))
              .first)
          .decoration as BoxDecoration;
      final badge = t
          .widgetList<DecoratedBox>(
              find.descendant(of: card, matching: find.byType(DecoratedBox)))
          .map((w) => w.decoration)
          .whereType<BoxDecoration>()
          .firstWhere((d) => d.shape == BoxShape.circle);
      expect(surface.color, firstFill ??= surface.color);
      expect(badge.color, firstBadge ??= badge.color);
      sizes[type] = t.getSize(card);
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
      await t.tap(find.byType(MotrixPeerMenuButton));
      await t.pumpAndSettle();
      if (type == PeerUiType.list) {
        expect(t.getCenter(find.text('Касса 02')).dy,
            closeTo(t.getCenter(find.text('POS-02')).dy, 1));
        expect(t.getCenter(find.text('123 456 789')).dx,
            greaterThan(t.getCenter(find.text('POS-02')).dx));
      }
    }
    expect(menus, 3);
    expect(connections, 0);
    expect(sizes[PeerUiType.list]!.width, 760);
    expect(sizes[PeerUiType.grid]!.height,
        greaterThan(sizes[PeerUiType.tile]!.height));
    expect(sizes[PeerUiType.grid]!.height, lessThan(100));
    expect(t.takeException(), isNull);
  });

  testWidgets('a device without an alias keeps tags beside its host',
      (t) async {
    for (final type in PeerUiType.values) {
      await t.pumpWidget(tile(
        type: type,
        width: 340,
        alias: '',
        tags: const SizedBox(width: 26, child: Text('+2')),
      ));
      expect(find.text('123 456 789'), findsOneWidget);
      expect(t.getCenter(find.text('POS-02')).dy,
          closeTo(t.getCenter(find.text('+2')).dy, 1));
      expect(t.getRect(find.text('POS-02')).right,
          lessThanOrEqualTo(t.getRect(find.text('+2')).left));
    }
  });

  testWidgets('book tile aligns the name and host and keeps status visible',
      (t) async {
    await t.pumpWidget(tile(shared: true));
    expect(t.getSize(find.byType(MotrixPeerTile)), const Size(220, 42));
    expect(t.getTopLeft(find.text('Касса 02')).dx,
        t.getTopLeft(find.text('POS-02')).dx);
    final titleTop = t.getTopLeft(find.text('Касса 02')).dy;
    final hostBottom = t.getBottomLeft(find.text('POS-02')).dy;
    expect((titleTop + hostBottom) / 2,
        closeTo(t.getCenter(find.byType(MotrixPeerTile)).dy, 1));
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
        closeTo(t.getCenter(find.byType(MotrixPeerTile)).dy, 1));
  });

  testWidgets('the whole alias wraps above the details at large scale',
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
    final paragraph = t.renderObject<RenderParagraph>(find.text(name));
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(paragraph.maxLines, isNull);
    expect(t.getSize(find.byType(MotrixPeerTile)).height, greaterThan(63));
    expect(t.getBottomLeft(find.text(name)).dy,
        lessThan(t.getTopLeft(find.textContaining('operator@')).dy));
    expect(find.text('+3'), findsOneWidget);
    expect(find.byIcon(Icons.check_box), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets(
      'long full names grow only their row and filtering keeps the width',
      (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(950, 620);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final controller = VisibilityDetectorController.instance;
    final interval = controller.updateInterval;
    controller.updateInterval = Duration.zero;
    addTearDown(() => controller.updateInterval = interval);
    const name = 'Соколова-Васильева Александра Константиновна';
    final peers = List.generate(
        7,
        (i) => Peer.fromJson({
              'id': '12345678$i',
              'alias': i == 0 ? name : 'Касса $i',
            }));
    Widget results(List<Peer> visible) => MaterialApp(
          theme: MyTheme.darkTheme,
          home: Scaffold(
              body: MotrixPeerTileGrid(
            source: peers,
            itemCount: visible.length,
            itemBuilder: (_, i) {
              final peer = visible[i];
              return VisibilityDetector(
                key: ValueKey(peer.id),
                onVisibilityChanged: (_) {},
                child: MotrixPeerTile(
                  peer: peer,
                  details: '',
                  statusLabel: 'В сети',
                  selected: false,
                  onConnect: () {},
                  onSelect: () {},
                  action: MotrixPeerMenuButton(tooltip: 'Ещё', onOpen: (_) {}),
                ),
              );
            },
          )),
        );
    await t.pumpWidget(results(peers));
    Rect bounds(int i) => t.getRect(find.byKey(ValueKey(peers[i].id)));
    final first = bounds(0);
    expect(first.width, 310);
    expect(first.height, greaterThan(42));
    expect(bounds(2).height, first.height);
    expect(bounds(3).height, 42);
    expect(bounds(3).top, first.bottom + 10);
    expect(bounds(6).width, first.width);
    expect(t.getBottomLeft(find.text(name)).dy,
        lessThan(t.getTopLeft(find.text('123 456 780')).dy));
    expect(first.contains(t.getCenter(find.text('123 456 780'))), isTrue);
    await t.pumpWidget(results([peers.last]));
    expect(bounds(6).width, first.width);
    expect(bounds(6).height, 42);
    expect(bounds(6).topLeft, first.topLeft);
    expect(t.takeException(), isNull);
  });

  testWidgets('fallback ID is shown once and never exposes connection options',
      (t) async {
    for (final alias in ['', 'Склад']) {
      await t.pumpWidget(tile(alias: alias, details: ''));
      expect(find.text('123 456 789'), findsOneWidget);
      expect(find.byTooltip('123 456 789'), findsOneWidget);
      expect(find.textContaining('hidden'), findsNothing);
    }
  });

  testWidgets('hover clears on exit while selected tiles retain their accent',
      (t) async {
    final card = find.byType(MotrixPeerTile);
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
    final menu = find.byType(MotrixPeerMenuButton);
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
