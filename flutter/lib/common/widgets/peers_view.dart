import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;

import 'package:dynamic_layouts/dynamic_layouts.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/models/ab_model.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:get/get.dart';
import 'package:provider/provider.dart';
import 'package:visibility_detector/visibility_detector.dart';
import 'package:window_manager/window_manager.dart';

import '../../common.dart';
import '../../common/motrix_activity.dart';
import '../../models/peer_model.dart';
import '../../models/platform_model.dart';
import 'peer_card.dart';

typedef PeerFilter = bool Function(Peer peer);
typedef PeerCardBuilder = Widget Function(Peer peer);

/// Use the whole book, so filtering out the longest name cannot change the
/// number of columns while the user is typing.
@visibleForTesting
int motrixPeerColumns({
  required Iterable<Peer> book,
  required bool largeTiles,
  required double width,
  required double gap,
  required double scale,
}) {
  final wide = largeTiles || book.any((peer) => peer.getId().length > 16);
  final minWidth = (wide ? 284.0 : 244.0) * scale;
  return ((width + gap) ~/ (minWidth + gap)).clamp(1, 4);
}

/// A filtered list keeps the column widths of its source, even on the last row.
({int columns, double width, double minHeight, double gap}) motrixTileLayout({
  required double width,
  required double scale,
  required Iterable<Peer> source,
}) {
  const gap = 10.0;
  final longNames = source.any((peer) => peer.alias.length > 16);
  // Give user@host a little more room when the ID is the primary label.
  final hosts = !longNames &&
      source.any((peer) => peer.alias.isEmpty && peer.hostname.isNotEmpty);
  final preferred = (longNames ? 320.0 : 220.0) * scale;
  final minimum = (longNames ? 276.0 : 195.0) * scale;
  final fullColumns = (width + gap) ~/ (preferred + gap);
  final compactColumns = (width + gap) ~/ (minimum + gap);
  final columns = math.max(fullColumns, compactColumns.clamp(1, 4));
  final available = (width - (columns - 1) * gap) / columns;
  return (
    columns: columns,
    width: math.min(hosts ? 260.0 * scale : preferred, available),
    minHeight: 42.0 * scale,
    gap: gap,
  );
}

/// Lay out only visible rows. A long name grows its own row without forcing
/// every device in the book to reserve space for the longest name.
class MotrixPeerTileGrid extends StatelessWidget {
  final Iterable<Peer> source;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final ScrollController? controller;

  const MotrixPeerTileGrid({
    super.key,
    required this.source,
    required this.itemCount,
    required this.itemBuilder,
    this.controller,
  });

  @override
  Widget build(BuildContext context) {
    final scale =
        math.max(1.0, MediaQuery.textScalerOf(context).scale(14) / 14);
    return LayoutBuilder(builder: (context, bounds) {
      final layout = motrixTileLayout(
        width: bounds.maxWidth,
        scale: scale,
        source: source,
      );
      return ListView.builder(
        controller: controller,
        padding: EdgeInsets.zero,
        itemCount: (itemCount + layout.columns - 1) ~/ layout.columns,
        itemBuilder: (context, row) {
          final first = row * layout.columns;
          final end = math.min(first + layout.columns, itemCount);
          return Padding(
            padding: EdgeInsets.only(top: first == 0 ? 0 : layout.gap),
            child: IntrinsicHeight(
              child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (int i = first; i < end; i++) ...[
                      if (i > first) SizedBox(width: layout.gap),
                      ConstrainedBox(
                        constraints:
                            BoxConstraints.tightFor(width: layout.width)
                                .copyWith(minHeight: layout.minHeight),
                        child: itemBuilder(context, i),
                      ),
                    ],
                  ]),
            ),
          );
        },
      );
    });
  }
}

class PeerSortType {
  static const String remoteId = 'Remote ID';
  static const String remoteHost = 'Remote Host';
  static const String username = 'Username';
  static const String status = 'Status';

  static List<String> values = [
    PeerSortType.remoteId,
    PeerSortType.remoteHost,
    PeerSortType.username,
    PeerSortType.status
  ];
}

class LoadEvent {
  static const String recent = 'load_recent_peers';
  static const String favorite = 'load_fav_peers';
  static const String lan = 'load_lan_peers';
  static const String addressBook = 'load_address_book_peers';
  static const String group = 'load_group_peers';
}

