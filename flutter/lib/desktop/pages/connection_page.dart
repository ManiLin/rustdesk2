// main window right pane

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/widgets/connection_page_title.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/popup_menu.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:window_manager/window_manager.dart';
import 'package:flutter_hbb/models/peer_model.dart';

import '../../common.dart';
import '../../common/formatter/id_formatter.dart';
import '../../common/widgets/peer_tab_page.dart';
import '../../common/widgets/autocomplete.dart';
import '../../models/platform_model.dart';
import '../../desktop/widgets/material_mod_popup_menu.dart' as mod_menu;

class OnlineStatusWidget extends StatefulWidget {
  const OnlineStatusWidget(
      {Key? key, this.onSvcStatusChanged, this.compact = false})
      : super(key: key);

  final VoidCallback? onSvcStatusChanged;

  /// Motrix status bar pill instead of the full-width status row.
  final bool compact;

  @override
  State<OnlineStatusWidget> createState() => _OnlineStatusWidgetState();
}

/// State for the connection page.
class _OnlineStatusWidgetState extends State<OnlineStatusWidget> {
  final _svcStopped = Get.find<RxBool>(tag: 'stop-service');
  final _svcIsUsingPublicServer = true.obs;
  Timer? _updateTimer;

  double get em => widget.compact ? 12.0 : 14.0;
  double? get height =>
      widget.compact ? 30 : (bind.isIncomingOnly() ? null : em * 3);

  void onUsePublicServerGuide() {
    const url = "https://rustdesk.com/pricing";
    canLaunchUrlString(url).then((can) {
      if (can) {
        launchUrlString(url);
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _updateTimer = periodic_immediate(Duration(seconds: 1), () async {
      updateStatus();
    });
  }

  @override
  void dispose() {
    _updateTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isIncomingOnly = bind.isIncomingOnly();
    startServiceWidget() => Offstage(
          offstage: !_svcStopped.value,
          child: InkWell(
                  onTap: () async {
                    await start_service(true);
                  },
                  child: Text(translate("Start service"),
                      style: TextStyle(
                          decoration: TextDecoration.underline, fontSize: em)))
              .marginOnly(left: em),
        );

    setupServerWidget() => Flexible(
          child: Offstage(
            // The corporate build ships its own server: the "set up your
            // own server" tip does not apply.
            offstage: bind.isCustomClient() ||
                !(!_svcStopped.value &&
                    stateGlobal.svcStatus.value == SvcStatus.ready &&
                    _svcIsUsingPublicServer.value),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Text(', ', style: TextStyle(fontSize: em)),
                Flexible(
                  child: InkWell(
                    onTap: onUsePublicServerGuide,
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            translate('setup_server_tip'),
                            style: TextStyle(
                                decoration: TextDecoration.underline,
                                fontSize: em),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              ],
            ),
          ),
        );

    basicWidget() => Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              height: 8,
              width: 8,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                color: _svcStopped.value ||
                        stateGlobal.svcStatus.value == SvcStatus.connecting
                    ? kColorWarn
                    : (stateGlobal.svcStatus.value == SvcStatus.ready
                        ? Color.fromARGB(255, 50, 190, 166)
                        : Color.fromARGB(255, 224, 79, 95)),
              ),
            ).marginSymmetric(horizontal: widget.compact ? 10 : em),
            Container(
              width: isIncomingOnly ? 226 : null,
              child: _buildConnStatusMsg(),
            ),
            // stop
            if (!isIncomingOnly) startServiceWidget(),
            // ready && public
            // No need to show the guide if is custom client.
            if (!isIncomingOnly) setupServerWidget(),
          ],
        );

    if (widget.compact) {
      return Container(
        height: height,
        padding: const EdgeInsets.only(right: 12),
        decoration: BoxDecoration(
          color: homeFillColor(context),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Obx(() => basicWidget()),
      );
    }
    return Container(
      height: height,
      child: Obx(() => isIncomingOnly
          ? Column(
              children: [
                basicWidget(),
                Align(
                        child: startServiceWidget(),
                        alignment: Alignment.centerLeft)
                    .marginOnly(top: 2.0, left: 22.0),
              ],
            )
          : basicWidget()),
    ).paddingOnly(right: isIncomingOnly ? 8 : 0);
  }

