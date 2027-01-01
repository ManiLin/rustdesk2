import 'package:bot_toast/bot_toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common/widgets/dialog.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';

import '../../common.dart';
import '../../common/formatter/id_formatter.dart';
import '../../common/motrix_activity.dart';
import '../../models/peer_model.dart';
import '../../models/platform_model.dart';
import '../../desktop/widgets/material_mod_popup_menu.dart' as mod_menu;
import '../../desktop/widgets/popup_menu.dart';
import 'address_book.dart' show resolvePeerTagServer;
import 'peer_wallpaper.dart';
import 'dart:math' as math;

typedef PopupMenuEntryBuilder = Future<List<mod_menu.PopupMenuEntry<String>>>
    Function(BuildContext);

enum PeerUiType {
  grid('Big tiles', Icons.grid_view_rounded),
  tile('Small tiles', Icons.view_agenda_rounded),
  list('List', Icons.view_list_rounded);

  const PeerUiType(this._label, this.icon);
  final String _label;
  final IconData icon;

  String get label => translate(_label);
}

// An explicit view preference applies to every tab. Only the default differs.
final peerCardUiType = Rxn<PeerUiType>();

Future<void> setPeerCardType(PeerUiType type) async {
  if (isOptionFixed(kOptionPeerCardUiType)) return;
  peerCardUiType.value = type;
  await bind.setLocalFlutterOption(
      k: kOptionPeerCardUiType, v: type.index.toString());
}

bool motrixTileTab(PeerTabIndex tab) =>
    tab == PeerTabIndex.ab ||
    tab == PeerTabIndex.lan ||
    tab == PeerTabIndex.group;

PeerUiType peerCardTypeFor(PeerTabIndex tab) =>
    peerCardUiType.value ??
    (motrixTileTab(tab) && isMotrixShell ? PeerUiType.tile : PeerUiType.grid);

bool? hideUsernameOnCard;

class _PeerCard extends StatefulWidget {
  final Peer peer;
  final PeerTabIndex tab;
  final Function(BuildContext, String) connect;
  final PopupMenuEntryBuilder popupMenuEntryBuilder;

  const _PeerCard(
      {required this.peer,
      required this.tab,
      required this.connect,
      required this.popupMenuEntryBuilder,
      Key? key})
      : super(key: key);

  @override
  _PeerCardState createState() => _PeerCardState();
}

