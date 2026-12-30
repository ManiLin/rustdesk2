import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/connection_history.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/motrix_activity.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/pages/desktop_setting_page.dart';
import 'package:flutter_hbb/desktop/widgets/motrix_activity_calendar.dart';
import 'package:flutter_hbb/desktop/widgets/motrix_credentials.dart';
import 'package:flutter_hbb/desktop/widgets/motrix_page_header.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

/// Motrix-style "Обзор" page: service, access mode, sessions, this desktop,
/// connections and a year of connection activity.
class MotrixOverviewPage extends StatefulWidget {
  /// Help cards (update / install) shown above the cards.
  final Widget? banner;

  final bool showCredentials;
  final Widget quickConnect;

  const MotrixOverviewPage({
    super.key,
    this.banner,
    required this.showCredentials,
    required this.quickConnect,
  });

  @override
  State<MotrixOverviewPage> createState() => _MotrixOverviewPageState();
}

class _MotrixOverviewPageState extends State<MotrixOverviewPage> {
  Timer? _timer;
  bool _today = true;
  String _version = '';

  @override
  void initState() {
    super.initState();
    ConnectionActivity.outgoing.addListener(_refresh);
    _scheduleMidnight();
    bind.mainGetVersion().then((v) {
      if (mounted) setState(() => _version = v);
    });
  }

  @override
  void dispose() {
    ConnectionActivity.outgoing.removeListener(_refresh);
    _timer?.cancel();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _scheduleMidnight() {
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    _timer = Timer(tomorrow.difference(now), () {
      _refresh();
      _scheduleMidnight();
    });
  }

  Color get _text =>
      Theme.of(context).textTheme.titleLarge?.color ?? Colors.white;

  TextStyle get _label => TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.7,
      color: _text.withOpacity(0.78));

  Widget _card({required Widget child, VoidCallback? onTap}) {
    final body = Padding(padding: const EdgeInsets.all(16), child: child);
    return Material(
      color: Theme.of(context).cardColor,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? body
          : InkWell(
              onTap: onTap,
              hoverColor:
                  Theme.of(context).colorScheme.primary.withOpacity(0.08),
              child: body,
            ),
    );
  }

  Widget _cardTitle(String title) => Text(title.toUpperCase(), style: _label);