  _buildConnStatusMsg() {
    widget.onSvcStatusChanged?.call();
    return Text(
      _svcStopped.value
          ? translate("Service is not running")
          : stateGlobal.svcStatus.value == SvcStatus.connecting
              ? translate("connecting_status")
              : stateGlobal.svcStatus.value == SvcStatus.notReady
                  ? translate("not_ready_status")
                  : translate('Ready'),
      style: TextStyle(fontSize: em),
    );
  }

  updateStatus() async {
    final status =
        jsonDecode(await bind.mainGetConnectStatus()) as Map<String, dynamic>;
    final statusNum = status['status_num'] as int;
    if (statusNum == 0) {
      stateGlobal.svcStatus.value = SvcStatus.connecting;
    } else if (statusNum == -1) {
      stateGlobal.svcStatus.value = SvcStatus.notReady;
    } else if (statusNum == 1) {
      stateGlobal.svcStatus.value = SvcStatus.ready;
    } else {
      stateGlobal.svcStatus.value = SvcStatus.notReady;
    }
    _svcIsUsingPublicServer.value = await bind.mainIsUsingPublicServer();
    try {
      stateGlobal.videoConnCount.value = status['video_conn_count'] as int;
    } catch (_) {}
  }
}

/// Connection page for connecting to a remote peer.
class ConnectionPage extends StatefulWidget {
  /// Portal-style home: cards instead of the classic RustDesk layout,
  /// peer tabs are selected from the home navigation menu.
  final bool homeLayout;

  /// Card shown next to the connect card in [homeLayout] ("Your Desktop").
  final Widget? sideCard;

  /// Optional content above the peer list in [homeLayout] (help cards).
  final Widget? banner;

  /// Focus the remote ID input (the "+" button of the Motrix sidebar).
  static VoidCallback? requestIdFocus;

  const ConnectionPage(
      {Key? key, this.homeLayout = false, this.sideCard, this.banner})
      : super(key: key);

  @override
  State<ConnectionPage> createState() => _ConnectionPageState();
}