/// State for the connection page.
class _PeerCardState extends State<_PeerCard>
    with AutomaticKeepAliveClientMixin {
  var _menuPos = RelativeRect.fill;
  final double _cardRadius = 12;
  final double _tileRadius = 10;
  final double _borderWidth = 2;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Obx(() =>
        stateGlobal.isPortrait.isTrue ? _buildPortrait() : _buildLandscape());
  }

  Widget gestureDetector({required Widget child}) {
    final PeerTabModel peerTabModel = Provider.of(context);
    final peer = super.widget.peer;
    return GestureDetector(
        onDoubleTap: peerTabModel.multiSelectionMode
            ? null
            : () => widget.connect(context, peer.id),
        onTap: () {
          if (peerTabModel.multiSelectionMode) {
            peerTabModel.select(peer);
          } else {
            if (isMobile) {
              widget.connect(context, peer.id);
            } else {
              peerTabModel.select(peer);
            }
          }
        },
        onLongPress: () => peerTabModel.select(peer),
        child: child);
  }

  Widget _buildPortrait() {
    final peer = super.widget.peer;
    return Card(
        margin: EdgeInsets.symmetric(horizontal: 2),
        child: gestureDetector(
          child: Container(
              padding: EdgeInsets.only(left: 12, top: 8, bottom: 8),
              child: _buildPeerTile(context, peer, null)),
        ));
  }

  Widget _buildLandscape() {
    final peer = super.widget.peer;
    final motrix = isMotrixShell;
    final type = peerCardTypeFor(widget.tab);
    if (motrix && motrixTileTab(widget.tab) && type == PeerUiType.tile) {
      final model = Provider.of<PeerTabModel>(context);
      final host = _hostLabel(peer);
      return MotrixPeerTile(
        peer: peer,
        details: [
          if (host.isNotEmpty) host,
          if (_showNote(peer)) peer.note,
        ].join(' · '),
        statusLabel: _statusLabel(peer.online),
        passwordLabel:
            widget.tab == PeerTabIndex.ab && _shouldBuildPasswordIcon(peer)
                ? translate('Password')
                : null,
        selected: model.multiSelectionMode && model.isPeerSelected(peer.id),
        tags: peer.tags.isEmpty
            ? null
            : _motrixTags(context, peer, compact: true),
        action: checkBoxOrActionMoreLandscape(peer, isTile: true),
        onSelect: () => model.select(peer),
        onConnect: model.multiSelectionMode
            ? null
            : () => widget.connect(context, peer.id),
      );
    }
    final radius = BorderRadius.circular(
      type == PeerUiType.grid ? _cardRadius : _tileRadius,
    );
    // Resting outline keeps cards distinguishable from the list background.
    final restingBorder = MyTheme.color(context).border ?? Colors.transparent;
    final restingDecoration = BoxDecoration(
      border: Border.all(color: restingBorder),
      borderRadius: radius,
    );
    final deco = Rx<BoxDecoration?>(restingDecoration);
    return MouseRegion(
      onEnter: (evt) {
        deco.value = BoxDecoration(
          border: Border.all(
              color: Theme.of(context).colorScheme.primary,
              width: _borderWidth),
          borderRadius: radius,
        );
      },
      onExit: (evt) => deco.value = restingDecoration,
      child: gestureDetector(
        child: motrix
            ? Obx(() => Container(
                  foregroundDecoration: deco.value,
                  decoration: BoxDecoration(
                    color: Theme.of(context).cardColor,
                    borderRadius: radius,
                  ),
                  child: _MotrixPeerBody(
                    peer: peer,
                    type: type,
                    host: _hostLabel(peer),
                    showNote: _showNote(peer),
                    showKey: _shouldBuildPasswordIcon(peer),
                    action: checkBoxOrActionMoreLandscape(peer, isTile: false),
                  ),
                ))
            : type == PeerUiType.grid
                ? _buildPeerCard(context, peer, deco)
                : _buildPeerTile(context, peer, deco),
      ),
    );
  }

  String _hostLabel(Peer peer) {
    hideUsernameOnCard ??=
        bind.mainGetBuildinOption(key: kHideUsernameOnCard) == 'Y';
    if (hideUsernameOnCard == true || peer.username.isEmpty) return peer.hostname;
    return peer.hostname.isEmpty
        ? peer.username
        : '${peer.username}@${peer.hostname}';
  }

  bool _showNote(Peer peer) {
    return peerTabShowNote(widget.tab) && peer.note.isNotEmpty;
  }

  Widget _peerTitle(Peer peer, {bool hasSubtitle = true}) {
    final title = peer.alias.isEmpty ? formatID(peer.id) : peer.alias;
    final style = Theme.of(context).textTheme.titleSmall;
    final titleStyle =
        hasSubtitle ? style : style?.copyWith(fontSize: 13, height: 1.15);
    final digits = RegExp(r'[0-9]+$').firstMatch(peer.alias);
    // Machine names often differ only at the end, including suffixes like 4@ad.
    final suffix = digits != null && digits.start > 0
        ? digits.group(0)!
        : isDesktop
            ? title.characters.takeLast(5).toString()
            : '';
    final plain = Text(title,
        style: titleStyle,
        maxLines: isDesktop || hasSubtitle ? 1 : 2,
        overflow: TextOverflow.ellipsis);
    if (!isDesktop && suffix.isEmpty) return plain;

    final split = title.length - suffix.length;
    return Tooltip(
      message: title,
      excludeFromSemantics: true,
      child: Semantics(
        label: title,
        excludeSemantics: true,
        child: split == 0
            ? plain
            : Row(children: [
                Flexible(
                  child: Text(title.substring(0, split),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: titleStyle),
                ),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 72),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(suffix,
                        style: digits == null
                            ? titleStyle
                            : titleStyle?.copyWith(fontWeight: FontWeight.bold)),
                  ),
                ),
              ]),
      ),
    );
  }

  makeChild(bool isPortrait, Peer peer) {
    final name = _hostLabel(peer);
    final greyStyle = TextStyle(
        fontSize: 11,
        color: Theme.of(context).textTheme.titleLarge?.color?.withOpacity(0.6));
    final showNote = _showNote(peer);

    return Row(
      mainAxisSize: MainAxisSize.max,
      children: [
        // Same wallpaper preview as the grid card, cropped to the square.
        ClipRRect(
            borderRadius: isPortrait
                ? BorderRadius.circular(_tileRadius)
                : BorderRadius.only(
                    topLeft: Radius.circular(_tileRadius),
                    bottomLeft: Radius.circular(_tileRadius),
                  ),
            child: SizedBox(
            width: isPortrait ? 50 : 42,
            height: isPortrait ? 50 : null,
            child: Stack(
              fit: StackFit.expand,
              children: [
                PeerWallpaper(
                  peerId: peer.id,
                  fallback: ColoredBox(
                      color: str2color('${peer.id}${peer.platform}', 0x7f)),
                ),
                Center(
                  child: getPlatformImage(peer.platform,
                          size: isPortrait ? 38 : 30)
                      .paddingAll(6),
                ),
                // Saved shared password: a readable badge, not a 6px glyph.
                if (_shouldBuildPasswordIcon(peer))
                  Positioned(
                    top: 3,
                    left: 3,
                    child: Tooltip(
                      message: translate('Password'),
                      child: Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: Colors.black45,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Icon(Icons.key_rounded,
                            size: 9, color: Colors.white),
                      ),
                    ),
                  ),
              ],
            ))),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.background,
              borderRadius: BorderRadius.only(
                topRight: Radius.circular(_tileRadius),
                bottomRight: Radius.circular(_tileRadius),
              ),
            ),
            // Text and the ⋮ button are vertically centred in the tile.
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        getOnline(isPortrait ? 4 : 8, peer.online),
                        Expanded(
                          child: _peerTitle(peer,
                              hasSubtitle: name.isNotEmpty || showNote),
                        ),
                        // Tag colours next to the name (were drawn over the
                        // thumbnail corner).
                        ..._frontN(peer.tags, 4).map((t) => Container(
                              width: 7,
                              height: 7,
                              margin: const EdgeInsets.only(left: 3),
                              decoration: BoxDecoration(
                                color: gFFI.abModel.getCurrentAbTagColor(t),
                                shape: BoxShape.circle,
                              ),
                            )),
                      ]),
                      if (name.isNotEmpty || showNote)
                      Row(
                        children: [
                          Flexible(
                            child: Tooltip(
                              message: name,
                              waitDuration: const Duration(seconds: 1),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  name,
                                  style: isPortrait ? null : greyStyle,
                                  maxLines: isPortrait ? null : 1,
                                  textAlign: TextAlign.start,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                          if (showNote)
                            Expanded(
                              child: Tooltip(
                                message: peer.note,
                                waitDuration: const Duration(seconds: 1),
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    peer.note,
                                    style: isPortrait ? null : greyStyle,
                                    maxLines: isPortrait ? null : 1,
                                    textAlign: TextAlign.start,
                                    overflow: TextOverflow.ellipsis,
                                  ).marginOnly(
                                      left: peerCardTypeFor(widget.tab) ==
                                              PeerUiType.list
                                          ? 32
                                          : 4),
                                ),
                              ),
                            )
                        ],
                      ),
                    ],
                  ),
                ),
                isPortrait
                    ? checkBoxOrActionMorePortrait(peer)
                    : checkBoxOrActionMoreLandscape(peer, isTile: true)
                        .marginOnly(right: 6),
              ],
            ).paddingOnly(left: 10.0),
          ),
        )
      ],
    );
  }

  Widget _buildPeerTile(
      BuildContext context, Peer peer, Rx<BoxDecoration?>? deco) {
    final colors = _frontN(peer.tags, 25)
        .map((e) => gFFI.abModel.getCurrentAbTagColor(e))
        .toList();
    return Tooltip(
      message: !(isDesktop || isWebDesktop)
          ? ''
          : peer.tags.isNotEmpty
              ? '${translate('Tags')}: ${peer.tags.join(', ')}'
              : '',
      child: Stack(children: [
        Obx(
          () => deco == null
              ? makeChild(stateGlobal.isPortrait.isTrue, peer)
              : Container(
                  foregroundDecoration: deco.value,
                  child: makeChild(stateGlobal.isPortrait.isTrue, peer),
                ),
        ),
        if (colors.isNotEmpty && stateGlobal.isPortrait.isTrue)
          Positioned(
            bottom: 8,
            left: 46,
            child: CustomPaint(
              painter: TagPainter(radius: 3, colors: colors),
            ),
          )
      ]),
    );
  }

  Widget _buildPeerCard(
      BuildContext context, Peer peer, Rx<BoxDecoration?> deco) {
    final name = _hostLabel(peer);
    final child = Card(
      color: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      // to-do: memory leak here, more investigation needed.
      // Continious rebuilds of `Obx()` will cause memory leak here.
      // The simple demo does not have this issue.
      child: Obx(
        () => Container(
          foregroundDecoration: deco.value,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(_cardRadius - _borderWidth),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Expanded(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                    PeerWallpaper(
                      peerId: peer.id,
                      fallback: ColoredBox(
                          color: str2color('${peer.id}${peer.platform}', 0x7f)),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(6),
                                child:
                                    getPlatformImage(peer.platform, size: 60),
                              ),
                              Row(
                                children: [
                                  Expanded(
                                    child: Tooltip(
                                      message: name,
                                      waitDuration: const Duration(seconds: 1),
                                      child: Text(
                                        name,
                                        style: const TextStyle(
                                            color: Colors.white70,
                                            fontSize: 12),
                                        maxLines: 1,
                                        textAlign: TextAlign.center,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              if (_showNote(peer))
                                Row(
                                  children: [
                                    Expanded(
                                        child: Tooltip(
                                      message: peer.note,
                                      waitDuration: const Duration(seconds: 1),
                                      child: Text(
                                        peer.note,
                                        style: const TextStyle(
                                            color: Colors.white38,
                                            fontSize: 10),
                                        maxLines: 1,
                                        textAlign: TextAlign.center,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ))
                                  ],
                                ),
                            ],
                          ).paddingOnly(top: 4.0, left: 4.0, right: 4.0),
                        ),
                      ],
                    ),
                    ],
                  ),
                ),
                Container(
                  color: Theme.of(context).colorScheme.background,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                          child: Row(children: [
                        getOnline(8, peer.online),
                        Expanded(child: _peerTitle(peer)),
                      ]).paddingSymmetric(vertical: 8)),
                      checkBoxOrActionMoreLandscape(peer, isTile: false),
                    ],
                  ).paddingSymmetric(horizontal: 12.0),
                )
              ],
            ),
          ),
        ),
      ),
    );

    final colors = _frontN(peer.tags, 25)
        .map((e) => gFFI.abModel.getCurrentAbTagColor(e))
        .toList();
    return Tooltip(
      message: peer.tags.isNotEmpty
          ? '${translate('Tags')}: ${peer.tags.join(', ')}'
          : '',
      child: Stack(children: [
        child,
        if (_shouldBuildPasswordIcon(peer))
          Positioned(
            top: 4,
            left: 12,
            child: Icon(Icons.key, size: 12, color: Colors.white),
          ),
        if (colors.isNotEmpty)
          Positioned(
            top: 4,
            right: 12,
            child: CustomPaint(
              painter: TagPainter(radius: 4, colors: colors),
            ),
          )
      ]),
    );
  }

  List _frontN<T>(List list, int n) {
    if (list.length <= n) {
      return list;
    } else {
      return list.sublist(0, n);
    }
  }

  Widget checkBoxOrActionMorePortrait(Peer peer) {
    final PeerTabModel peerTabModel = Provider.of(context);
    final selected = peerTabModel.isPeerSelected(peer.id);
    if (peerTabModel.multiSelectionMode) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: selected
            ? Icon(
                Icons.check_box,
                color: MyTheme.accent,
              )
            : Icon(Icons.check_box_outline_blank),
      );
    } else {
      return InkWell(
          child: const Padding(
              padding: EdgeInsets.all(12), child: Icon(Icons.more_vert)),
          onTapDown: (e) {
            final x = e.globalPosition.dx;
            final y = e.globalPosition.dy;
            _menuPos = RelativeRect.fromLTRB(x, y, x, y);
          },
          onTap: () {
            _showPeerMenu(peer.id);
          });
    }
  }

  Widget checkBoxOrActionMoreLandscape(Peer peer, {required bool isTile}) {
    final PeerTabModel peerTabModel = Provider.of(context);
    final selected = peerTabModel.isPeerSelected(peer.id);
    if (peerTabModel.multiSelectionMode) {
      final accent = isTile && isMotrixShell
          ? Theme.of(context).colorScheme.primary
          : MyTheme.accent;
      final icon = selected
          ? Icon(Icons.check_box, color: accent)
          : Icon(Icons.check_box_outline_blank);
      bool last = peerTabModel.isShiftDown && peer.id == peerTabModel.lastId;
      double right = isTile ? 4 : 0;
      if (last) {
        return Container(
          decoration:
              BoxDecoration(border: Border.all(color: accent, width: 1)),
          child: icon,
        ).marginOnly(right: right);
      } else {
        return icon.marginOnly(right: right);
      }
    } else {
      return _actionMore(peer, compact: isTile && isMotrixShell);
    }
  }

  Widget _actionMore(Peer peer, {required bool compact}) {
    if (compact) {
      return MotrixPeerMenuButton(
        tooltip: translate('More'),
        onOpen: (position) {
          _menuPos = position;
          _showPeerMenu(peer.id);
        },
      );
    }
    return Listener(
      onPointerDown: (e) {
        final x = e.position.dx;
        final y = e.position.dy;
        _menuPos = RelativeRect.fromLTRB(x, y, x, y);
      },
      onPointerUp: (_) => _showPeerMenu(peer.id),
      child: build_more(context, size: isMotrixShell ? 34 : 28),
    );
  }

  bool _shouldBuildPasswordIcon(Peer peer) {
    if (gFFI.peerTabModel.currentTab != PeerTabIndex.ab.index) return false;
    if (gFFI.abModel.current.isPersonal()) return false;
    return peer.password.isNotEmpty;
  }

  /// Show the peer menu and handle user's choice.
  /// User might remove the peer or send a file to the peer.
  void _showPeerMenu(String id) async {
    await mod_menu.showMenu(
      context: context,
      position: _menuPos,
      items: await super.widget.popupMenuEntryBuilder(context),
      elevation: 8,
    );
  }

  @override
  bool get wantKeepAlive => true;
}

