import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/peer_card.dart';
import 'package:flutter_hbb/common/widgets/peers_view.dart';
import 'package:flutter_hbb/desktop/widgets/motrix_activity_calendar.dart';
import 'package:flutter_hbb/desktop/widgets/motrix_page_header.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('large cards use the full book and never exceed four columns', () {
    final short = Peer.fromJson({'id': '123456789', 'alias': 'Office'});
    final long =
        Peer.fromJson({'id': '987654321', 'alias': 'Северный склад 17@ad'});
    int columns(double width, {bool mixed = true, double scale = 1}) =>
        motrixTileLayout(
          type: PeerUiType.grid,
          source: [short, if (mixed) long],
          width: width,
          scale: scale,
        ).columns;
    expect(columns(1018), 3);
    expect(columns(1202, mixed: false), 4);
    expect(columns(1202), 3);
    expect(columns(1202, scale: 1.5), 2);
    expect(columns(1850), 4);
    expect(columns(250), 1);
    final list = motrixTileLayout(
      type: PeerUiType.list,
      source: [short, long],
      width: 1202,
      scale: 1,
    );
    expect(list.width, 1202);
    expect(list.columns, 1);
  });

  testWidgets('the count does not move quick connect as results load',
      (t) async {
    const field = ValueKey('connect');
    Future<Rect> layout(int count, double width) async {
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: width,
            child: MotrixPageHeader(
              title: 'Devices',
              count: count,
              quickConnect: const SizedBox(key: field, width: 420, height: 40),
            ),
          ),
        ),
      ));
      return t.getRect(find.byKey(field));
    }

    final initial = await layout(0, 800);
    expect(await layout(1000, 800), initial);
    expect(initial.top, 0);
    final narrow = await layout(12, 340);
    expect(narrow.top, greaterThan(0));
    expect(narrow.width, 340);
  });

  for (final brightness in Brightness.values) {
    testWidgets('calendar shows 365 days including leap day in $brightness',
        (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1200, 600);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      await t.pumpWidget(MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(
          body: MotrixActivityCalendar(
            now: DateTime(2024, 3, 1),
            days: const {'2024-02-29': 2},
            russian: true,
          ),
        ),
      ));
      expect(find.byType(Tooltip), findsNWidgets(365));
      final today = find.byTooltip('Пт, 01.03.2024\nПодключений: 0');
      final yesterday = find.byTooltip('Чт, 29.02.2024\nПодключений: 2');
      expect(yesterday, findsOneWidget);
      expect(t.getTopRight(today).dx, closeTo(1200, 1));
      expect(t.getTopLeft(yesterday).dy, lessThan(t.getTopLeft(today).dy));
      t.view.physicalSize = const Size(350, 600);
      await t.pump();
      expect(t.getTopRight(today).dx, closeTo(350, 1));
      expect(t.getCenter(find.byTooltip('Пт, 03.03.2023\nПодключений: 0')).dx,
          lessThan(0));
    });
  }
}