  Widget _cards(List<Widget> cards, {required double minWidth}) {
    const gap = 16.0;
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return LayoutBuilder(builder: (context, constraints) {
      final fit =
          ((constraints.maxWidth + gap) / (minWidth * scale + gap)).floor();
      final columns = fit >= cards.length ? cards.length : (fit >= 2 ? 2 : 1);
      // Let larger fonts and longer localized captions set the row height.
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (int i = 0; i < cards.length; i += columns) ...[
          if (i > 0) const SizedBox(height: gap),
          if (columns == 1)
            cards[i]
          else
            IntrinsicHeight(
              child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (int k = 0; k < columns; k++) ...[
                      if (k > 0) const SizedBox(width: gap),
                      Expanded(child: cards[i + k]),
                    ],
                  ]),
            ),
        ],
      ]);
    });
  }

  @override
  Widget build(BuildContext context) {
    final banner = widget.banner;
    final now = DateTime.now();
    final days = ConnectionActivity.history.days(now);
    return ChangeNotifierProvider.value(
      value: gFFI.serverModel,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MotrixPageHeader(
              title: motrixText('Overview', 'Обзор'),
              quickConnect: widget.quickConnect,
            ),
            const SizedBox(height: 20),
            if (banner != null) banner,
            _cards([
              _buildService(),
              Consumer<ServerModel>(
                builder: (context, model, _) => _buildAccessMode(model),
              ),
              Obx(() => _buildSessions(
                    motrixText('Incoming', 'Входящие'),
                    stateGlobal.videoConnCount.value,
                    Icons.south_west_rounded,
                    motrixText('To this desktop', 'К этому рабочему столу'),
                  )),
              _buildSessions(
                motrixText('Outgoing', 'Исходящие'),
                ConnectionActivity.outgoing.value,
                Icons.north_east_rounded,
                motrixText('To other devices', 'К другим устройствам'),
              ),
            ], minWidth: 216),
            const SizedBox(height: 16),
            _cards([
              if (widget.showCredentials)
                Consumer<ServerModel>(
                  builder: (context, model, _) => _buildDesktop(model),
                ),
              _buildConnections(now, days),
            ], minWidth: 400),
            const SizedBox(height: 16),
            _card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _cardTitle(motrixText(
                      'Outgoing activity', 'Активность исходящих подключений')),
                  const SizedBox(height: 14),
                  MotrixActivityCalendar(
                    now: now,
                    days: days,
                    russian: motrixText('en', 'ru') == 'ru',
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  TextStyle get _caption =>
      TextStyle(fontSize: 13, color: _text.withOpacity(0.78));

  Widget _summary({
    required String title,
    required IconData icon,
    required String value,
    required String detail,
    String? unit,
    Color? iconColor,
    VoidCallback? onTap,
  }) {
    final accent = Theme.of(context).colorScheme.primary;
    return _card(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(children: [
            Expanded(child: _cardTitle(title)),
            Icon(icon, size: 18, color: iconColor ?? accent),
          ]),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(value,
                  style: TextStyle(
                      fontSize: unit == null ? 20 : 24,
                      height: 1.25,
                      fontWeight: FontWeight.w700)),
              if (unit != null) Text(unit, style: _caption),
            ],
          ),
          const SizedBox(height: 6),
          Text(detail,
              style: onTap == null
                  ? _caption
                  : _caption.copyWith(
                      color: accent, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _buildService() {
    final stopped = Get.find<RxBool>(tag: 'stop-service');
    return Obx(() {
      final status = stateGlobal.svcStatus.value;
      final String text;
      final IconData icon;
      final Color color;
      if (stopped.value) {
        text = motrixText('Stopped', 'Остановлена');
        icon = Icons.pause_circle_outline_rounded;
        color = kColorWarn;
      } else if (status == SvcStatus.ready) {
        text = motrixText('Ready', 'Готова');
        icon = Icons.check_circle_outline_rounded;
        color = const Color(0xFF00A979);
      } else if (status == SvcStatus.connecting) {
        text = motrixText('Connecting', 'Подключение…');
        icon = Icons.sync_rounded;
        color = kColorWarn;
      } else {
        text = motrixText('No connection', 'Нет связи');
        icon = Icons.cloud_off_rounded;
        color = const Color(0xFFF43F5E);
      }
      return _summary(
        title: motrixText('Service', 'Служба'),
        icon: icon,
        iconColor: color,
        value: text,
        detail: '${bind.mainGetAppNameSync()} $_version',
      );
    });
  }

  /// Display the actual mode. All edits still go through Security settings.
  Widget _buildAccessMode(ServerModel model) {
    final accessMode = bind.mainGetOptionSync(key: kOptionAccessMode);
    final canEdit = DesktopSettingPage.tabKeys.contains(SettingsTabKey.safety);
    final name = accessMode == 'view'
        ? motrixText('View only', 'Только просмотр')
        : accessMode == 'full'
            ? motrixText('Full access', 'Полный доступ')
            : motrixText('Custom access', 'Особые права');
    return _summary(
      title: motrixText('Access mode', 'Режим доступа'),
      icon: canEdit ? Icons.tune_rounded : Icons.lock_outline_rounded,
      value: name,
      detail: canEdit
          ? motrixText('Security settings', 'Настройки безопасности')
          : _approvalText(model),
      onTap: canEdit
          ? () => DesktopSettingPage.switch2page(SettingsTabKey.safety)
          : null,
    );
  }

  String _countLabel(int count, {required bool sessions}) {
    final last = count % 10;
    final teens = count % 100 >= 11 && count % 100 <= 14;
    final one = !teens && last == 1;
    final few = !teens && last >= 2 && last <= 4;
    if (sessions) {
      return motrixText(count == 1 ? 'session' : 'sessions',
          one ? 'сеанс' : (few ? 'сеанса' : 'сеансов'));
    }
    return motrixText(
        count == 1 ? 'outgoing connection' : 'outgoing connections',
        one
            ? 'исходящее подключение'
            : few
                ? 'исходящих подключения'
                : 'исходящих подключений');
  }

  Widget _buildSessions(String title, int count, IconData icon, String detail) {
    return _summary(
      title: title,
      icon: icon,
      value: '$count',
      unit: _countLabel(count, sessions: true),
      detail: detail,
    );
  }

  String _approvalText(ServerModel model) => model.approveMode == 'click'
      ? motrixText('Manual approval', 'Вручную')
      : model.approveMode == 'password'
          ? motrixText('Password only', 'Только по паролю')
          : motrixText('Password or manual approval', 'По паролю или вручную');

  Widget _accessDetail(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Wrap(
        spacing: 8,
        children: [
          Text(label,
              style: TextStyle(fontSize: 13, color: _text.withOpacity(0.75))),
          Text(value,
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _buildDesktop(ServerModel model) {
    final method = model.verificationMethod;
    final methodText = method == kUsePermanentPassword
        ? motrixText('Permanent', 'Постоянный')
        : method == kUseBothPasswords
            ? motrixText('One-time or permanent', 'Одноразовый или постоянный')
            : motrixText('One-time', 'Одноразовый');
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _cardTitle(translate('Your Desktop')),
          const SizedBox(height: 10),
          MotrixCredentials(model: model),
          const SizedBox(height: 6),
          if (model.approveMode != 'click')
            _accessDetail(
                motrixText('Password type', 'Тип пароля'), methodText),
          _accessDetail(
              motrixText('Approval', 'Подтверждение'), _approvalText(model)),
        ],
      ),
    );
  }

  Widget _buildConnections(DateTime now, Map<String, int> days) {
    final count = _today
        ? (days[ConnectionHistory.dayKey(now)] ?? 0)
        : days.values.fold<int>(0, (a, b) => a + b);
    final last = ConnectionActivity.history.last(now, todayOnly: _today);
    String lastText = _today
        ? motrixText('No connections today', 'Сегодня подключений не было')
        : motrixText(
            'No connections in the past year', 'За год подключений не было');
    if (last != null) {
      final id = last.id;
      final alias = getPeerAliasForTab(id);
      final ts = last.time;
      final time =
          '${ts.hour.toString().padLeft(2, '0')}:${ts.minute.toString().padLeft(2, '0')}';
      final sameDay =
          ConnectionHistory.dayKey(ts) == ConnectionHistory.dayKey(now);
      final when = sameDay
          ? time
          : '${ts.day.toString().padLeft(2, '0')}.${ts.month.toString().padLeft(2, '0')}, $time';
      lastText =
          '${motrixText('Last', 'Последнее')}: ${alias.isEmpty ? formatID(id) : alias}, $when';
    }
    Widget segment(String text, bool today) {
      final selected = _today == today;
      return Semantics(
        selected: selected,
        button: true,
        child: Material(
          color: selected ? Theme.of(context).cardColor : Colors.transparent,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            hoverColor: _text.withOpacity(0.06),
            onTap: () => setState(() => _today = today),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Text(text,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600)),
            ),
          ),
        ),
      );
    }

    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 8,
            spacing: 12,
            children: [
              _cardTitle(
                  motrixText('Successful connections', 'Успешные подключения')),
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: homeFillColor(context),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Wrap(children: [
                  segment(motrixText('Today', 'Сегодня'), true),
                  segment(motrixText('Past year', 'За год'), false),
                ]),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('$count',
                  style: const TextStyle(
                      fontSize: 30, fontWeight: FontWeight.w700)),
              Text(_countLabel(count, sessions: false), style: _caption),
            ],
          ),
          const SizedBox(height: 6),
          Tooltip(
            message: lastText,
            excludeFromSemantics: true,
            child: Text(lastText,
                maxLines: 2, overflow: TextOverflow.ellipsis, style: _caption),
          ),
        ],
      ),
    );
  }
}