class PeersModelName {
  static const String recent = 'recent peer';
  static const String favorite = 'fav peer';
  static const String lan = 'discovered peer';
  static const String addressBook = 'address book peer';
  static const String group = 'group peer';
}

/// for peer search text, global obs value
final peerSearchText = "".obs;

// Resolve the default before listeners attach, even if the sort menu is hidden.
final peerSort = _loadPeerSort().obs;

Future<void> setPeerSort(String value) async {
  peerSort.value = value;
  await bind.setLocalFlutterOption(k: kOptionPeerSorting, v: value);
}

String _loadPeerSort() {
  final saved = bind.getLocalFlutterOption(k: kOptionPeerSorting);
  if (PeerSortType.values.contains(saved)) return saved;
  bind.setLocalFlutterOption(k: kOptionPeerSorting, v: PeerSortType.remoteId);
  return PeerSortType.remoteId;
}

final peerSearchTextController =
    TextEditingController(text: peerSearchText.value);

class _PeersView extends StatefulWidget {
  final Peers peers;
  final PeerFilter? peerFilter;
  final PeerCardBuilder peerCardBuilder;
  final PeerTabIndex peerTabIndex;
  final Widget? emptyState;

  const _PeersView(
      {required this.peers,
      required this.peerCardBuilder,
      required this.peerTabIndex,
      this.peerFilter,
      this.emptyState,
      Key? key})
      : super(key: key);

  @override
  _PeersViewState createState() => _PeersViewState();
}