// Keep connection parameters out of displayed IDs and tooltips.
String _displayId(Peer peer) => formatID(peer.id.split('?').first);

class _MotrixPeerBody extends StatelessWidget {
  final Peer peer;
  final PeerUiType type;
  final String host;
  final bool showNote;
  final bool showKey;
  final Widget action;

  const _MotrixPeerBody({
    required this.peer,
    required this.type,
    required this.host,
    required this.showNote,
    required this.showKey,
    required this.action,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final id = _displayId(peer);
    final title = _MotrixPeerTitle(peer.alias.isEmpty ? id : peer.alias);
    final hasId = peer.alias.isNotEmpty && id.isNotEmpty && peer.alias != id;
    final details = [
      if (host.isNotEmpty) host,
      if (showNote) peer.note,
    ];
    final secondary = _detailStyle(theme);
    Widget detail(String value) => Tooltip(
          message: value,
          child: Text(value,
              style: secondary, maxLines: 1, overflow: TextOverflow.ellipsis),
        );

    final tags = _motrixTags(context, peer);
    final badge = _badge(theme);
    final identifier = detail(hasId ? 'ID  $id' : peer.platform);
    if (type == PeerUiType.grid) {
      return Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              badge,
              const SizedBox(width: 12),
              Expanded(child: identifier),
              action,
            ]),
            const Spacer(),
            title,
            const SizedBox(height: 4),
            Row(children: [
              Expanded(child: detail(details.join(' · '))),
              tags,
            ]),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(left: 10, right: 8),
      child: LayoutBuilder(builder: (context, bounds) {
        final wide = type == PeerUiType.list &&
            bounds.maxWidth >= 40 * MediaQuery.textScalerOf(context).scale(14);
        final info = details.isEmpty && hasId ? [id] : details;
        return Row(children: [
          badge,
          const SizedBox(width: 12),
          if (wide) ...[
            Expanded(flex: 4, child: title),
            const SizedBox(width: 16),
            Expanded(
              flex: 3,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: details.map(detail).toList(),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(flex: 2, child: identifier),
            SizedBox(
              width: 52,
              child: Align(alignment: Alignment.centerRight, child: tags),
            ),
          ] else
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  title,
                  if (info.isNotEmpty || peer.tags.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Row(children: [
                      for (final value in info)
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: detail(value),
                          ),
                        ),
                      tags,
                    ]),
                  ],
                ],
              ),
            ),
          const SizedBox(width: 6),
          action,
        ]);
      }),
    );
  }

  Widget _badge(ThemeData theme) {
    final background = theme.brightness == Brightness.dark
        ? const Color(0xFF37494A)
        : const Color(0xFF586D70);
    return SizedBox.square(
      dimension: 40,
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: PeerWallpaper(
              peerId: peer.id,
              fallback: ColoredBox(color: background),
            ),
          ),
        ),
        Center(child: getPlatformImage(peer.platform, size: 21)),
        Positioned(
          bottom: -3,
          right: -3,
          child: DecoratedBox(
            decoration:
                BoxDecoration(color: theme.cardColor, shape: BoxShape.circle),
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: getOnline(0, peer.online),
            ),
          ),
        ),
        if (showKey)
          Positioned(
            left: -3,
            top: -3,
            child: Tooltip(
              message: translate('Password'),
              child: CircleAvatar(
                radius: 8,
                backgroundColor: theme.cardColor,
                child: Icon(Icons.key_rounded,
                    size: 13, color: theme.colorScheme.onSurface),
              ),
            ),
          ),
      ]),
    );
  }
}

Widget _motrixTags(BuildContext context, Peer peer, {bool compact = false}) {
  final tags = peer.tags;
  if (tags.isEmpty) return const SizedBox.shrink();
  return Tooltip(
    message: '${translate('Tags')}: ${tags.join(', ')}',
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 48),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final tag in tags.take(2))
            Container(
              width: 7,
              height: 7,
              margin: const EdgeInsets.fromLTRB(4, 4, 0, 4),
              decoration: BoxDecoration(
                color: gFFI.abModel.getCurrentAbTagColor(tag),
                shape: BoxShape.circle,
              ),
            ),
          if (tags.length > 2)
            Text(' +${tags.length - 2}',
                style: _detailStyle(Theme.of(context), compact: compact)),
        ]),
      ),
    ),
  );
}

TextStyle? _detailStyle(ThemeData theme, {bool compact = false}) =>
    theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurface.withOpacity(.72),
      fontSize: compact ? 11.5 : null,
      height: 1.2,
    );

/// A compact Motrix device tile. The parent supplies permitted details and
/// actions, so the tile can render independently of the connection service.
class MotrixPeerTile extends StatefulWidget {
  final Peer peer;
  final String details;
  final String statusLabel;
  final String? passwordLabel;
  final bool selected;
  final Widget? tags;
  final Widget action;
  final VoidCallback onSelect;
  final VoidCallback? onConnect;

  const MotrixPeerTile({
    super.key,
    required this.peer,
    required this.details,
    required this.statusLabel,
    this.passwordLabel,
    required this.selected,
    this.tags,
    required this.action,
    required this.onSelect,
    required this.onConnect,
  });

  @override
  State<MotrixPeerTile> createState() => _MotrixPeerTileState();
}

