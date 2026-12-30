import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/connection_history.dart';

/// One local calendar year of successful outgoing connections. Weekday labels
/// stay in view when the user scrolls to earlier weeks on a narrow window.
class MotrixActivityCalendar extends StatelessWidget {
  final DateTime now;
  final Map<String, int> days;
  final bool russian;

  const MotrixActivityCalendar({
    super.key,
    required this.now,
    required this.days,
    required this.russian,
  });

  static const _weeks = 53;
  static const _gap = 3.0;

  static String _date(DateTime day) =>
      '${day.day.toString().padLeft(2, '0')}.${day.month.toString().padLeft(2, '0')}.${day.year}';

  String _dayDescription(DateTime day, int count) {
    final date = russian ? _date(day) : ConnectionHistory.dayKey(day);
    final weekday = _weekdays[day.weekday - 1];
    final noun = russian
        ? 'Подключений'
        : count == 1
            ? 'Connection'
            : 'Connections';
    return '$weekday, $date\n$noun: $count';
  }

  List<String> get _weekdays => russian
      ? const ['Пн', 'Вт', 'Ср', 'Чт', 'Пт', 'Сб', 'Вс']
      : const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  List<String> get _months => russian
      ? const [
          'Янв',
          'Фев',
          'Мар',
          'Апр',
          'Май',
          'Июн',
          'Июл',
          'Авг',
          'Сен',
          'Окт',
          'Ноя',
          'Дек',
        ]
      : const [
          'Jan',
          'Feb',
          'Mar',
          'Apr',
          'May',
          'Jun',
          'Jul',
          'Aug',
          'Sep',
          'Oct',
          'Nov',
          'Dec',
        ];

  @override
  Widget build(BuildContext context) {
    // Keep local year/month/day, doing whole-day arithmetic in UTC so that
    // daylight saving changes never skip or duplicate a date.
    final today = DateTime.utc(now.year, now.month, now.day);
    final oldest = today.subtract(const Duration(days: 364));
    final monday = oldest.subtract(Duration(days: oldest.weekday - 1));
    final theme = Theme.of(context);
    final colors = theme.brightness == Brightness.dark
        ? const [
            Color(0xFF313939),
            Color(0xFF23555A),
            Color(0xFF28767A),
            Color(0xFF3B999A),
            Color(0xFF8FDAD3),
          ]
        : const [
            Color(0xFFE0E9E9),
            Color(0xFFB2DFDA),
            Color(0xFF76CAC1),
            Color(0xFF319E96),
            Color(0xFF126C68),
          ];
    final caption = TextStyle(
      color: theme.textTheme.titleLarge?.color?.withOpacity(0.78),
      fontSize: 11,
      height: 1.1,
    );
    final scale =
        math.max(1.0, MediaQuery.textScalerOf(context).scale(11) / 11);
    final peak = days.values.fold<int>(0, math.max);
    final labelHeight = 21.0 * scale;
    final dateRange = russian
        ? '${_date(oldest)} — ${_date(today)}'
        : '${ConnectionHistory.dayKey(oldest)} — ${ConnectionHistory.dayKey(today)}';

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      LayoutBuilder(builder: (context, constraints) {
        final labelWidth = 32.0 * scale;
        final weekWidth = math.max(
            14.0 * scale, (constraints.maxWidth - labelWidth + _gap) / _weeks);
        final rowHeight = math.min(weekWidth, 21.0 * scale);
        final gridWidth = weekWidth * _weeks - _gap;
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: labelWidth,
            child: Column(children: [
              SizedBox(height: labelHeight),
              for (var i = 0; i < 7; i++)
                SizedBox(
                  height: rowHeight,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(i.isEven ? _weekdays[i] : '', style: caption),
                  ),
                ),
            ]),
          ),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              primary: false,
              // Keep the most recent dates visible by default.
              reverse: true,
              child: SizedBox(
                width: gridWidth,
                child: Column(children: [
                  SizedBox(
                    height: labelHeight,
                    child: Stack(
                      children: _monthLabels(
                          monday, today, weekWidth, 32 * scale, caption),
                    ),
                  ),
                  Row(children: [
                    for (int w = 0; w < _weeks; w++) ...[
                      if (w != 0) const SizedBox(width: _gap),
                      Expanded(
                        child: Column(children: [
                          for (int d = 0; d < 7; d++)
                            SizedBox(
                              height: rowHeight,
                              width: double.infinity,
                              child: _day(
                                monday.add(Duration(days: w * 7 + d)),
                                oldest,
                                today,
                                peak,
                                colors,
                              ),
                            ),
                        ]),
                      ),
                    ],
                  ]),
                ]),
              ),
            ),
          ),
        ]);
      }),
      const SizedBox(height: 10),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 6,
        spacing: 12,
        children: [
          Text(dateRange, style: caption),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              Text(russian ? 'Меньше' : 'Less', style: caption),
              for (final color in colors)
                Container(
                  width: 11,
                  height: 11,
                  decoration: BoxDecoration(
                      color: color, borderRadius: BorderRadius.circular(3)),
                ),
              Text(russian ? 'Больше' : 'More', style: caption),
            ],
          ),
        ],
      ),
    ]);
  }

  List<Widget> _monthLabels(DateTime monday, DateTime today, double weekWidth,
      double titleWidth, TextStyle style) {
    final labels = <Widget>[];
    // Label each month at the week containing its first day. Give the
    // current month priority even if only one of its days is visible.
    var right = weekWidth * _weeks - _gap;
    for (var month = DateTime.utc(today.year, today.month);
        !month.isBefore(monday);
        month = DateTime.utc(month.year, month.month - 1)) {
      final week = month.difference(monday).inDays ~/ 7;
      final left = math.min(week * weekWidth, right - titleWidth);
      if (left < 0) break;
      labels.add(Positioned(
        left: left,
        child: Text(_months[month.month - 1], style: style),
      ));
      right = left;
    }
    return labels;
  }

  Widget _day(DateTime date, DateTime oldest, DateTime today, int peak,
      List<Color> colors) {
    if (date.isBefore(oldest) || date.isAfter(today)) {
      return const SizedBox.shrink();
    }
    final count = days[ConnectionHistory.dayKey(date)] ?? 0;
    final level = count == 0 ? 0 : (count * (colors.length - 1) / peak).ceil();
    return Tooltip(
      waitDuration: const Duration(milliseconds: 180),
      message: _dayDescription(date, count),
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: _gap / 2),
        decoration: BoxDecoration(
          color: colors[level],
          borderRadius: BorderRadius.circular(3),
          border:
              date == today ? Border.all(color: colors.last, width: 1.5) : null,
        ),
      ),
    );
  }
}