/// State for the peer widget.
class _PeersViewState extends State<_PeersView>
    with WindowListener, WidgetsBindingObserver {
  static const int _maxQueryCount = 3;
  final HashMap<String, String> _emptyMessages = HashMap.from({
    LoadEvent.recent: 'empty_recent_tip',
    LoadEvent.favorite: 'empty_favorite_tip',
    LoadEvent.lan: 'empty_lan_tip',
    LoadEvent.addressBook: 'empty_address_book_tip',
  });
  final space = (isDesktop || isWebDesktop) ? 12.0 : 8.0;
  final _curPeers = <String>{};
  var _lastChangeTime = DateTime.now();
  var _lastQueryPeers = <String>{};
  var _lastQueryTime = DateTime.now();
  var _lastWindowRestoreTime = DateTime.now();
  var _queryCount = 0;
  var _exit = false;
  bool _isActive = true;

  final _scrollController = ScrollController();

  bool get _motrixBook =>
      widget.peerTabIndex == PeerTabIndex.ab && isMotrixShell;

  _PeersViewState() {
    _startCheckOnlines();
  }

  @override
  void initState() {
    windowManager.addListener(this);
    WidgetsBinding.instance.addObserver(this);
    super.initState();
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.dispose();
    _exit = true;
    super.dispose();
  }

  @override
  void onWindowFocus() {
    _queryCount = 0;
    _isActive = true;
  }

  @override
  void onWindowBlur() {
    // We need this comparison because window restore (on Windows) also triggers `onWindowBlur()`.
    // Maybe it's a bug of the window manager, but the source code seems to be correct.
    //
    // Although `onWindowRestore()` is called after `onWindowBlur()` in my test,
    // we need the following comparison to ensure that `_isActive` is true in the end.
    if (isWindows &&
        DateTime.now().difference(_lastWindowRestoreTime) <
            const Duration(milliseconds: 300)) {
      return;
    }
    _queryCount = _maxQueryCount;
    _isActive = false;
  }

  @override
  void onWindowRestore() {
    // Window restore (on MacOS and Linux) also triggers `onWindowFocus()`.
    // But on Windows, it triggers `onWindowBlur()`, mybe it's a bug of the window manager.
    if (!isWindows) return;
    _queryCount = 0;
    _isActive = true;
    _lastWindowRestoreTime = DateTime.now();
  }

  @override
  void onWindowMinimize() {
    // Window minimize also triggers `onWindowBlur()`.
  }

  // This function is required for mobile.
  // `onWindowFocus` works fine for desktop.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (isDesktop || isWebDesktop) return;
    if (state == AppLifecycleState.resumed) {
      _isActive = true;
      _queryCount = 0;
    } else if (state == AppLifecycleState.inactive) {
      _isActive = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // We should avoid too many rebuilds. MacOS(m1, 14.6.1) on Flutter 3.19.6.
    // Continious rebuilds of `ChangeNotifierProvider` will cause memory leak.
    // Simple demo can reproduce this issue.
    return ChangeNotifierProvider<Peers>.value(
      value: widget.peers,
      child: Consumer<Peers>(
          builder: (context, peers, child) => Obx(() {
                final book = _motrixBook ? gFFI.abModel.current : null;
                final source = book?.peers ?? peers.peers;
                final query = book?.searchQuery.value ?? peerSearchText.value;
                if (source.isEmpty) {
                  gFFI.peerTabModel.setCurrentTabCachedPeers([]);
                  if (widget.emptyState != null) return widget.emptyState!;
                  final empty = Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.sentiment_very_dissatisfied_rounded,
                          color: Theme.of(context).tabBarTheme.labelColor,
                          size: 40,
                        ).paddingOnly(bottom: 10),
                        Text(
                          translate(
                            _emptyMessages[widget.peers.loadEvent] ?? 'Empty',
                          ),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Theme.of(context).tabBarTheme.labelColor,
                          ),
                        ),
                      ],
                    ),
                  );
                  if (book == null) return empty;
                  return _bookResults(book, empty, const [], 0);
                }
                return _buildPeersView(peers.event, source, query, book);
              })),
    );
  }

  onVisibilityChanged(VisibilityInfo info) {
    final peerId = _peerId((info.key as ValueKey).value);
    if (info.visibleFraction > 0.00001) {
      _curPeers.add(peerId);
    } else {
      _curPeers.remove(peerId);
    }
    _lastChangeTime = DateTime.now();
  }

  String _cardId(String id) => widget.peers.name + id;
  String _peerId(String cardId) => cardId.replaceAll(widget.peers.name, '');

  Widget _buildItems(List<Peer> peers, List<Peer> source) {
    final portrait = stateGlobal.isPortrait.isTrue;
    final type = peerCardTypeFor(widget.peerTabIndex);
    final motrix = isMotrixShell;
    final scale = motrix
        ? math.max(1.0, MediaQuery.textScalerOf(context).scale(14) / 14)
        : 1.0;
    Widget item(BuildContext context, int index) {
      final peer = peers[index];
      return VisibilityDetector(
        key: ValueKey(_cardId(peer.id)),
        onVisibilityChanged: onVisibilityChanged,
        child: widget.peerCardBuilder(peer),
      );
    }

    if (portrait || type == PeerUiType.list) {
      return ListView.builder(
        controller: portrait ? null : _scrollController,
        itemCount: peers.length,
        itemBuilder: (context, index) => SizedBox(
          height: portrait ? null : (motrix ? 68.0 * scale : 45.0),
          child: item(context, index),
        ).marginOnly(
          right: portrait ? 0 : space,
          top: index == 0 ? 0 : space / 2,
          bottom: space / 2,
        ),
      );
    }

    final grid = type == PeerUiType.grid;
    if (!motrix) {
      return DynamicGridView.builder(
        gridDelegate: SliverGridDelegateWithWrapping(
            mainAxisSpacing: space / 2, crossAxisSpacing: space),
        itemCount: peers.length,
        itemBuilder: (context, index) => SizedBox(
            width: 220, height: grid ? 140 : 42, child: item(context, index)),
      );
    }

    if (type == PeerUiType.tile && motrixTileTab(widget.peerTabIndex)) {
      return MotrixPeerTileGrid(
        key: PageStorageKey((widget.peerTabIndex, type)),
        source: source,
        controller: _scrollController,
        itemCount: peers.length,
        itemBuilder: item,
      );
    }

    return LayoutBuilder(builder: (context, constraints) {
      final columns = motrixPeerColumns(
        book: widget.peers.peers,
        largeTiles: grid,
        width: constraints.maxWidth,
        gap: space,
        scale: scale,
      );
      return GridView.builder(
        key: PageStorageKey((widget.peerTabIndex, type)),
        controller: _scrollController,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: space,
          mainAxisSpacing: space,
          mainAxisExtent: (grid ? 136.0 : 68.0) * scale,
        ),
        itemCount: peers.length,
        itemBuilder: item,
      );
    });
  }

  Widget _buildPeersView(
      UpdateEvent updateEvent, List<Peer> source, String query, BaseAb? book) {
    return FutureBuilder<List<Peer>>(
      // Never show cached results from the previous book while switching.
      key: book == null ? null : ObjectKey(book),
      future: matchPeers(query, peerSort.value, source),
      builder: (context, snapshot) {
        final matches = snapshot.data;
        if (matches == null) {
          return const Center(child: CircularProgressIndicator());
        }
        final peers =
            matches.length > 1000 ? matches.sublist(0, 1000) : matches;
        gFFI.peerTabModel.setCurrentTabCachedPeers(peers);
        if (updateEvent == UpdateEvent.load) {
          _curPeers.clear();
          _curPeers.addAll(peers.map((e) => e.id));
          _queryOnlines(true);
        }
        final content = peers.isEmpty && isMotrixShell
            ? _noMatches(book)
            : Obx(() => _buildItems(peers, source));
        if (book == null) return content;
        return _bookResults(book, content, peers, matches.length);
      },
    );
  }

  Widget _noMatches(BaseAb? book) {
    return Center(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
            motrixText('No matches. Check your search or filters.',
                'Ничего не найдено. Проверьте запрос или фильтры.'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          if (book != null)
            TextButton(
              onPressed: () {
                book.searchQuery.value = '';
                book.selectedTags.clear();
              },
              child: Text(motrixText('Reset filters', 'Сбросить фильтры')),
            ),
        ]),
      ),
    );
  }

  Widget _bookResults(
      BaseAb book, Widget content, List<Peer> shown, int matches) {
    final online = shown.where((peer) => peer.online).length;
    final count = shown.length;
    final total = book.peers.length;
    final filtered = book.searchQuery.value.trim().isNotEmpty ||
        book.selectedTags.isNotEmpty;
    final String summary;
    if (matches > count) {
      summary = motrixText(
          'Showing $count of $matches', 'Показано $count из $matches');
    } else if (filtered) {
      summary =
          motrixText('Found $count of $total', 'Найдено $count из $total');
    } else {
      summary = motrixText('Total devices $total', 'Всего устройств $total');
    }
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurface.withOpacity(0.72),
      fontSize: 11.5,
    );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(child: content),
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 4,
          children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              getOnline(5, true, size: 12),
              Text(
                  motrixText(
                      'Online $online of $count', 'В сети $online из $count'),
                  style: style),
            ]),
            Text(summary, style: style),
          ],
        ),
      ),
    ]);
  }

  var _queryInterval = const Duration(seconds: 20);

  void _startCheckOnlines() {
    () async {
      final p = await bind.mainIsUsingPublicServer();
      if (!p) {
        _queryInterval = const Duration(seconds: 6);
      }
      while (!_exit) {
        final now = DateTime.now();
        if (!setEquals(_curPeers, _lastQueryPeers)) {
          if (now.difference(_lastChangeTime) > const Duration(seconds: 1)) {
            _queryOnlines(false);
          }
        } else {
          final skipIfIsWeb =
              isWeb && !(stateGlobal.isWebVisible && stateGlobal.isInMainPage);
          final skipIfMobile =
              (isAndroid || isIOS) && !stateGlobal.isInMainPage;
          final skipIfNotActive = skipIfIsWeb || skipIfMobile || !_isActive;
          if (!skipIfNotActive && (_queryCount < _maxQueryCount || !p)) {
            if (now.difference(_lastQueryTime) >= _queryInterval) {
              if (_curPeers.isNotEmpty) {
                bind.queryOnlines(ids: _curPeers.toList(growable: false));
                _lastQueryTime = DateTime.now();
                _queryCount += 1;
              }
            }
          }
        }
        await Future.delayed(const Duration(milliseconds: 300));
      }
    }();
  }

  _queryOnlines(bool isLoadEvent) {
    if (_curPeers.isNotEmpty) {
      bind.queryOnlines(ids: _curPeers.toList(growable: false));
      _queryCount = 0;
    }
    _lastQueryPeers = {..._curPeers};
    if (isLoadEvent) {
      _lastChangeTime = DateTime.now();
    } else {
      _lastQueryTime = DateTime.now().subtract(_queryInterval);
    }
  }

  Future<List<Peer>>? matchPeers(
      String searchText, String sortedBy, List<Peer> peers) async {
    if (widget.peerFilter != null) {
      peers = peers.where((peer) => widget.peerFilter!(peer)).toList();
    }

    if (widget.peers.loadEvent != LoadEvent.recent) {
      switch (sortedBy) {
        case PeerSortType.remoteId:
          peers.sort((p1, p2) => p1.getId().compareTo(p2.getId()));
          break;
        case PeerSortType.remoteHost:
          peers.sort((p1, p2) =>
              p1.hostname.toLowerCase().compareTo(p2.hostname.toLowerCase()));
          break;
        case PeerSortType.username:
          peers.sort((p1, p2) =>
              p1.username.toLowerCase().compareTo(p2.username.toLowerCase()));
          break;
        case PeerSortType.status:
          peers.sort((p1, p2) => p1.online ? -1 : 1);
          break;
      }
    }

    searchText = searchText.trim();
    if (searchText.isEmpty) {
      return peers;
    }
    final query = PeerQuery(searchText,
        includeNote: peerTabShowNote(widget.peerTabIndex),
        inAddressBook: _motrixBook);
    return peers.where(query.matches).toList();
  }
}