class _MotrixPeerTileState extends State<MotrixPeerTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final base =
        _hovered ? homeHoverFillColor(context) : homeFillColor(context);
    final fill = widget.selected
        ? Color.alphaBlend(accent.withOpacity(.14), base)
        : base;
    return Semantics(
      selected: widget.selected,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(21),
            border: Border.all(
              color: widget.selected
                  ? accent
                  : _hovered
                      ? accent.withOpacity(.55)
                      : Colors.transparent,
            ),
          ),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onSelect,
            onLongPress: widget.onSelect,
            child:
                Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Expanded(child: _identity(theme, fill)),
              SizedBox(
                  width: 30,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: widget.action,
                  )),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _identity(ThemeData theme, Color fill) {
    final id = _displayId(widget.peer);
    final title = widget.peer.alias.isEmpty ? id : widget.peer.alias;
    final subtitle =
        widget.details.isEmpty && title != id ? id : widget.details;
    // Keep double-click detection off the menu so it opens immediately.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTap: widget.onConnect,
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(width: 4),
        Center(child: _deviceBadge(theme, id, fill)),
        const SizedBox(width: 9),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3.5),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  message: title,
                  excludeFromSemantics: true,
                  child: Text(
                    title.replaceAll(RegExp(r'[\r\n]+'), ' '),
                    softWrap: true,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                ),
                if (subtitle.isNotEmpty || widget.tags != null) ...[
                  const SizedBox(height: 1),
                  Row(children: [
                    if (subtitle.isNotEmpty)
                      Expanded(
                        child: Tooltip(
                          message: subtitle,
                          child: Text(subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: _detailStyle(theme, compact: true)),
                        ),
                      ),
                    if (widget.tags != null) widget.tags!,
                  ]),
                ],
              ],
            ),
          ),
        ),
      ]),
    );
  }

  Widget _deviceBadge(ThemeData theme, String id, Color fill) {
    // Keep a device's colour stable when the book is filtered or sorted.
    const palette = [
      Color(0xFF4388B6),
      Color(0xFF7F75A9),
      Color(0xFF519984),
      Color(0xFFB78356),
      Color(0xFF6482B8),
      Color(0xFF4B969D),
      Color(0xFFB66D76),
      Color(0xFF6E90A3),
      Color(0xFF9981B8),
      Color(0xFF55909C),
      Color(0xFF688E5E),
      Color(0xFFBE8557),
    ];
    final color = palette[str2color(id).value % palette.length];
    final online = widget.peer.online;
    return SizedBox.square(
      dimension: 32,
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child:
                Center(child: getPlatformImage(widget.peer.platform, size: 18)),
          ),
        ),
        PositionedDirectional(
          bottom: -2,
          end: -2,
          child: Tooltip(
            message: widget.statusLabel,
            child: DecoratedBox(
              decoration: BoxDecoration(color: fill, shape: BoxShape.circle),
              child: Padding(
                padding: const EdgeInsets.all(1),
                child: Icon(
                  online
                      ? Icons.check_circle_rounded
                      : Icons.remove_circle_outline,
                  size: 13,
                  color: online
                      ? (theme.brightness == Brightness.dark
                          ? Colors.greenAccent
                          : const Color(0xFF18835F))
                      : theme.colorScheme.onSurface.withOpacity(.62),
                ),
              ),
            ),
          ),
        ),
        if (widget.passwordLabel != null)
          PositionedDirectional(
            top: -1,
            start: -1,
            child: Tooltip(
              message: widget.passwordLabel!,
              child: CircleAvatar(
                radius: 7,
                backgroundColor: fill,
                child: Icon(Icons.key_rounded,
                    size: 11, color: theme.colorScheme.onSurface),
              ),
            ),
          ),
      ]),
    );
  }
}

class _MotrixPeerTitle extends StatelessWidget {
  final String title;
  static const maxLines = 2;

  const _MotrixPeerTitle(this.title);

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.titleSmall?.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          height: 1.2,
        );
    // Let machine names wrap between components without changing the alias.
    final text =
        title.replaceAll(RegExp(r'[\r\n]+'), ' ').replaceAll('_', '_\u200B');
    return Tooltip(
      message: title,
      excludeFromSemantics: true,
      child: Semantics(
        label: title,
        excludeSemantics: true,
        child: LayoutBuilder(builder: (context, bounds) {
          // Use natural wrapping first. On very long names keep the identifying
          // suffix on the last line, including domain suffixes and digits.
          final painter = TextPainter(
            text: TextSpan(text: text, style: style),
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
            maxLines: maxLines,
          )..layout(maxWidth: bounds.maxWidth);
          final overflow = painter.didExceedMaxLines;
          final cut = overflow
              ? painter.getLineBoundary(const TextPosition(offset: 0)).end
              : 0;
          painter.dispose();
          if (!overflow) {
            return Text(text,
                style: style,
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis);
          }
          final last = text.substring(cut).trimLeft().replaceAll('\u200B', '');
          final suffix = last.characters.takeLast(7).toString();
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (cut > 0)
                Text(text.substring(0, cut), style: style, maxLines: 1),
              Row(children: [
                Flexible(
                  child: Text(last.substring(0, last.length - suffix.length),
                      maxLines: 1,
                      style: style,
                      overflow: TextOverflow.ellipsis),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: bounds.maxWidth * 0.65),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(suffix, style: style),
                  ),
                ),
              ]),
            ],
          );
        }),
      ),
    );
  }
}

abstract class BasePeerCard extends StatelessWidget {
  final Peer peer;
  final PeerTabIndex tab;
  final EdgeInsets? menuPadding;