/// State for the connection page.
class _ConnectionPageState extends State<ConnectionPage>
    with SingleTickerProviderStateMixin, WindowListener {
  static const double _quickConnectHeight = 40;

  /// Controller for the id input bar.
  final _idController = IDTextEditingController();

  final RxBool _idInputFocused = false.obs;
  final FocusNode _idFocusNode = FocusNode();

  String selectedConnectionType = 'Connect';

  bool isWindowMinimized = false;

  final AllPeersLoader _allPeersLoader = AllPeersLoader();

  // https://github.com/flutter/flutter/issues/157244
  Iterable<Peer> _autocompleteOpts = [];

  final _menuOpen = false.obs;

  @override
  void initState() {
    super.initState();
    _allPeersLoader.init(setState);
    _idFocusNode.addListener(onFocusChanged);
    if (_idController.text.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final lastRemoteId = await bind.mainGetLastRemoteId();
        if (mounted && !_idFocusNode.hasFocus && _idController.text.isEmpty) {
          _idController.id = lastRemoteId;
        }
      });
    }
    Get.put<TextEditingController>(_idController);
    Get.put<IDTextEditingController>(_idController);
    windowManager.addListener(this);
    ConnectionPage.requestIdFocus = () {
      if (mounted) _idFocusNode.requestFocus();
    };
  }

  @override
  void dispose() {
    ConnectionPage.requestIdFocus = null;
    _idController.dispose();
    windowManager.removeListener(this);
    _allPeersLoader.clear();
    _idFocusNode.removeListener(onFocusChanged);
    _idFocusNode.dispose();
    if (Get.isRegistered<IDTextEditingController>()) {
      Get.delete<IDTextEditingController>();
    }
    if (Get.isRegistered<TextEditingController>()) {
      Get.delete<TextEditingController>();
    }
    super.dispose();
  }

  @override
  void onWindowEvent(String eventName) {
    super.onWindowEvent(eventName);
    if (eventName == 'minimize') {
      isWindowMinimized = true;
    } else if (eventName == 'maximize' || eventName == 'restore') {
      if (isWindowMinimized && isWindows) {
        // windows can't update when minimized.
        Get.forceAppUpdate();
      }
      isWindowMinimized = false;
    }
  }

  @override
  void onWindowEnterFullScreen() {
    // Remove edge border by setting the value to zero.
    stateGlobal.resizeEdgeSize.value = 0;
  }

  @override
  void onWindowLeaveFullScreen() {
    // Restore edge border to default edge size.
    stateGlobal.resizeEdgeSize.value = stateGlobal.isMaximized.isTrue
        ? kMaximizeEdgeSize
        : windowResizeEdgeSize;
  }

  @override
  void onWindowClose() {
    super.onWindowClose();
    bind.mainOnMainWindowClose();
  }

  void onFocusChanged() {
    _idInputFocused.value = _idFocusNode.hasFocus;
    if (_idFocusNode.hasFocus) {
      if (_allPeersLoader.needLoad) {
        _allPeersLoader.getAllPeers();
      }

    }
  }

  @override
  Widget build(BuildContext context) {
    final isOutgoingOnly = bind.isOutgoingOnly();
    final isCompactCashdesk = isCashdeskBuild;
    if (isCompactCashdesk) {
      return Column(
        children: [
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 14, 10, 10),
                child: _buildRemoteIDTextField(context),
              ),
            ),
          ),
          if (!isOutgoingOnly) const Divider(height: 1),
          if (!isOutgoingOnly) OnlineStatusWidget(),
        ],
      );
    }
    if (widget.homeLayout) {
      return _buildHomeLayout(context, isOutgoingOnly);
    }
    return Column(
      children: [
        Expanded(
            child: Column(
          children: [
            Row(
              children: [
                Flexible(child: _buildRemoteIDTextField(context)),
              ],
            ).marginOnly(top: isCompactCashdesk ? 10 : 22),
            SizedBox(height: isCompactCashdesk ? 8 : 12),
            Divider().paddingOnly(right: isCompactCashdesk ? 0 : 12),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: isCompactCashdesk ? 4 : 0),
                child: PeerTabPage(),
              ),
            ),
          ],
        ).paddingOnly(
                left: isCompactCashdesk ? 10.0 : 12.0,
                right: isCompactCashdesk ? 10.0 : 0)),
        if (!isOutgoingOnly) const Divider(height: 1),
        if (!isOutgoingOnly) OnlineStatusWidget()
      ],
    );
  }

  Widget _buildHomeLayout(BuildContext context, bool isOutgoingOnly) {
    if (isMotrixShell) return _buildMotrixHome(context, isOutgoingOnly);
    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // One slim strip: connect on the left, this desktop on the
                // right, so the address book gets most of the height.
                _buildRemoteIDTextField(context),
                const SizedBox(height: 16),
                Expanded(
                  child: homeSurfaceCard(
                    context,
                    padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
                    child: PeerTabPage(showSwitchBar: false),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (!isOutgoingOnly) const Divider(height: 1),
        if (!isOutgoingOnly) OnlineStatusWidget(),
      ],
    );
  }

  /// Motrix page: big title + toolbar with quick connect, books and tags,
  /// peer grid, status pills at the bottom of the content panel.
  Widget _buildMotrixHome(BuildContext context, bool isOutgoingOnly) {
    final banner = widget.banner;
    final sideCard = widget.sideCard;
    return Column(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 4, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (banner != null) banner,
                Expanded(
                  child: PeerTabPage(
                    showSwitchBar: false,
                    headerTrailing: _buildRemoteIDTextField(context),
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: sideCard == null
                      ? const SizedBox.shrink()
                      : SingleChildScrollView(
                          scrollDirection: Axis.horizontal, child: sideCard),
                ),
              ),
              if (!isOutgoingOnly) OnlineStatusWidget(compact: true),
            ],
          ),
        ),
      ],
    );
  }

  /// "New connection" + "Your Desktop" in one ~76px card (home layout).
  Widget _buildCompactConnect(
      BuildContext context, Widget idField, Widget connectButtons) {
    if (isMotrixShell) {
      // Quick connect in the Motrix page header.
      return Row(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(width: 200, child: idField),
        const SizedBox(width: 8),
        connectButtons,
      ]);
    }
    final labelStyle = TextStyle(
        fontSize: 14,
        fontWeight: FontWeight.w500,
        color:
            Theme.of(context).textTheme.titleLarge?.color?.withOpacity(0.75));
    final sideCard = widget.sideCard;
    return homeSurfaceCard(
      context,
      radius: 16,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            Tooltip(
              waitDuration: const Duration(milliseconds: 300),
              message: translate('id_input_tip'),
              child: Text(translate('New Connection'), style: labelStyle),
            ),
            const SizedBox(width: 16),
            SizedBox(width: 200, child: idField),
            const SizedBox(width: 8),
            connectButtons,
            if (sideCard != null) ...[
              Container(
                width: 1,
                height: 40,
                margin: const EdgeInsets.symmetric(horizontal: 24),
                color: MyTheme.color(context).border,
              ),
              Expanded(child: sideCard),
            ],
          ],
        ),
      ),
    );
  }

  /// Callback for the connect button.
  /// Connects to the selected peer.
  void onConnect(
      {bool isFileTransfer = false,
      bool isViewCamera = false,
      bool isTerminal = false}) {
    var id = _idController.id;
    connect(context, id,
        isFileTransfer: isFileTransfer,
        isViewCamera: isViewCamera,
        isTerminal: isTerminal);
  }

  /// UI for the remote ID TextField.
  /// Search for a peer.
  Widget _buildRemoteIDTextField(BuildContext context) {
    final isCompactCashdesk = isCashdeskBuild;
    final horizontalPadding = isCompactCashdesk ? 16.0 : 20.0;
    final verticalTopPadding = isCompactCashdesk ? 18.0 : 24.0;
    final verticalBottomPadding = isCompactCashdesk ? 18.0 : 22.0;
    final fieldWidth = isCompactCashdesk ? 250.0 : 320.0;
    final cardFillColor = isCompactCashdesk
        ? Theme.of(context).scaffoldBackgroundColor.withOpacity(
            Theme.of(context).brightness == Brightness.dark ? 0.32 : 0.50)
        : null;
    final idField = Row(
              children: [
                Expanded(
                    child: RawAutocomplete<Peer>(
                  optionsBuilder: (TextEditingValue textEditingValue) {
                    if (textEditingValue.text == '') {
                      _autocompleteOpts = const Iterable<Peer>.empty();
                    } else if (_allPeersLoader.peers.isEmpty &&
                        !_allPeersLoader.isPeersLoaded) {
                      Peer emptyPeer = Peer(
                        id: '',
                        username: '',
                        hostname: '',
                        alias: '',
                        platform: '',
                        tags: [],
                        hash: '',
                        password: '',
                        forceAlwaysRelay: false,
                        rdpPort: '',
                        rdpUsername: '',
                        loginName: '',
                        device_group_name: '',
                        note: '',
                      );
                      _autocompleteOpts = [emptyPeer];
                    } else {
                      String textWithoutSpaces =
                          textEditingValue.text.replaceAll(" ", "");
                      if (int.tryParse(textWithoutSpaces) != null) {
                        textEditingValue = TextEditingValue(
                          text: textWithoutSpaces,
                          selection: textEditingValue.selection,
                        );
                      }
                      String textToFind = textEditingValue.text.toLowerCase();
                      _autocompleteOpts = _allPeersLoader.peers
                          .where((peer) =>
                              peer.id.toLowerCase().contains(textToFind) ||
                              peer.username
                                  .toLowerCase()
                                  .contains(textToFind) ||
                              peer.hostname
                                  .toLowerCase()
                                  .contains(textToFind) ||
                              peer.alias.toLowerCase().contains(textToFind))
                          .toList();
                      _allPeersLoader.queryOnlines(_autocompleteOpts);
                    }
                    return _autocompleteOpts;
                  },
                  displayStringForOption: (peer) => formatID(peer.id),
                  focusNode: _idFocusNode,
                  textEditingController: _idController,
                  fieldViewBuilder: (
                    BuildContext context,
                    TextEditingController fieldTextEditingController,
                    FocusNode fieldFocusNode,
                    VoidCallback onFieldSubmitted,
                  ) {
                    return Obx(() {
                      final hint = _idInputFocused.value
                          ? null
                          : translate('Enter Remote ID');
                      final field = TextField(
                          autocorrect: false,
                          enableSuggestions: false,
                          keyboardType: TextInputType.visiblePassword,
                          focusNode: fieldFocusNode,
                          style: TextStyle(
                            fontFamily: 'WorkSans',
                            fontSize: widget.homeLayout ? 16 : 22,
                            height: 1.4,
                          ),
                          maxLines: 1,
                          textAlignVertical: TextAlignVertical.center,
                          cursorColor:
                              Theme.of(context).textTheme.titleLarge?.color,
                          decoration: widget.homeLayout
                              ? InputDecoration(
                                  constraints: const BoxConstraints.expand(),
                                  hintText: hint,
                                  isDense: true,
                                  filled: false,
                                  border: InputBorder.none,
                                  // Center the visible glyphs within the compact toolbar field.
                                  contentPadding: const EdgeInsets.only(top: 6),
                                )
                              : InputDecoration(
                                  filled: false,
                                  counterText: '',
                                  hintText: hint,
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 15, vertical: 11)),
                          controller: fieldTextEditingController,
                          inputFormatters: [IDTextInputFormatter()],
                          onSubmitted: (_) {
                            onConnect();
                          },
                        ).workaroundFreezeLinuxMint();
                      if (!widget.homeLayout) return field;
                      final theme = Theme.of(context);
                      return Container(
                        height: _quickConnectHeight,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        alignment: Alignment.centerLeft,
                        decoration: BoxDecoration(
                          color: theme.inputDecorationTheme.fillColor,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _idInputFocused.value
                              ? theme.colorScheme.primary
                              : theme.colorScheme.outline),
                        ),
                        child: field,
                      );
                    });
                  },
                  onSelected: (option) {
                    FocusScope.of(context).unfocus();
                  },
                  optionsViewBuilder: (BuildContext context,
                      AutocompleteOnSelected<Peer> onSelected,
                      Iterable<Peer> options) {
                    options = _autocompleteOpts;
                    double maxHeight = options.length * 50;
                    if (options.length == 1) {
                      maxHeight = 52;
                    } else if (options.length == 3) {
                      maxHeight = 146;
                    } else if (options.length == 4) {
                      maxHeight = 193;
                    }
                    maxHeight = maxHeight.clamp(0, 200);

                    return Align(
                      alignment: Alignment.topLeft,
                      child: Container(
                          decoration: BoxDecoration(
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.3),
                                blurRadius: 5,
                                spreadRadius: 1,
                              ),
                            ],
                          ),
                          child: ClipRRect(
                              borderRadius: BorderRadius.circular(5),
                              child: Material(
                                elevation: 4,
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    maxHeight: maxHeight,
                                    maxWidth: isCompactCashdesk ? 279 : 319,
                                  ),
                                  child: _allPeersLoader.peers.isEmpty &&
                                          !_allPeersLoader.isPeersLoaded
                                      ? Container(
                                          height: 80,
                                          child: Center(
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                            ),
                                          ))
                                      : Padding(
                                          padding:
                                              const EdgeInsets.only(top: 5),
                                          child: ListView(
                                            children: options
                                                .map((peer) =>
                                                    AutocompletePeerTile(
                                                        onSelect: () =>
                                                            onSelected(peer),
                                                        peer: peer))
                                                .toList(),
                                          ),
                                        ),
                                ),
                              ))),
                    );
                  },
                )),
              ],
            );
    final connectButtons = Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                SizedBox(
                  height: widget.homeLayout ? _quickConnectHeight : 28.0,
                  child: ElevatedButton(
                    onPressed: () {
                      onConnect();
                    },
                    child: Text(translate("Connect")),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  height: widget.homeLayout ? _quickConnectHeight : 28.0,
                  width: widget.homeLayout ? _quickConnectHeight : 28.0,
                  decoration: widget.homeLayout
                      ? homeIconButtonDecoration(context, radius: 999)
                      : BoxDecoration(
                          border:
                              Border.all(color: Theme.of(context).dividerColor),
                          borderRadius: BorderRadius.circular(8),
                        ),
                  child: Center(
                    child: StatefulBuilder(
                      builder: (context, setState) {
                        var offset = Offset(0, 0);
                        return Obx(() => InkWell(
                              child: _menuOpen.value
                                  ? Transform.rotate(
                                      angle: pi,
                                      child: Icon(IconFont.more, size: 14),
                                    )
                                  : Icon(IconFont.more, size: 14),
                              onTapDown: (e) {
                                offset = e.globalPosition;
                              },
                              onTap: () async {
                                _menuOpen.value = true;
                                final x = offset.dx;
                                final y = offset.dy;
                                await mod_menu
                                    .showMenu(
                                  context: context,
                                  position: RelativeRect.fromLTRB(x, y, x, y),
                                  items: [
                                    (
                                      'Transfer file',
                                      () => onConnect(isFileTransfer: true)
                                    ),
                                    (
                                      'View camera',
                                      () => onConnect(isViewCamera: true)
                                    ),
                                    (
                                      '${translate('Terminal')} (beta)',
                                      () => onConnect(isTerminal: true)
                                    ),
                                  ]
                                      .map((e) => MenuEntryButton<String>(
                                            childBuilder: (TextStyle? style) =>
                                                Text(
                                              translate(e.$1),
                                              style: style,
                                            ),
                                            proc: () => e.$2(),
                                            padding: EdgeInsets.symmetric(
                                                horizontal:
                                                    kDesktopMenuPadding.left),
                                            dismissOnClicked: true,
                                          ))
                                      .map((e) => e.build(
                                          context,
                                          const MenuConfig(
                                              commonColor: CustomPopupMenuTheme
                                                  .commonColor,
                                              height:
                                                  CustomPopupMenuTheme.height,
                                              dividerHeight:
                                                  CustomPopupMenuTheme
                                                      .dividerHeight)))
                                      .expand((i) => i)
                                      .toList(),
                                  elevation: 8,
                                )
                                    .then((_) {
                                  _menuOpen.value = false;
                                });
                              },
                            ));
                      },
                    ),
                  ),
                ),
              ]);
    if (widget.homeLayout) {
      return _buildCompactConnect(context, idField, connectButtons);
    }
    var w = Container(
      width: fieldWidth + horizontalPadding * 2,
      padding: EdgeInsets.fromLTRB(horizontalPadding, verticalTopPadding,
          horizontalPadding, verticalBottomPadding),
      // In the home layout the surrounding home card draws the frame.
      decoration: widget.homeLayout
          ? null
          : BoxDecoration(
          color: cardFillColor,
          borderRadius: BorderRadius.all(
              Radius.circular(isCompactCashdesk ? 16 : 13)),
          border: Border.all(
              color: Theme.of(context)
                  .colorScheme
                  .background
                  .withOpacity(isCompactCashdesk ? 0.4 : 1))),
      child: Ink(
        child: Column(
          children: [
            getConnectionPageTitle(context, false)
                .marginOnly(bottom: isCompactCashdesk ? 12 : 15),
            idField,
            Padding(
              padding: EdgeInsets.only(top: isCompactCashdesk ? 10.0 : 13.0),
              child: connectButtons,
            ),
          ],
        ),
      ),
    );
    return Container(
        constraints:
            BoxConstraints(maxWidth: isCompactCashdesk ? 360 : 600), child: w);
  }
}