abstract class BasePeersView extends StatelessWidget {
  final PeerTabIndex peerTabIndex;
  final PeerFilter? peerFilter;
  final PeerCardBuilder peerCardBuilder;
  final Widget? emptyState;

  const BasePeersView({
    Key? key,
    required this.peerTabIndex,
    this.peerFilter,
    this.emptyState,
    required this.peerCardBuilder,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    Peers peers;
    switch (peerTabIndex) {
      case PeerTabIndex.recent:
        peers = gFFI.recentPeersModel;
        break;
      case PeerTabIndex.fav:
        peers = gFFI.favoritePeersModel;
        break;
      case PeerTabIndex.lan:
        peers = gFFI.lanPeersModel;
        break;
      case PeerTabIndex.ab:
        peers = gFFI.abModel.peersModel;
        break;
      case PeerTabIndex.group:
        peers = gFFI.groupModel.peersModel;
        break;
    }
    return _PeersView(
        peers: peers,
        peerFilter: peerFilter,
        emptyState: emptyState,
        peerCardBuilder: peerCardBuilder,
        peerTabIndex: peerTabIndex);
  }
}

class RecentPeersView extends BasePeersView {
  RecentPeersView(
      {Key? key, EdgeInsets? menuPadding, ScrollController? scrollController})
      : super(
          key: key,
          peerTabIndex: PeerTabIndex.recent,
          peerCardBuilder: (Peer peer) => RecentPeerCard(
            peer: peer,
            menuPadding: menuPadding,
          ),
        );