  BasePeerCard(
      {required this.peer, required this.tab, this.menuPadding, Key? key})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    return _PeerCard(
      peer: peer,
      tab: tab,
      connect: (BuildContext context, String id) =>
          connectInPeerTab(context, peer, tab),
      popupMenuEntryBuilder: _buildPopupMenuEntry,
    );
  }

  Future<List<mod_menu.PopupMenuEntry<String>>> _buildPopupMenuEntry(
          BuildContext context) async =>
      (await _buildMenuItems(context))
          .map((e) => e.build(
              context,
              const MenuConfig(
                  commonColor: CustomPopupMenuTheme.commonColor,
                  height: CustomPopupMenuTheme.height,
                  dividerHeight: CustomPopupMenuTheme.dividerHeight)))
          .expand((i) => i)
          .toList();

  @protected
  Future<List<MenuEntryBase<String>>> _buildMenuItems(BuildContext context);

  MenuEntryBase<String> _connectCommonAction(
    BuildContext context,
    String title, {
    bool isFileTransfer = false,
    bool isViewCamera = false,
    bool isTcpTunneling = false,
    bool isRDP = false,
    bool isTerminal = false,
    bool isTerminalRunAsAdmin = false,
  }) {
    return MenuEntryButton<String>(
      childBuilder: (TextStyle? style) => Text(
        title,
        style: style,
      ),
      proc: () {
        if (isTerminalRunAsAdmin) {
          setEnvTerminalAdmin();
        }
        connectInPeerTab(
          context,
          peer,
          tab,
          isFileTransfer: isFileTransfer,
          isViewCamera: isViewCamera,
          isTcpTunneling: isTcpTunneling,
          isRDP: isRDP,
          isTerminal: isTerminal || isTerminalRunAsAdmin,
        );
      },
      padding: menuPadding,
      dismissOnClicked: true,
    );
  }

  @protected
  MenuEntryBase<String> _connectAction(BuildContext context) {
    return _connectCommonAction(
      context,
      (peer.alias.isEmpty
          ? translate('Connect')
          : '${translate('Connect')} ${peer.alias}'),
    );
  }

  @protected
  MenuEntryBase<String> _transferFileAction(BuildContext context) {
    return _connectCommonAction(
      context,
      translate('Transfer file'),
      isFileTransfer: true,
    );
  }

  @protected
  MenuEntryBase<String> _viewCameraAction(BuildContext context) {
    return _connectCommonAction(
      context,
      translate('View camera'),
      isViewCamera: true,
    );
  }

  @protected
  MenuEntryBase<String> _terminalAction(BuildContext context) {
    return _connectCommonAction(
      context,
      '${translate('Terminal')} (beta)',
      isTerminal: true,
    );
  }

  @protected
  MenuEntryBase<String> _terminalRunAsAdminAction(BuildContext context) {
    return _connectCommonAction(
      context,
      '${translate('Terminal (Run as administrator)')} (beta)',
      isTerminalRunAsAdmin: true,
    );
  }

  @protected
  MenuEntryBase<String> _tcpTunnelingAction(BuildContext context) {
    return _connectCommonAction(
      context,
      translate('TCP tunneling'),
      isTcpTunneling: true,
    );
  }

  @protected
  MenuEntryBase<String> _rdpAction(BuildContext context, String id) {
    return MenuEntryButton<String>(
      childBuilder: (TextStyle? style) => Container(
          alignment: AlignmentDirectional.center,
          height: CustomPopupMenuTheme.height,
          child: Row(
            children: [
              Text(
                translate('RDP'),
                style: style,
              ),
              Expanded(
                  child: Align(
                alignment: Alignment.centerRight,
                child: Transform.scale(
                    scale: 0.8,
                    child: IconButton(
                      icon: const Icon(Icons.edit),
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        if (Navigator.canPop(context)) {
                          Navigator.pop(context);
                        }
                        _rdpDialog(id);
                      },
                    )),
              ))
            ],
          )),
      proc: () {
        connectInPeerTab(context, peer, tab, isRDP: true);
      },
      padding: menuPadding,
      dismissOnClicked: true,
    );
  }

  @protected
  MenuEntryBase<String> _wolAction(String id) {
    return MenuEntryButton<String>(
      childBuilder: (TextStyle? style) => Text(
        translate('WOL'),
        style: style,
      ),
      proc: () {
        bind.mainWol(id: id);
      },
      padding: menuPadding,
      dismissOnClicked: true,
    );
  }

  /// Only available on Windows.
  @protected
  MenuEntryBase<String> _createShortCutAction(String id) {
    return MenuEntryButton<String>(
      childBuilder: (TextStyle? style) => Text(
        translate('Create desktop shortcut'),
        style: style,
      ),
      proc: () {
        bind.mainCreateShortcut(id: id);
        showToast(translate('Successful'));
      },
      padding: menuPadding,
      dismissOnClicked: true,
    );
  }

  Future<MenuEntryBase<String>> _openNewConnInAction(
      String id, String label, String key) async {
    return MenuEntrySwitch<String>(
      switchType: SwitchType.scheckbox,
      text: translate(label),
      getter: () async => mainGetPeerBoolOptionSync(id, key),
      setter: (bool v) async {
        await bind.mainSetPeerOption(
            id: id, key: key, value: bool2option(key, v));
        showToast(translate('Successful'));
      },
      padding: menuPadding,
      dismissOnClicked: true,
    );
  }

  _openInTabsAction(String id) async =>
      await _openNewConnInAction(id, 'Open in New Tab', kOptionOpenInTabs);

  _openInWindowsAction(String id) async => await _openNewConnInAction(
      id, 'Open in new window', kOptionOpenInWindows);

  // ignore: unused_element
  _openNewConnInOptAction(String id) async =>
      mainGetLocalBoolOptionSync(kOptionOpenNewConnInTabs)
          ? await _openInWindowsAction(id)
          : await _openInTabsAction(id);

  @protected
  Future<bool> _isForceAlwaysRelay(String id) async {
    return option2bool(kOptionForceAlwaysRelay,
        (await bind.mainGetPeerOption(id: id, key: kOptionForceAlwaysRelay)));
  }

  @protected
  Future<MenuEntryBase<String>> _forceAlwaysRelayAction(String id) async {
    return MenuEntrySwitch<String>(
      switchType: SwitchType.scheckbox,
      text: translate('Always connect via relay'),
      getter: () async {
        return await _isForceAlwaysRelay(id);
      },
      setter: (bool v) async {
        await bind.mainSetPeerOption(
            id: id,
            key: kOptionForceAlwaysRelay,
            value: bool2option(kOptionForceAlwaysRelay, v));
        showToast(translate('Successful'));
      },
      padding: menuPadding,
      dismissOnClicked: true,
    );
  }

  @protected
  MenuEntryBase<String> _renameAction(String id) {
    return MenuEntryButton<String>(
      childBuilder: (TextStyle? style) => Text(
        translate('Rename'),
        style: style,
      ),
      proc: () async {
        String oldName = await _getAlias(id);
        renameDialog(
            oldName: oldName,
            onSubmit: (String newName) async {
              if (newName != oldName) {
                if (tab == PeerTabIndex.ab) {
                  await gFFI.abModel.changeAlias(id: id, alias: newName);
                  await bind.mainSetPeerAlias(id: id, alias: newName);
                } else {
                  await bind.mainSetPeerAlias(id: id, alias: newName);
                  showToast(translate('Successful'));
                  _update();
                }
              }
            });
      },
      padding: menuPadding,
      dismissOnClicked: true,
    );
  }

  @protected
  MenuEntryBase<String> _removeAction(String id) {
    return MenuEntryButton<String>(
      childBuilder: (TextStyle? style) => Row(
        children: [
          Text(
            translate('Delete'),
            style: style?.copyWith(color: Colors.red),
          ),
          Expanded(
              child: Align(
            alignment: Alignment.centerRight,
            child: Transform.scale(
              scale: 0.8,
              child: Icon(Icons.delete_forever, color: Colors.red),
            ),
          ).marginOnly(right: 4)),
        ],
      ),
      proc: () {
        onSubmit() async {
          switch (tab) {
            case PeerTabIndex.recent:
              await bind.mainRemovePeer(id: id);
              bind.mainLoadRecentPeers();
              break;
            case PeerTabIndex.fav:
              final favs = (await bind.mainGetFav()).toList();
              if (favs.remove(id)) {
                await bind.mainStoreFav(favs: favs);
                bind.mainLoadFavPeers();
              }
              break;
            case PeerTabIndex.lan:
              await bind.mainRemoveDiscovered(id: id);
              bind.mainLoadLanPeers();
              break;
            case PeerTabIndex.ab:
              await gFFI.abModel.deletePeers([id]);
              break;
            case PeerTabIndex.group:
              break;
          }
          if (tab != PeerTabIndex.ab) {
            showToast(translate('Successful'));
          }
        }

        deleteConfirmDialog(onSubmit,
            '${translate('Delete')} "${peer.alias.isEmpty ? formatID(peer.id) : peer.alias}"?');
      },
      padding: menuPadding,
      dismissOnClicked: true,
    );
  }

  @protected
  MenuEntryBase<String> _unrememberPasswordAction(String id) {
    return MenuEntryButton<String>(
      childBuilder: (TextStyle? style) => Text(
        translate('Forget Password'),
        style: style,
      ),
      proc: () async {
        bool succ = await gFFI.abModel.changePersonalHashPassword(id, '');
        await bind.mainForgetPassword(id: id);
        if (succ) {
          showToast(translate('Successful'));
        } else {
          if (tab.index == PeerTabIndex.ab.index) {
            BotToast.showText(
                contentColor: Colors.red, text: translate("Failed"));
          }
        }
      },
      padding: menuPadding,
      dismissOnClicked: true,
    );
  }

  @protected
  MenuEntryBase<String> _addFavAction(String id) {
    return MenuEntryButton<String>(
      childBuilder: (TextStyle? style) => Row(
        children: [
          Text(
            translate('Add to Favorites'),
            style: style,
          ),
          Expanded(
              child: Align(
            alignment: Alignment.centerRight,
            child: Transform.scale(
              scale: 0.8,
              child: Icon(Icons.star_outline),
            ),
          ).marginOnly(right: 4)),
        ],
      ),
      proc: () {
        () async {
          final favs = (await bind.mainGetFav()).toList();
          if (!favs.contains(id)) {
            favs.add(id);
            await bind.mainStoreFav(favs: favs);
          }
          showToast(translate('Successful'));
        }();
      },
      padding: menuPadding,
      dismissOnClicked: true,
    );
  }

  @protected
  MenuEntryBase<String> _rmFavAction(
      String id, Future<void> Function() reloadFunc) {
    return MenuEntryButton<String>(
      childBuilder: (TextStyle? style) => Row(
        children: [
          Text(
            translate('Remove from Favorites'),
            style: style,
          ),
          Expanded(
              child: Align(
            alignment: Alignment.centerRight,
            child: Transform.scale(
              scale: 0.8,
              child: Icon(Icons.star),
            ),
          ).marginOnly(right: 4)),
        ],
      ),
      proc: () {
        () async {
          final favs = (await bind.mainGetFav()).toList();
          if (favs.remove(id)) {
            await bind.mainStoreFav(favs: favs);
            await reloadFunc();
          }
          showToast(translate('Successful'));
        }();
      },
      padding: menuPadding,
      dismissOnClicked: true,
    );
  }

  @protected
  MenuEntryBase<String> _addToAb(Peer peer) {
    return MenuEntryButton<String>(
      childBuilder: (TextStyle? style) => Text(
        translate('Add to address book'),
        style: style,
      ),
      proc: () {
        () async {
          addPeersToAbDialog([Peer.copy(peer)]);
        }();
      },
      padding: menuPadding,
      dismissOnClicked: true,
    );
  }

  @protected
  Future<String> _getAlias(String id) async =>
      await bind.mainGetPeerOption(id: id, key: 'alias');

  @protected
  void _update();
}

class RecentPeerCard extends BasePeerCard {
  RecentPeerCard({required Peer peer, EdgeInsets? menuPadding, Key? key})
      : super(
            peer: peer,
            tab: PeerTabIndex.recent,
            menuPadding: menuPadding,
            key: key);

  @override
  Future<List<MenuEntryBase<String>>> _buildMenuItems(
      BuildContext context) async {
    final List<MenuEntryBase<String>> menuItems = [
      _connectAction(context),
      _transferFileAction(context),
      _viewCameraAction(context),
      _terminalAction(context),
    ];

    if (peer.platform == kPeerPlatformWindows) {
      menuItems.add(_terminalRunAsAdminAction(context));
    }

    final List favs = (await bind.mainGetFav()).toList();

    if (isDesktop && peer.platform != kPeerPlatformAndroid) {
      menuItems.add(_tcpTunnelingAction(context));
    }
    // menuItems.add(await _openNewConnInOptAction(peer.id));
    if (!isWeb) {
      menuItems.add(await _forceAlwaysRelayAction(peer.id));
    }
    if (isWindows && peer.platform == kPeerPlatformWindows) {
      menuItems.add(_rdpAction(context, peer.id));
    }
    if (isWindows) {
      menuItems.add(_createShortCutAction(peer.id));
    }
    menuItems.add(MenuEntryDivider());
    if (isMobile || isDesktop || isWebDesktop) {
      menuItems.add(_renameAction(peer.id));
    }
    if (await bind.mainPeerHasPassword(id: peer.id)) {
      menuItems.add(_unrememberPasswordAction(peer.id));
    }

    if (!favs.contains(peer.id)) {
      menuItems.add(_addFavAction(peer.id));
    } else {
      menuItems.add(_rmFavAction(peer.id, () async {}));
    }

    if (gFFI.userModel.userName.isNotEmpty) {
      menuItems.add(_addToAb(peer));
    }

    menuItems.add(MenuEntryDivider());
    menuItems.add(_removeAction(peer.id));
    return menuItems;
  }

  @protected
  @override
  void _update() => bind.mainLoadRecentPeers();
}

class FavoritePeerCard extends BasePeerCard {
  FavoritePeerCard({required Peer peer, EdgeInsets? menuPadding, Key? key})
      : super(
            peer: peer,
            tab: PeerTabIndex.fav,
            menuPadding: menuPadding,
            key: key);

  @override
  Future<List<MenuEntryBase<String>>> _buildMenuItems(
      BuildContext context) async {
    final List<MenuEntryBase<String>> menuItems = [
      _connectAction(context),
      _transferFileAction(context),
      _viewCameraAction(context),
      _terminalAction(context),
    ];

    if (peer.platform == kPeerPlatformWindows) {
      menuItems.add(_terminalRunAsAdminAction(context));
    }

    if (isDesktop && peer.platform != kPeerPlatformAndroid) {
      menuItems.add(_tcpTunnelingAction(context));
    }
    // menuItems.add(await _openNewConnInOptAction(peer.id));
    if (!isWeb) {
      menuItems.add(await _forceAlwaysRelayAction(peer.id));
    }
    if (isWindows && peer.platform == kPeerPlatformWindows) {
      menuItems.add(_rdpAction(context, peer.id));
    }
    if (isWindows) {
      menuItems.add(_createShortCutAction(peer.id));
    }
    menuItems.add(MenuEntryDivider());
    if (isMobile || isDesktop || isWebDesktop) {
      menuItems.add(_renameAction(peer.id));
    }
    if (await bind.mainPeerHasPassword(id: peer.id)) {
      menuItems.add(_unrememberPasswordAction(peer.id));
    }
    menuItems.add(_rmFavAction(peer.id, () async {
      await bind.mainLoadFavPeers();
    }));

    if (gFFI.userModel.userName.isNotEmpty) {
      menuItems.add(_addToAb(peer));
    }

    menuItems.add(MenuEntryDivider());
    menuItems.add(_removeAction(peer.id));
    return menuItems;
  }

  @protected
  @override
  void _update() => bind.mainLoadFavPeers();
}

class DiscoveredPeerCard extends BasePeerCard {
  DiscoveredPeerCard({required Peer peer, EdgeInsets? menuPadding, Key? key})
      : super(
            peer: peer,
            tab: PeerTabIndex.lan,
            menuPadding: menuPadding,
            key: key);

  @override
  Future<List<MenuEntryBase<String>>> _buildMenuItems(
      BuildContext context) async {
    final List<MenuEntryBase<String>> menuItems = [
      _connectAction(context),
      _transferFileAction(context),
      _viewCameraAction(context),
      _terminalAction(context),
    ];

    if (peer.platform == kPeerPlatformWindows) {
      menuItems.add(_terminalRunAsAdminAction(context));
    }

    final List favs = (await bind.mainGetFav()).toList();

    if (isDesktop && peer.platform != kPeerPlatformAndroid) {
      menuItems.add(_tcpTunnelingAction(context));
    }
    // menuItems.add(await _openNewConnInOptAction(peer.id));
    if (!isWeb) {
      menuItems.add(await _forceAlwaysRelayAction(peer.id));
    }
    if (isWindows && peer.platform == kPeerPlatformWindows) {
      menuItems.add(_rdpAction(context, peer.id));
    }
    menuItems.add(_wolAction(peer.id));
    if (isWindows) {
      menuItems.add(_createShortCutAction(peer.id));
    }

    if (!favs.contains(peer.id)) {
      menuItems.add(_addFavAction(peer.id));
    } else {
      menuItems.add(_rmFavAction(peer.id, () async {}));
    }

    if (gFFI.userModel.userName.isNotEmpty) {
      menuItems.add(_addToAb(peer));
    }

    menuItems.add(MenuEntryDivider());
    menuItems.add(_removeAction(peer.id));
    return menuItems;
  }

  @protected
  @override
  void _update() => bind.mainLoadLanPeers();
}

class AddressBookPeerCard extends BasePeerCard {
  AddressBookPeerCard({required Peer peer, EdgeInsets? menuPadding, Key? key})
      : super(
            peer: peer,
            tab: PeerTabIndex.ab,
            menuPadding: menuPadding,
            key: key);