  @override
  Widget build(BuildContext context) {
    final widget = super.build(context);
    bind.mainLoadRecentPeers();
    return widget;
  }
}

class FavoritePeersView extends BasePeersView {
  FavoritePeersView(
      {Key? key,
      EdgeInsets? menuPadding,
      ScrollController? scrollController,
      ValueChanged<int>? onSelectTab})
      : super(
          key: key,
          peerTabIndex: PeerTabIndex.fav,
          emptyState: isMotrixShell && onSelectTab != null
              ? _EmptyFavorites(onSelectTab: onSelectTab)
              : null,
          peerCardBuilder: (Peer peer) => FavoritePeerCard(
            peer: peer,
            menuPadding: menuPadding,
          ),
        );

  @override
  Widget build(BuildContext context) {
    final widget = super.build(context);
    bind.mainLoadFavPeers();
    return widget;
  }
}

class _EmptyFavorites extends StatelessWidget {
  final ValueChanged<int> onSelectTab;

  const _EmptyFavorites({required this.onSelectTab});

  @override
  Widget build(BuildContext context) {
    final model = Provider.of<PeerTabModel>(context);
    // Only recent and discovered peers have an "Add to Favorites" action.
    final visible = model.visibleEnabledOrderedIndexs;
    final target = [PeerTabIndex.recent, PeerTabIndex.lan]
        .firstWhereOrNull((tab) => visible.contains(tab.index));
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.star_border_rounded,
                size: 36, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 8),
            Text(
              motrixText('No favorite devices yet', 'В избранном пока нет устройств'),
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (target != null && !isOptionFixed(kOptionPeerTabIndex)) ...[
              const SizedBox(height: 6),
              Text(
                motrixText('Choose “Add to Favorites” in the device menu.',
                    'В меню устройства выберите «Добавить в избранное».'),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: () {
                  peerSearchTextController.clear();
                  peerSearchText.value = '';
                  if (model.multiSelectionMode) model.setMultiSelectionMode(false);
                  onSelectTab(target.index);
                },
                icon: Icon(model.tabIcon(target.index), size: 18),
                label: Text(model.tabTooltip(target.index)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class DiscoveredPeersView extends BasePeersView {
  DiscoveredPeersView(
      {Key? key, EdgeInsets? menuPadding, ScrollController? scrollController})
      : super(
          key: key,
          peerTabIndex: PeerTabIndex.lan,
          peerCardBuilder: (Peer peer) => DiscoveredPeerCard(
            peer: peer,
            menuPadding: menuPadding,
          ),
        );

  @override
  Widget build(BuildContext context) {
    final widget = super.build(context);
    bind.mainLoadLanPeers();
    bind.mainDiscover();
    return widget;
  }
}

class AddressBookPeersView extends BasePeersView {
  AddressBookPeersView(
      {Key? key, EdgeInsets? menuPadding, ScrollController? scrollController})
      : super(
          key: key,
          peerTabIndex: PeerTabIndex.ab,
          peerFilter: (Peer peer) =>
              _hitTag(gFFI.abModel.selectedTags, peer.tags),
          peerCardBuilder: (Peer peer) => AddressBookPeerCard(
            peer: peer,
            menuPadding: menuPadding,
          ),
        );

  static bool _hitTag(List<dynamic> selectedTags, List<dynamic> idents) {
    if (selectedTags.isEmpty) {
      return true;
    }
    // The result of a no-tag union with normal tags, still allows normal tags to perform union or intersection operations.
    final selectedNormalTags =
        selectedTags.where((tag) => tag != kUntagged).toList();
    if (selectedTags.contains(kUntagged)) {
      if (idents.isEmpty) return true;
      if (selectedNormalTags.isEmpty) return false;
    }
    if (gFFI.abModel.filterByIntersection.value) {
      for (final tag in selectedNormalTags) {
        if (!idents.contains(tag)) {
          return false;
        }
      }
      return true;
    } else {
      for (final tag in selectedNormalTags) {
        if (idents.contains(tag)) {
          return true;
        }
      }
      return false;
    }
  }
}

class MyGroupPeerView extends BasePeersView {
  MyGroupPeerView(
      {Key? key, EdgeInsets? menuPadding, ScrollController? scrollController})
      : super(
          key: key,
          peerTabIndex: PeerTabIndex.group,
          peerFilter: filter,
          peerCardBuilder: (Peer peer) => MyGroupPeerCard(
            peer: peer,
            menuPadding: menuPadding,
          ),
        );

  static bool filter(Peer peer) {
    final model = gFFI.groupModel;
    if (model.searchAccessibleItemNameText.isNotEmpty) {
      final text = model.searchAccessibleItemNameText.value.toLowerCase();
      final searchPeersOfUser = model.users.any((user) =>
          user.name == peer.loginName &&
          (user.name.toLowerCase().contains(text) ||
              user.displayNameOrName.toLowerCase().contains(text)));
      final searchPeersOfDeviceGroup =
          peer.device_group_name.toLowerCase().contains(text) &&
              model.deviceGroups.any((g) => g.name == peer.device_group_name);
      if (!searchPeersOfUser && !searchPeersOfDeviceGroup) {
        return false;
      }
    }
    if (model.selectedAccessibleItemName.isNotEmpty) {
      if (model.isSelectedDeviceGroup.value) {
        if (model.selectedAccessibleItemName.value != peer.device_group_name) {
          return false;
        }
      } else {
        if (model.selectedAccessibleItemName.value != peer.loginName) {
          return false;
        }
      }
    }
    return true;
  }
}