  @override
  Future<List<MenuEntryBase<String>>> _buildMenuItems(
      BuildContext context) async {
    final List<MenuEntryBase<String>> menuItems = [
      _connectAction(context),
      _transferFileAction(context),
      _viewCameraAction(context),
      _terminalAction(context),
    ];

    if (peer.platform == kPeerPlatformWindows) {
      menuItems.add(_terminalRunAsAdminAction(context));
    }

    if (isDesktop && peer.platform != kPeerPlatformAndroid) {
      menuItems.add(_tcpTunnelingAction(context));
    }
    // menuItems.add(await _openNewConnInOptAction(peer.id));
    if (!isWeb) {
      menuItems.add(await _forceAlwaysRelayAction(peer.id));
    }
    if (isWindows && peer.platform == kPeerPlatformWindows) {
      menuItems.add(_rdpAction(context, peer.id));
    }
    if (isWindows) {
      menuItems.add(_createShortCutAction(peer.id));
    }
    if (gFFI.abModel.current.canWrite()) {
      menuItems.add(MenuEntryDivider());
      if (isMobile || isDesktop || isWebDesktop) {
        menuItems.add(_renameAction(peer.id));
      }
      if (gFFI.abModel.current.isPersonal() && peer.hash.isNotEmpty) {
        menuItems.add(_unrememberPasswordAction(peer.id));
      }
      if (!gFFI.abModel.current.isPersonal()) {
        menuItems.add(_changeSharedAbPassword());
      }
      if (gFFI.abModel.currentAbTags.isNotEmpty) {
        menuItems.add(_editTagAction(peer.id));
      }
      menuItems.add(_editNoteAction(peer.id));
    }
    final addressbooks = gFFI.abModel.addressBooksCanWrite();
    if (gFFI.peerTabModel.currentTab == PeerTabIndex.ab.index) {
      addressbooks.remove(gFFI.abModel.currentName.value);
    }
    if (addressbooks.isNotEmpty) {
      menuItems.add(_addToAb(peer));
    }
    menuItems.add(_existIn());
    if (gFFI.abModel.current.canWrite()) {
      menuItems.add(MenuEntryDivider());
      menuItems.add(_removeAction(peer.id));
    }
    return menuItems;
  }

  // address book does not need to update
  @protected
  @override
  void _update() =>
      {}; //gFFI.abModel.pullAb(force: ForcePullAb.current, quiet: true);

  @protected
  MenuEntryBase<String> _editTagAction(String id) {
    return MenuEntryButton<String>(
      childBuilder: (TextStyle? style) => Text(
        translate('Edit Tag'),
        style: style,
      ),
      proc: () {
        editAbTagDialog(gFFI.abModel.getPeerTags(id), (selectedTag) async {
          await gFFI.abModel.changeTagForPeers([id], selectedTag);
        });
      },
      padding: super.menuPadding,
      dismissOnClicked: true,
    );
  }

  @protected
  MenuEntryBase<String> _editNoteAction(String id) {
    return MenuEntryButton<String>(
      childBuilder: (TextStyle? style) => Text(
        translate('Edit note'),
        style: style,
      ),
      proc: () {
        editAbPeerNoteDialog(id);
      },
      padding: super.menuPadding,
      dismissOnClicked: true,
    );
  }

  @protected
  @override
  Future<String> _getAlias(String id) async =>
      gFFI.abModel.find(id)?.alias ?? '';

  MenuEntryBase<String> _changeSharedAbPassword() {
    return MenuEntryButton<String>(
      childBuilder: (TextStyle? style) => Text(
        translate(
            peer.password.isEmpty ? 'Set shared password' : 'Change Password'),
        style: style,
      ),
      proc: () {
        setSharedAbPasswordDialog(gFFI.abModel.currentName.value, peer);
      },
      padding: super.menuPadding,
      dismissOnClicked: true,
    );
  }

  MenuEntryBase<String> _existIn() {
    final names = gFFI.abModel.idExistIn(peer.id);
    final text = names.join(', ');
    return MenuEntryButton<String>(
      childBuilder: (TextStyle? style) => Text(
        translate('Exist in'),
        style: style,
      ),
      proc: () {
        gFFI.dialogManager.show((setState, close, context) {
          return CustomAlertDialog(
            title: Text(translate('Exist in')),
            content: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Text(text)]),
            actions: [
              dialogButton(
                "OK",
                icon: Icon(Icons.done_rounded),
                onPressed: close,
              ),
            ],
            onSubmit: close,
            onCancel: close,
          );
        });
      },
      padding: super.menuPadding,
      dismissOnClicked: true,
    );
  }
}

class MyGroupPeerCard extends BasePeerCard {
  MyGroupPeerCard({required Peer peer, EdgeInsets? menuPadding, Key? key})
      : super(
            peer: peer,
            tab: PeerTabIndex.group,
            menuPadding: menuPadding,
            key: key);

  @override
  Future<List<MenuEntryBase<String>>> _buildMenuItems(
      BuildContext context) async {
    final List<MenuEntryBase<String>> menuItems = [
      _connectAction(context),
      _transferFileAction(context),
      _viewCameraAction(context),
      _terminalAction(context),
    ];

    if (peer.platform == kPeerPlatformWindows) {
      menuItems.add(_terminalRunAsAdminAction(context));
    }

    if (isDesktop && peer.platform != kPeerPlatformAndroid) {
      menuItems.add(_tcpTunnelingAction(context));
    }
    // menuItems.add(await _openNewConnInOptAction(peer.id));
    if (!isWeb) {
      menuItems.add(await _forceAlwaysRelayAction(peer.id));
    }
    if (isWindows && peer.platform == kPeerPlatformWindows) {
      menuItems.add(_rdpAction(context, peer.id));
    }
    if (isWindows) {
      menuItems.add(_createShortCutAction(peer.id));
    }
    // menuItems.add(MenuEntryDivider());
    // menuItems.add(_renameAction(peer.id));
    // if (await bind.mainPeerHasPassword(id: peer.id)) {
    //   menuItems.add(_unrememberPasswordAction(peer.id));
    // }
    if (gFFI.userModel.userName.isNotEmpty) {
      menuItems.add(_addToAb(peer));
    }
    return menuItems;
  }

  @protected
  @override
  void _update() => gFFI.groupModel.pull();
}

void _rdpDialog(String id) async {
  final maxLength = bind.mainMaxEncryptLen();
  final port = await bind.mainGetPeerOption(id: id, key: 'rdp_port');
  final username = await bind.mainGetPeerOption(id: id, key: 'rdp_username');
  final portController = TextEditingController(text: port);
  final userController = TextEditingController(text: username);
  final passwordController = TextEditingController(
      text: await bind.mainGetPeerOption(id: id, key: 'rdp_password'));
  RxBool secure = true.obs;

  gFFI.dialogManager.show((setState, close, context) {
    submit() async {
      String port = portController.text.trim();
      String username = userController.text;
      String password = passwordController.text;
      await bind.mainSetPeerOption(id: id, key: 'rdp_port', value: port);
      await bind.mainSetPeerOption(
          id: id, key: 'rdp_username', value: username);
      await bind.mainSetPeerOption(
          id: id, key: 'rdp_password', value: password);
      showToast(translate('Successful'));
      close();
    }

    return CustomAlertDialog(
      title: Text(translate('RDP Settings')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 500),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                isDesktop
                    ? ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 140),
                        child: Text(
                          "${translate('Port')}:",
                          textAlign: TextAlign.right,
                        ).marginOnly(right: 10))
                    : SizedBox.shrink(),
                Expanded(
                  child: TextField(
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(
                          r'^([0-9]|[1-9]\d|[1-9]\d{2}|[1-9]\d{3}|[1-5]\d{4}|6[0-4]\d{3}|65[0-4]\d{2}|655[0-2]\d|6553[0-5])$'))
                    ],
                    decoration: InputDecoration(
                        labelText: isDesktop ? null : translate('Port'),
                        hintText: '3389'),
                    controller: portController,
                    autofocus: true,
                  ).workaroundFreezeLinuxMint(),
                ),
              ],
            ).marginOnly(bottom: isDesktop ? 8 : 0),
            Obx(() => Row(
                  children: [
                    stateGlobal.isPortrait.isFalse
                        ? ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 140),
                            child: Text(
                              "${translate('Username')}:",
                              textAlign: TextAlign.right,
                            ).marginOnly(right: 10))
                        : SizedBox.shrink(),
                    Expanded(
                      child: TextField(
                        decoration: InputDecoration(
                            labelText:
                                isDesktop ? null : translate('Username')),
                        controller: userController,
                      ).workaroundFreezeLinuxMint(),
                    ),
                  ],
                ).marginOnly(bottom: stateGlobal.isPortrait.isFalse ? 8 : 0)),
            Obx(() => Row(
                  children: [
                    stateGlobal.isPortrait.isFalse
                        ? ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 140),
                            child: Text(
                              "${translate('Password')}:",
                              textAlign: TextAlign.right,
                            ).marginOnly(right: 10))
                        : SizedBox.shrink(),
                    Expanded(
                      child: Obx(() => TextField(
                            obscureText: secure.value,
                            maxLength: maxLength,
                            decoration: InputDecoration(
                                labelText:
                                    isDesktop ? null : translate('Password'),
                                suffixIcon: IconButton(
                                    onPressed: () =>
                                        secure.value = !secure.value,
                                    icon: Icon(secure.value
                                        ? Icons.visibility_off
                                        : Icons.visibility))),
                            controller: passwordController,
                          ).workaroundFreezeLinuxMint()),
                    ),
                  ],
                ))
          ],
        ),
      ),
      actions: [
        dialogButton("Cancel", onPressed: close, isOutline: true),
        dialogButton("OK", onPressed: submit),
      ],
      onSubmit: submit,
      onCancel: close,
    );
  });
}

String _statusLabel(bool online) => online
    ? motrixText('Online', 'В сети')
    : motrixText('Offline', 'Не в сети');

Widget getOnline(double rightPadding, bool online, {double size = 14}) {
  if (isDesktop) {
    final status = _statusLabel(online);
    return Tooltip(
      message: status,
      child: Padding(
        padding: EdgeInsets.only(right: rightPadding),
        child: Icon(
          online ? Icons.check_circle_rounded : Icons.remove_circle_outline,
          size: size,
          color: online ? Colors.green : kColorWarn,
        ),
      ),
    );
  }
  return Tooltip(
      message: translate(online ? 'Online' : 'Offline'),
      waitDuration: const Duration(seconds: 1),
      child: Padding(
          padding: EdgeInsets.fromLTRB(0, 4, rightPadding, 4),
          child: CircleAvatar(
              radius: 3, backgroundColor: online ? Colors.green : kColorWarn)));
}

/// The compact menu keeps a generous target around its circular hover area.
class MotrixPeerMenuButton extends StatelessWidget {
  final String tooltip;
  final ValueChanged<RelativeRect> onOpen;

  const MotrixPeerMenuButton({
    super.key,
    required this.tooltip,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: 26,
      height: 40,
      child: Material(
        type: MaterialType.transparency,
        child: IconButton(
          tooltip: tooltip,
          constraints: const BoxConstraints(minHeight: 32),
          padding: EdgeInsets.zero,
          splashRadius: 13,
          hoverColor: theme.colorScheme.primary.withOpacity(.12),
          icon: Icon(Icons.more_vert,
              size: 18, color: theme.colorScheme.onSurface.withOpacity(.75)),
          onPressed: () {
            final button = context.findRenderObject() as RenderBox;
            final overlay =
                Overlay.of(context).context.findRenderObject() as RenderBox;
            onOpen(RelativeRect.fromRect(
              button.localToGlobal(Offset.zero, ancestor: overlay) &
                  button.size,
              Offset.zero & overlay.size,
            ));
          },
        ),
      ),
    );
  }
}

Widget build_more(BuildContext context,
    {bool invert = false, double size = 28}) {
  final RxBool hover = false.obs;
  return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () {},
      onHover: (value) => hover.value = value,
      child: Obx(() => Container(
          width: size,
          height: size,
          decoration:
              homeIconButtonDecoration(context, hover: hover.value, radius: 8),
          child: Icon(Icons.more_vert,
              size: 18,
              color: hover.value
                  ? Theme.of(context).textTheme.titleLarge?.color
                  : Theme.of(context)
                      .textTheme
                      .titleLarge
                      ?.color
                      ?.withOpacity(0.75)))));
}

class TagPainter extends CustomPainter {
  final double radius;
  late final List<Color> colors;

  TagPainter({required this.radius, required List<Color> colors}) {
    this.colors = colors.reversed.toList();
  }

  @override
  void paint(Canvas canvas, Size size) {
    double x = 0;
    double y = radius;
    for (int i = 0; i < colors.length; i++) {
      Paint paint = Paint();
      paint.color = colors[i];
      x -= radius + 1;
      if (i == colors.length - 1) {
        canvas.drawCircle(Offset(x, y), radius, paint);
      } else {
        Path path = Path();
        path.addArc(Rect.fromCircle(center: Offset(x, y), radius: radius),
            math.pi * 4 / 3, math.pi * 4 / 3);
        path.addArc(
            Rect.fromCircle(center: Offset(x - radius, y), radius: radius),
            math.pi * 5 / 3,
            math.pi * 2 / 3);
        path.fillType = PathFillType.evenOdd;
        canvas.drawPath(path, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) {
    return true;
  }
}

void connectInPeerTab(BuildContext context, Peer peer, PeerTabIndex tab,
    {bool isFileTransfer = false,
    bool isViewCamera = false,
    bool isTcpTunneling = false,
    bool isRDP = false,
    bool isTerminal = false}) async {
  var password = '';
  bool isSharedPassword = false;
  if (tab == PeerTabIndex.ab) {
    // If recent peer's alias is empty, set it to ab's alias
    // Because the platform is not set, it may not take effect, but it is more important not to display if the connection is not successful
    if (peer.alias.isNotEmpty &&
        (await bind.mainGetPeerOption(id: peer.id, key: "alias")).isEmpty) {
      await bind.mainSetPeerAlias(
        id: peer.id,
        alias: peer.alias,
      );
    }
    if (!gFFI.abModel.current.isPersonal()) {
      if (peer.password.isNotEmpty) {
        password = peer.password;
        isSharedPassword = true;
      }
      if (password.isEmpty) {
        final abPassword = gFFI.abModel.getdefaultSharedPassword();
        if (abPassword != null) {
          password = abPassword;
          isSharedPassword = true;
        }
      }
    }
  }
  final tagServer = await resolvePeerTagServer(peer.tags);
  if (tagServer != null && !tagServer.hasKey) {
    showToast(translate('Public key is required for the custom server'));
    return;
  }
  // Peers of the corporate AD address book get the operator's AD full name
  // in the login request (see TNURS_AD_NAME_OPTION in client.rs).
  if (tab == PeerTabIndex.ab) {
    final presetBook =
        bind.mainGetOptionSync(key: 'preset-address-book-name').trim();
    final adBook = (presetBook.isEmpty ? 'corp.tatnefturs.tatar' : presetBook)
        .toLowerCase();
    final fromAdBook =
        gFFI.abModel.currentName.value.trim().toLowerCase() == adBook;
    final fullId = tagServer != null
        ? '${peer.id}@${tagServer.connectionArg}'
        : peer.id;
    for (final id in peerConfigIds(fullId)) {
      await bind.mainSetPeerOption(
          id: id, key: 'tnurs-ad-name', value: fromAdBook ? 'Y' : '');
    }
  }
  // The session of a custom-server peer stores its config as `id@server`;
  // keep the address book alias there too, so the tab label shows it.
  if (tab == PeerTabIndex.ab && tagServer != null && peer.alias.isNotEmpty) {
    final sessionId =
        peerConfigIds('${peer.id}@${tagServer.connectionArg}').first;
    if ((await bind.mainGetPeerOption(id: sessionId, key: "alias")).isEmpty) {
      await bind.mainSetPeerAlias(id: sessionId, alias: peer.alias);
    }
  }
  connect(context, peer.id,
      customServer: tagServer?.connectionArg,
      password: password,
      isSharedPassword: isSharedPassword,
      isFileTransfer: isFileTransfer,
      isTerminal: isTerminal,
      isViewCamera: isViewCamera,
      isTcpTunneling: isTcpTunneling,
      isRDP: isRDP);
}
