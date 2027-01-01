import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:bot_toast/bot_toast.dart';
import 'package:dropdown_button2/dropdown_button2.dart';
import 'package:dynamic_layouts/dynamic_layouts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common/formatter/id_formatter.dart';
import 'package:flutter_hbb/common/hbbs/hbbs.dart';
import 'package:flutter_hbb/common/widgets/peer_card.dart';
import 'package:flutter_hbb/common/widgets/peers_view.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/motrix_address_book.dart';
import 'package:flutter_hbb/desktop/widgets/motrix_book_menu.dart';
import 'package:flutter_hbb/desktop/widgets/popup_menu.dart';
import 'package:flutter_hbb/models/ab_model.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/state_model.dart';
import 'package:url_launcher/url_launcher_string.dart';
import '../../desktop/widgets/material_mod_popup_menu.dart' as mod_menu;
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:flex_color_picker/flex_color_picker.dart';

import '../../common.dart';
import '../motrix_activity.dart';
import 'dialog.dart';
import 'login.dart';

final hideAbTagsPanel = false.obs;

Future<void> toggleAbTagsPanel() async {
  final hide = !hideAbTagsPanel.value;
  await bind.mainSetLocalOption(
      key: kOptionHideAbTagsPanel, value: hide ? 'Y' : defaultOptionNo);
  hideAbTagsPanel.value = hide;
}

List<BookMenuItem> motrixSortOptions() => [
      for (final sort in PeerSortType.values)
        BookMenuItem(
          switch (sort) {
            PeerSortType.remoteId => Icons.numbers_rounded,
            PeerSortType.remoteHost => Icons.computer_rounded,
            PeerSortType.username => Icons.person_outline_rounded,
            _ => Icons.circle_outlined,
          },
          translate(sort),
          checked: peerSort.value == sort,
          onTap: () => setPeerSort(sort),
        ),
    ];

List<BookMenuItem> motrixViewOptions(PeerTabIndex tab) {
  if (isOptionFixed(kOptionPeerCardUiType)) return const [];
  final current = peerCardTypeFor(tab);
  return [
    for (final type in PeerUiType.values)
      BookMenuItem(type.icon, type.label,
          checked: current == type, onTap: () => setPeerCardType(type)),
  ];
}

typedef _BookSetting = ({
  IconData icon,
  String key,
  String russianLabel,
  bool checked,
  ValueChanged<bool>? onChanged,
});

class AddressBook extends StatefulWidget {
  final EdgeInsets? menuPadding;
  const AddressBook({Key? key, this.menuPadding}) : super(key: key);

  @override
  State<StatefulWidget> createState() {
    return _AddressBookState();
  }
}

class _AddressBookState extends State<AddressBook> {
  var menuPos = RelativeRect.fill;
  final _bookFilter = TextEditingController();

  @override
  void dispose() {
    _bookFilter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Obx(() {
        if (!gFFI.userModel.isLogin) {
          return Center(
              child: ElevatedButton(
                  onPressed: loginDialog, child: Text(translate("Login"))));
        } else if (gFFI.userModel.networkError.isNotEmpty) {
          return netWorkErrorWidget();
        } else {
          return Column(
            children: [
              // NOT use Offstage to wrap LinearProgressIndicator
              if (gFFI.abModel.currentAbLoading.value &&
                  gFFI.abModel.currentAbEmpty)
                const LinearProgressIndicator(),
              buildErrorBanner(context,
                  loading: gFFI.abModel.currentAbLoading,
                  err: gFFI.abModel.abPullError,
                  retry: null,
                  close: gFFI.abModel.clearPullErrors),
              buildErrorBanner(context,
                  loading: gFFI.abModel.currentAbLoading,
                  err: gFFI.abModel.currentAbPushError,
                  retry: null, // remove retry
                  close: () => gFFI.abModel.currentAbPushError.value = ''),
              Expanded(
                child: Obx(() => stateGlobal.isPortrait.isTrue
                    ? _buildAddressBookPortrait()
                    : _buildAddressBookLandscape()),
              ),
            ],
          );
        }
      });

  Widget _buildAddressBookLandscape() {
    if (isMotrixShell) return _buildAddressBookMotrix();
    return Row(
      children: [
        Offstage(
            offstage: hideAbTagsPanel.value,
            child: Container(
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: MyTheme.color(context).border ??
                          Theme.of(context).colorScheme.background)),
              padding: const EdgeInsets.all(6),
              child: Container(
                width: 200,
                height: double.infinity,
                child: Column(
                  children: [
                    _buildAbDropdown(),
                    _buildTagHeader().marginOnly(
                        left: 8.0,
                        right: gFFI.abModel.legacyMode.value ? 8.0 : 0,
                        top: gFFI.abModel.legacyMode.value ? 8.0 : 0),
                    Expanded(
                      child: Container(
                        width: double.infinity,
                        height: double.infinity,
                        child: _buildTags(),
                      ),
                    ),
                    _buildAbPermission(),
                  ],
                ),
              ),
            ).marginOnly(right: 12.0)),
        _buildPeersViews()
      ],
    );
  }

  Widget _buildAddressBookMotrix() {
    final model = gFFI.abModel;
    final book = model.current;
    final legacy = model.legacyMode.value;
    final selecting = Provider.of<PeerTabModel>(context).multiSelectionMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!selecting)
          LayoutBuilder(builder: (context, constraints) {
            final tools = Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(child: Obx(_buildBookTools)),
              MotrixBookMenuButton(
                tooltip: translate('More'),
                fillColor: homeFillColor(context),
                items: _motrixMenuItems,
              ),
            ]);
            if (legacy) {
              return Align(alignment: Alignment.centerRight, child: tools);
            }
            final books = Row(children: [
              Flexible(child: Obx(_buildBookTabs)),
              const SizedBox(width: 8),
              _buildAbPermission(),
            ]);
            if (constraints.maxWidth < 480) {
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    books,
                    const SizedBox(height: 8),
                    Align(alignment: Alignment.centerRight, child: tools),
                  ]);
            }
            return Row(children: [
              Expanded(child: books),
              const SizedBox(width: 6),
              ConstrainedBox(
                // Leave room for a book name, both arrows and permission icons.
                constraints:
                    BoxConstraints(maxWidth: constraints.maxWidth - 220),
                child: tools,
              ),
            ]);
          }),
        if (!hideAbTagsPanel.value)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: _buildTagChips(book),
          ),
        const SizedBox(height: 14),
        _buildPeersViews(),
      ],
    );
  }

  Widget _buildBookTools() {
    final model = gFFI.abModel;
    final book = model.current;
    final canWrite = book.canWrite();
    return MotrixBookToolbar(
      fillColor: homeFillColor(context),
      search: MotrixBookSearch(
        key: ObjectKey(book),
        query: book.searchQuery.value,
        hint: motrixText('Search this book', 'Поиск в книге'),
        closeLabel: translate('Close'),
        onChanged: (value) => book.searchQuery.value = value,
      ),
      refreshing: model.currentAbLoading.value,
      refresh: (
        label: translate('Refresh'),
        onPressed: () =>
            model.pullAb(force: ForcePullAb.listAndCurrent, quiet: false),
      ),
      addId: canWrite
          ? (label: translate('Add ID'), onPressed: addIdToCurrentAb)
          : null,
      addTag: canWrite
          ? (label: translate('Add Tag'), onPressed: abAddTag)
          : null,
    );
  }

  Widget _buildBookTabs() {
    final model = gFFI.abModel;
    if (model.legacyMode.value) return const SizedBox.shrink();
    final names = _sortedBooks();
    final current = model.currentName.value;
    if (!names.contains(current)) return const SizedBox.shrink();
    return MotrixBookTabs(
      current: current,
      fillColor: homeFillColor(context),
      books: names.map((name) {
        final book = model.addressbooks[name]!;
        final loading = book.abLoading.value;
        final count = book.peers.length;
        return (
          name: name,
          label: model.translatedName(name),
          count: count > 0 || (!loading && book.initialized) ? count : null,
        );
      }).toList(),
      onSelect: isOptionFixed(kOptionCurrentAbName) ? null : _selectBook,
    );
  }

  List<String> _sortedBooks() {
    final model = gFFI.abModel;
    final names = model.addressBookNames();
    final personal = model.personalAddressBookName();
    final hasPersonal = names.remove(personal);
    names.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    if (hasPersonal) names.insert(0, personal);
    return names;
  }

  void _selectBook(String name) {
    if (name == gFFI.abModel.currentName.value) return;
    gFFI.abModel.setCurrentName(name);
    bind.setLocalFlutterOption(k: kOptionCurrentAbName, v: name);
  }

  Widget _buildTagChips(BaseAb book) {
    final model = gFFI.abModel;
    final tags = book.tags.toList();
    if (model.sortTags.value) tags.sort();
    final selected = book.selectedTags;
    final colors = {
      for (final tag in tags) tag: model.getCurrentAbTagColor(tag)
    };
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (MediaQuery.sizeOf(context).width > 650)
        Padding(
          padding: const EdgeInsets.only(right: 12, top: 6),
          child: Row(children: [
            Icon(Icons.sell_outlined,
                size: 14, color: Theme.of(context).hintColor),
            const SizedBox(width: 6),
            Text(translate('Tags'),
                style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
      Expanded(
          child: MotrixBookTags(
        key: ObjectKey(book),
        fillColor: homeFillColor(context),
        tags: [...tags, kUntagged],
        selected: selected.toSet(),
        allLabel: motrixText('All', 'Все'),
        moreLabel: translate('More'),
        collapseLabel: motrixText('Collapse', 'Свернуть'),
        label: (name) => name == kUntagged ? translate(name) : name,
        color: (name) => colors[name],
        onSelect: (name) {
          if (name == null) {
            selected.clear();
          } else if (selected.contains(name)) {
            selected.remove(name);
          } else {
            selected.add(name);
          }
        },
        onManage: book.canWrite()
            ? (name, pos) {
                final overlay =
                    Overlay.of(context).context.findRenderObject() as RenderBox;
                AddressBookTag.showTagMenu(
                    context,
                    name,
                    RelativeRect.fromRect(
                      overlay.globalToLocal(pos) & Size.zero,
                      Offset.zero & overlay.size,
                    ));
              }
            : null,
      )),
    ]);
  }

  Widget _buildAddressBookPortrait() {
    const padding = 8.0;
    return Column(
      children: [
        Offstage(
            offstage: hideAbTagsPanel.value,
            child: Container(
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                      color: Theme.of(context).colorScheme.background)),
              child: Container(
                padding:
                    const EdgeInsets.fromLTRB(padding, 0, padding, padding),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _buildAbDropdown(),
                    _buildTagHeader().marginOnly(left: 8.0, right: 0),
                    Container(
                      width: double.infinity,
                      child: _buildTags(),
                    ),
                  ],
                ),
              ),
            ).marginOnly(bottom: 12.0)),
        _buildPeersViews()
      ],
    );
  }

  Widget _buildAbPermission() {
    icon(IconData data, String tooltip) {
      return Tooltip(
          message: translate(tooltip),
          waitDuration: Duration.zero,
          child: Icon(data, size: 12.0).marginSymmetric(horizontal: 2.0));
    }

    return Obx(() {
      if (gFFI.abModel.legacyMode.value) return Offstage();
      if (gFFI.abModel.current.isPersonal()) {
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            icon(Icons.cloud_off, "Personal"),
          ],
        );
      } else {
        List<Widget> children = [];
        final rule = gFFI.abModel.current.sharedProfile()?.rule;
        if (rule == ShareRule.read.value) {
          children.add(
              icon(Icons.visibility, ShareRule.desc(ShareRule.read.value)));
        } else if (rule == ShareRule.readWrite.value) {
          children
              .add(icon(Icons.edit, ShareRule.desc(ShareRule.readWrite.value)));
        } else if (rule == ShareRule.fullControl.value) {
          children.add(icon(
              Icons.security, ShareRule.desc(ShareRule.fullControl.value)));
        }
        final owner = gFFI.abModel.current.sharedProfile()?.owner;
        if (owner != null) {
          children.add(icon(Icons.person, "${translate("Owner")}: $owner"));
        }
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: children,
        );
      }
    });
  }

  Widget _buildAbDropdown() {
    if (gFFI.abModel.legacyMode.value) {
      return Offstage();
    }
    final names = _sortedBooks();
    if (!names.contains(gFFI.abModel.currentName.value)) {
      return Offstage();
    }
    // order: personal, divider, character order
    // https://pub.dev/packages/dropdown_button2#3-dropdownbutton2-with-items-of-different-heights-like-dividers
    final personalAddressBookName = gFFI.abModel.personalAddressBookName();
    final contains = names.contains(personalAddressBookName);

    Row buildItem(String e, {bool button = false}) {
      return Row(
        children: [
          Expanded(
            child: Tooltip(
                waitDuration: Duration(milliseconds: 500),
                message: gFFI.abModel.translatedName(e),
                child: Text(
                  gFFI.abModel.translatedName(e),
                  style: button ? null : TextStyle(fontSize: 14.0),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: button ? TextAlign.center : null,
                )),
          ),
        ],
      );
    }

    final items = names
        .map((e) => DropdownMenuItem(value: e, child: buildItem(e)))
        .toList();
    var menuItemStyleData = MenuItemStyleData(height: 36);
    if (contains && items.length > 1) {
      items.insert(1, DropdownMenuItem(enabled: false, child: Divider()));
      List<double> customHeights = List.filled(items.length, 36);
      customHeights[1] = 4;
      menuItemStyleData = MenuItemStyleData(customHeights: customHeights);
    }
    final isOptFixed = isOptionFixed(kOptionCurrentAbName);
    return DropdownButton2<String>(
      value: gFFI.abModel.currentName.value,
      onMenuStateChange: (open) {
        if (!open && mounted) _bookFilter.clear();
      },
      onChanged: isOptFixed
          ? null
          : (value) {
              if (value != null) _selectBook(value);
            },
      // Portal style: filled rounded selector, rounded menu in the palette.
      customButton: Obx(() => Container(
            height: 40,
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.only(left: 12, right: 6),
            decoration: homeIconButtonDecoration(context),
            child: Row(children: [
              Expanded(
                  child: DefaultTextStyle.merge(
                      style: const TextStyle(fontWeight: FontWeight.w500),
                      child: buildItem(gFFI.abModel.currentName.value))),
              const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
            ]),
          )),
      underline: const SizedBox.shrink(),
      dropdownStyleData: DropdownStyleData(
        maxHeight: 420,
        padding: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          color: homeFillColor(context),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: MyTheme.color(context).border ?? Colors.transparent),
        ),
      ),
      menuItemStyleData: MenuItemStyleData(
        height: menuItemStyleData.height,
        customHeights: menuItemStyleData.customHeights,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        selectedMenuItemBuilder: (context, child) => Container(
          decoration: BoxDecoration(
            color: MyTheme.tabbar(context).selectedTabBackgroundColor,
            borderRadius: BorderRadius.circular(8),
          ),
          child: child,
        ),
      ),
      items: items,
      isExpanded: true,
      isDense: true,
      dropdownSearchData: DropdownSearchData(
        searchController: _bookFilter,
        searchInnerWidgetHeight: 50,
        searchInnerWidget: Container(
          height: 50,
          padding: const EdgeInsets.only(
            top: 8,
            bottom: 4,
            right: 8,
            left: 8,
          ),
          child: TextFormField(
            expands: true,
            maxLines: null,
            controller: _bookFilter,
            decoration: InputDecoration(
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 8,
              ),
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              prefixIconConstraints:
                  const BoxConstraints(minWidth: 36, minHeight: 20),
              hintText: translate('Search'),
              hintStyle: const TextStyle(fontSize: 13),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ).workaroundFreezeLinuxMint(),
        ),
        searchMatchFn: (item, searchValue) {
          final name = item.value;
          return name != null &&
              gFFI.abModel.translatedName(name).toLowerCase().contains(
                  searchValue.toLowerCase());
        },
      ),
    );
  }

  Widget _buildTagHeader() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(translate('Tags')),
        Listener(
            onPointerDown: (e) {
              final x = e.position.dx;
              final y = e.position.dy;
              menuPos = RelativeRect.fromLTRB(x, y, x, y);
            },
            onPointerUp: (_) => _showMenu(menuPos),
            child: build_more(context, invert: true)),
      ],
    );
  }

  Widget _buildTags() {
    return Obx(() {
      List tags;
      if (gFFI.abModel.sortTags.value) {
        tags = gFFI.abModel.currentAbTags.toList();
        tags.sort();
      } else {
        tags = gFFI.abModel.currentAbTags.toList();
      }
      tags = [kUntagged, ...tags].toList();
      final editPermission = gFFI.abModel.current.canWrite();
      tagBuilder(String e) {
        return AddressBookTag(
            name: e,
            tags: gFFI.abModel.selectedTags,
            onTap: () {
              if (gFFI.abModel.selectedTags.contains(e)) {
                gFFI.abModel.selectedTags.remove(e);
              } else {
                gFFI.abModel.selectedTags.add(e);
              }
            },
            showActionMenu: editPermission);
      }

      gridView(bool isPortrait) => DynamicGridView.builder(
          shrinkWrap: isPortrait,
          gridDelegate: SliverGridDelegateWithWrapping(),
          itemCount: tags.length,
          itemBuilder: (BuildContext context, int index) {
            final e = tags[index];
            return tagBuilder(e);
          });
      final maxHeight = max(MediaQuery.of(context).size.height / 6, 100.0);
      return Obx(() => stateGlobal.isPortrait.isFalse
          ? gridView(false)
          : LimitedBox(maxHeight: maxHeight, child: gridView(true)));
    });
  }

  Widget _buildPeersViews() {
    return Expanded(
      child: Align(
          alignment: Alignment.topLeft,
          child: AddressBookPeersView(
            menuPadding: widget.menuPadding,
          )),
    );
  }

  // Both desktop and classic menus use the same permissions and setters.
  List<_BookSetting> _bookSettings() {
    final model = gFFI.abModel;
    return [
      if (model.legacyMode.value)
        (
          icon: Icons.sort_by_alpha_rounded,
          key: 'Sort tags',
          russianLabel: 'Сортировка меток',
          checked: shouldSortTags(),
          onChanged: isOptionFixed(sortAbTagsOption)
              ? null
              : (bool v) {
                  bind.mainSetLocalOption(
                      key: sortAbTagsOption, value: v ? 'Y' : defaultOptionNo);
                  model.sortTags.value = v;
                },
        ),
      if (model.current.canWrite())
        (
          icon: Icons.sync_rounded,
          key: 'Sync with recent sessions',
          russianLabel: 'Синхронизация сеансов',
          checked: shouldSyncAb(),
          onChanged: isOptionFixed(syncAbOption) ? null : model.setShouldAsync,
        ),
      (
        icon: Icons.filter_alt_outlined,
        key: 'Filter by intersection',
        russianLabel: 'Фильтр по пересечению',
        checked: filterAbTagByIntersection(),
        onChanged: isOptionFixed(filterAbTagOption)
            ? null
            : (bool v) {
                bind.mainSetLocalOption(
                    key: filterAbTagOption, value: v ? 'Y' : defaultOptionNo);
                model.filterByIntersection.value = v;
              },
      ),
    ];
  }

  Future<void> _openWebConsole() async {
    final url = await bind.mainGetApiServer();
    if (await canLaunchUrlString(url)) {
      await launchUrlString(url);
    }
  }

  List<BookMenuItem> _motrixMenuItems() {
    final model = gFFI.abModel;
    final view = peerCardTypeFor(PeerTabIndex.ab);
    final hidden = hideAbTagsPanel.value;
    final settings = _bookSettings();
    String caption(String key, String ru) => motrixText(translate(key), ru);

    return [
      BookMenuItem(Icons.sort_rounded, translate('Sort by'),
          options: motrixSortOptions()),
      BookMenuItem(view.icon, caption('Change view', 'Вид карточек'),
          options: motrixViewOptions(PeerTabIndex.ab)),
      if (gFFI.peerTabModel.currentTabCachedPeers.isNotEmpty)
        BookMenuItem(
          Icons.checklist_rounded,
          caption('Select', 'Выбрать устройства'),
          dividerBefore: true,
          onTap: () => gFFI.peerTabModel.setMultiSelectionMode(true),
        ),
      if (!isOptionFixed(kOptionHideAbTagsPanel))
        BookMenuItem(
          hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
          caption('Toggle Tags', hidden ? 'Показать метки' : 'Скрыть метки'),
          onTap: toggleAbTagsPanel,
        ),
      BookMenuItem(
        Icons.label_off_outlined,
        caption('Unselect all tags', 'Снять выделение меток'),
        onTap: model.unsetSelectedTags,
      ),
      for (final setting in settings)
        BookMenuItem(
          setting.icon,
          caption(setting.key, setting.russianLabel),
          checked: setting.checked,
          dividerBefore: setting == settings.first,
          onTap: setting.onChanged == null
              ? null
              : () => setting.onChanged!(!setting.checked),
        ),
      BookMenuItem(
        Icons.dns_outlined,
        caption('Server', 'Серверы'),
        dividerBefore: true,
        onTap: showTagServersDialog,
      ),
      if (!model.legacyMode.value && model.current.canWrite())
        BookMenuItem(
          Icons.open_in_new_rounded,
          caption('ab_web_console_tip', 'Открыть веб-консоль'),
          onTap: _openWebConsole,
        ),
    ];
  }

  void _showMenu(RelativeRect pos) {
    final canWrite = gFFI.abModel.current.canWrite();
    final items = [
      if (canWrite) ...[
        getEntry(translate("Add ID"), addIdToCurrentAb),
        getEntry(translate("Add Tag"), abAddTag),
      ],
      getEntry(translate("Unselect all tags"), gFFI.abModel.unsetSelectedTags),
      for (final setting in _bookSettings())
        MenuEntrySwitchSync<String>(
          switchType: SwitchType.scheckbox,
          text: translate(setting.key),
          currentValue: setting.checked,
          setter: (value) async => setting.onChanged?.call(value),
          dismissOnClicked: true,
          enabled: (setting.onChanged != null).obs,
        ),
      getEntry(translate("Server"), showTagServersDialog),
      if (!gFFI.abModel.legacyMode.value && canWrite) ...[
        MenuEntryDivider<String>(),
        getEntry(translate("ab_web_console_tip"), _openWebConsole),
      ],
    ];

    mod_menu.showMenu(
      context: context,
      position: pos,
      items: items
          .map((e) => e.build(
              context,
              MenuConfig(
                  commonColor: CustomPopupMenuTheme.commonColor,
                  height: CustomPopupMenuTheme.height,
                  dividerHeight: CustomPopupMenuTheme.dividerHeight)))
          .expand((i) => i)
          .toList(),
      elevation: 8,
    );
  }

  void addIdToCurrentAb() async {
    if (gFFI.abModel.isCurrentAbFull(true)) {
      return;
    }
    var isInProgress = false;
    var passwordVisible = false;
    IDTextEditingController idController = IDTextEditingController(text: '');
    TextEditingController aliasController = TextEditingController(text: '');
    TextEditingController passwordController = TextEditingController(text: '');
    TextEditingController noteController = TextEditingController(text: '');
    final tags = List.of(gFFI.abModel.currentAbTags);
    var selectedTag = List<dynamic>.empty(growable: true).obs;
    final style = TextStyle(fontSize: 14.0);
    String? errorMsg;
    final isCurrentAbShared = !gFFI.abModel.current.isPersonal();

    gFFI.dialogManager.show((setState, close, context) {
      submit() async {
        setState(() {
          isInProgress = true;
          errorMsg = null;
        });
        String id = idController.id;
        if (id.isEmpty) {
          // pass
        } else {
          if (gFFI.abModel.idContainByCurrent(id)) {
            setState(() {
              isInProgress = false;
              errorMsg = translate('ID already exists');
            });
            return;
          }
          var password = '';
          if (isCurrentAbShared) {
            password = passwordController.text;
          }
          String? errMsg2 = await gFFI.abModel.addIdToCurrent(
              id,
              aliasController.text.trim(),
              password,
              selectedTag,
              noteController.text);
          if (errMsg2 != null) {
            setState(() {
              isInProgress = false;
              errorMsg = errMsg2;
            });
            return;
          }
          // final currentPeers
        }
        close();
      }

      double marginBottom = 4;

      row({required Widget label, required Widget input}) {
        makeChild(bool isPortrait) => Row(
              children: [
                !isPortrait
                    ? ConstrainedBox(
                        constraints: const BoxConstraints(minWidth: 100),
                        child: label.marginOnly(right: 10))
                    : SizedBox.shrink(),
                Expanded(
                  child: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 200),
                      child: input),
                ),
              ],
            ).marginOnly(bottom: !isPortrait ? 8 : 0);
        return Obx(() => makeChild(stateGlobal.isPortrait.isTrue));
      }

      return CustomAlertDialog(
        title: Text(translate("Add ID")),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              children: [
                row(
                    label: Row(
                      children: [
                        Text(
                          '*',
                          style: TextStyle(color: Colors.red, fontSize: 14),
                        ),
                        Text(
                          'ID',
                          style: style,
                        ),
                      ],
                    ),
                    input: Obx(() => TextField(
                          controller: idController,
                          inputFormatters: [IDTextInputFormatter()],
                          decoration: InputDecoration(
                              labelText: stateGlobal.isPortrait.isFalse
                                  ? null
                                  : translate('ID'),
                              errorText: errorMsg),
                        ).workaroundFreezeLinuxMint())),
                row(
                  label: Text(
                    translate('Alias'),
                    style: style,
                  ),
                  input: Obx(() => TextField(
                        controller: aliasController,
                        decoration: InputDecoration(
                          labelText: stateGlobal.isPortrait.isFalse
                              ? null
                              : translate('Alias'),
                        ),
                      ).workaroundFreezeLinuxMint()),
                ),
                if (isCurrentAbShared)
                  row(
                      label: Text(
                        translate('Password'),
                        style: style,
                      ),
                      input: Obx(
                        () => TextField(
                          controller: passwordController,
                          obscureText: !passwordVisible,
                          decoration: InputDecoration(
                            labelText: stateGlobal.isPortrait.isFalse
                                ? null
                                : translate('Password'),
                            suffixIcon: IconButton(
                              icon: Icon(
                                  passwordVisible
                                      ? Icons.visibility
                                      : Icons.visibility_off,
                                  color: MyTheme.lightTheme.primaryColor),
                              onPressed: () {
                                setState(() {
                                  passwordVisible = !passwordVisible;
                                });
                              },
                            ),
                          ),
                        ).workaroundFreezeLinuxMint(),
                      )),
                row(
                    label: Text(
                      translate('Note'),
                      style: style,
                    ),
                    input: Obx(
                      () => TextField(
                        controller: noteController,
                        maxLines: 3,
                        minLines: 1,
                        maxLength: 300,
                        decoration: InputDecoration(
                          labelText: stateGlobal.isPortrait.isFalse
                              ? null
                              : translate('Note'),
                        ),
                      ).workaroundFreezeLinuxMint(),
                    )),
                if (gFFI.abModel.currentAbTags.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      translate('Tags'),
                      style: style,
                    ),
                  ).marginOnly(top: 8, bottom: marginBottom),
                if (gFFI.abModel.currentAbTags.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      children: tags
                          .map((e) => AddressBookTag(
                              name: e,
                              tags: selectedTag,
                              onTap: () {
                                if (selectedTag.contains(e)) {
                                  selectedTag.remove(e);
                                } else {
                                  selectedTag.add(e);
                                }
                              },
                              showActionMenu: false))
                          .toList(growable: false),
                    ),
                  ),
              ],
            ),
            const SizedBox(
              height: 4.0,
            ),
            if (!gFFI.abModel.current.isPersonal())
              Row(children: [
                Icon(Icons.info, color: Colors.amber).marginOnly(right: 4),
                Text(
                  translate('share_warning_tip'),
                  style: TextStyle(fontSize: 12),
                )
              ]).marginSymmetric(vertical: 10),
            // NOT use Offstage to wrap LinearProgressIndicator
            if (isInProgress) const LinearProgressIndicator(),
          ],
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

  void abAddTag() async {
    var field = "";
    var msg = "";
    var isInProgress = false;
    TextEditingController controller = TextEditingController(text: field);
    gFFI.dialogManager.show((setState, close, context) {
      submit() async {
        setState(() {
          msg = "";
          isInProgress = true;
        });
        field = controller.text.trim();
        if (field.isEmpty) {
          // pass
        } else {
          final tags = field.trim().split(RegExp(r"[\s,;\n]+"));
          field = tags.join(',');
          for (var t in [kUntagged, translate(kUntagged)]) {
            if (tags.contains(t)) {
              BotToast.showText(
                  contentColor: Colors.red, text: 'Tag name cannot be "$t"');
              isInProgress = false;
              return;
            }
          }
          gFFI.abModel.addTags(tags);
          // final currentPeers
        }
        close();
      }

      return CustomAlertDialog(
        title: Text(translate("Add Tag")),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(translate("whitelist_sep")),
            const SizedBox(
              height: 8.0,
            ),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    maxLines: null,
                    decoration: InputDecoration(
                      errorText: msg.isEmpty ? null : translate(msg),
                    ),
                    controller: controller,
                    autofocus: true,
                  ).workaroundFreezeLinuxMint(),
                ),
              ],
            ),
            const SizedBox(
              height: 4.0,
            ),
            // NOT use Offstage to wrap LinearProgressIndicator
            if (isInProgress) const LinearProgressIndicator(),
          ],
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
}

class AddressBookTag extends StatelessWidget {
  final String name;
  final RxList<dynamic> tags;
  final Function()? onTap;
  final bool showActionMenu;

  const AddressBookTag(
      {Key? key,
      required this.name,
      required this.tags,
      this.onTap,
      this.showActionMenu = true})
      : super(key: key);

  @override
  Widget build(BuildContext context) {
    var pos = RelativeRect.fill;

    void setPosition(TapDownDetails e) {
      final x = e.globalPosition.dx;
      final y = e.globalPosition.dy;
      pos = RelativeRect.fromLTRB(x, y, x, y);
    }

    const double radius = 8;
    final isUnTagged = name == kUntagged;
    final showAction = showActionMenu && !isUnTagged;
    return GestureDetector(
      onTap: onTap,
      onTapDown: showAction ? setPosition : null,
      onSecondaryTapDown: showAction ? setPosition : null,
      onSecondaryTap: showAction ? () => _showMenu(context, pos) : null,
      onLongPress: showAction ? () => _showMenu(context, pos) : null,
      // Pill chips: visible resting fill, the tag colour when selected.
      child: Obx(() => Container(
            decoration: BoxDecoration(
                color: tags.contains(name)
                    ? gFFI.abModel.getCurrentAbTagColor(name)
                    : homeFillColor(context),
                borderRadius: BorderRadius.circular(999)),
            margin: const EdgeInsets.symmetric(horizontal: 3.0, vertical: 3.0),
            padding: const EdgeInsets.symmetric(vertical: 3.0, horizontal: 10.0),
            child: IntrinsicWidth(
              child: Row(
                children: [
                  if (!isUnTagged)
                    Container(
                      width: radius,
                      height: radius,
                      decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: tags.contains(name)
                              ? Colors.white
                              : gFFI.abModel.getCurrentAbTagColor(name)),
                    ).marginOnly(right: radius / 2),
                  Expanded(
                    child: Text(isUnTagged ? translate(name) : name,
                        style: TextStyle(
                            overflow: TextOverflow.ellipsis,
                            color: tags.contains(name) ? Colors.white : null)),
                  ),
                ],
              ),
            ),
          )),
    );
  }

  void _showMenu(BuildContext context, RelativeRect pos) =>
      showTagMenu(context, name, pos);

  static void showTagMenu(BuildContext context, String name, RelativeRect pos) {
    final items = [
      getEntry(translate("Rename"), () {
        renameDialog(
            oldName: name,
            validator: (String? newName) {
              if (newName == null || newName.isEmpty) {
                return translate('Can not be empty');
              }
              if (newName != name &&
                  gFFI.abModel.currentAbTags.contains(newName)) {
                return translate('Already exists');
              }
              return null;
            },
            onSubmit: (String newName) {
              if (name != newName) {
                gFFI.abModel.renameTag(name, newName);
              }
              Future.delayed(Duration.zero, () => Get.back());
            },
            onCancel: () {
              Future.delayed(Duration.zero, () => Get.back());
            });
      }),
      getEntry(translate(translate('Change Color')), () async {
        final model = gFFI.abModel;
        Color oldColor = model.getCurrentAbTagColor(name);
        Color newColor = await showColorPickerDialog(
          context,
          oldColor,
          pickersEnabled: {
            ColorPickerType.accent: false,
            ColorPickerType.wheel: true,
          },
          pickerTypeLabels: {
            ColorPickerType.primary: translate("Primary Color"),
            ColorPickerType.wheel: translate("HSV Color"),
          },
          actionButtons: ColorPickerActionButtons(
              dialogOkButtonLabel: translate("OK"),
              dialogCancelButtonLabel: translate("Cancel")),
          showColorCode: true,
        );
        if (oldColor != newColor) {
          model.setTagColor(name, newColor);
        }
      }),
      getEntry(translate("Server"), () => editTagServerDialog(name)),
      getEntry(translate("Delete"), () {
        gFFI.abModel.deleteTag(name);
        Future.delayed(Duration.zero, () => Get.back());
      }),
    ];

    mod_menu.showMenu(
      context: context,
      position: pos,
      items: items
          .map((e) => e.build(
              context,
              MenuConfig(
                  commonColor: CustomPopupMenuTheme.commonColor,
                  height: CustomPopupMenuTheme.height,
                  dividerHeight: CustomPopupMenuTheme.dividerHeight)))
          .expand((i) => i)
          .toList(),
      elevation: 8,
    );
  }
}

MenuEntryButton<String> getEntry(String title, VoidCallback proc) {
  return MenuEntryButton<String>(
    childBuilder: (TextStyle? style) => Text(
      title,
      style: style,
    ),
    proc: proc,
    dismissOnClicked: true,
  );
}

/// Сервер из общего реестра портала (`GET /api/v1/servers`).
class TagServerEntry {
  final String name;
  final String host;
  final String key;
  final List<String> defaultTags;

  const TagServerEntry({
    this.name = '',
    required this.host,
    this.key = '',
    this.defaultTags = const [],
  });

  /// Подпись для выпадающего списка: `название (host:port)` или просто адрес.
  String get label => name.isEmpty || name == host ? host : '$name ($host)';

  Map<String, dynamic> toJson() => {
        'name': name,
        'host': host,
        'key': key,
        'default_tags': defaultTags,
      };

  static TagServerEntry? fromJson(dynamic json) {
    if (json is! Map) return null;
    final host = (json['host'] ?? '').toString().trim();
    if (host.isEmpty) return null;
    return TagServerEntry(
      name: (json['name'] ?? '').toString().trim(),
      host: host,
      defaultTags: json['default_tags'] is List
          ? (json['default_tags'] as List).whereType<String>().toList()
          : const [],
      key: (json['public_key'] ?? json['key'] ?? '').toString().trim(),
    );
  }

  static TagServerEntry? byHost(List<TagServerEntry> list, String? host) {
    for (final s in list) {
      if (s.host == host) return s;
    }
    return null;
  }
}

/// Последний удачно полученный общий реестр серверов (кэш: список доступен и
/// когда портал недоступен).
List<TagServerEntry> loadCachedTagServers() {
  final raw = bind.mainGetLocalOption(key: kOptionTagServerList);
  if (raw.isEmpty) return [];
  try {
    final decoded = jsonDecode(raw);
    if (decoded is List) {
      return decoded
          .map(TagServerEntry.fromJson)
          .whereType<TagServerEntry>()
          .toList();
    }
  } catch (e) {
    debugPrint('Invalid $kOptionTagServerList: $e');
  }
  return [];
}

void _saveCachedTagServers(List<TagServerEntry> list) {
  bind.mainSetLocalOption(
      key: kOptionTagServerList,
      value: jsonEncode(list.map((e) => e.toJson()).toList()));
}

String _portalBase() => bind.mainGetInventoryPortalBase().trim();

String _portalToken() => bind.mainGetInventoryPortalToken().trim();

/// Тянет общий реестр серверов с портала учёта; при ошибке отдаёт последний кэш.
Future<List<TagServerEntry>> fetchTagServers() async {
  final base = _portalBase();
  if (base.isEmpty) return loadCachedTagServers();
  try {
    final resp = await http.get(
      Uri.parse('$base/api/v1/servers'),
      headers: {'Authorization': 'Bearer ${_portalToken()}'},
    ).timeout(const Duration(seconds: 3));
    if (resp.statusCode == 200) {
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      if (decoded is List) {
        final list = decoded
            .map(TagServerEntry.fromJson)
            .whereType<TagServerEntry>()
            .toList();
        _saveCachedTagServers(list);
        return list;
      }
    }
    var error = '';
    try {
      final body = jsonDecode(utf8.decode(resp.bodyBytes));
      if (body is Map) error = (body['message'] ?? body['code'] ?? '').toString();
    } catch (_) {
      error = utf8.decode(resp.bodyBytes, allowMalformed: true).trim();
    }
    if (error.isNotEmpty) {
      debugPrint('tag servers: HTTP ${resp.statusCode}: $error');
    }
  } catch (e) {
    debugPrint('tag servers: $e');
  }
  return loadCachedTagServers();
}

/// Loads the local `tag -> {server, key}` mapping used to connect peers of a
/// given address book tag through a custom RustDesk server.
Map<String, dynamic> loadTagRendezvousServers() {
  final raw = bind.mainGetLocalOption(key: kOptionTagRendezvousServers);
  if (raw.isEmpty) return {};
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return decoded.cast<String, dynamic>();
    }
  } catch (e) {
    debugPrint('Invalid $kOptionTagRendezvousServers: $e');
  }
  return {};
}

void saveTagRendezvousServers(Map<String, dynamic> map) {
  bind.mainSetLocalOption(
      key: kOptionTagRendezvousServers, value: jsonEncode(map));
}

String _tagServerLabel(dynamic entry) {
  if (entry is Map) {
    final server = (entry['server'] ?? '').toString();
    final key = (entry['key'] ?? '').toString();
    if (server.isNotEmpty) {
      if (key.isEmpty) {
        return '$server — ${translate('Public key is required for the custom server')}';
      }
      return server;
    }
  }
  return '-';
}

/// Prefer an explicit local override, then the first centrally assigned tag.
Future<TagRendezvousServer?> resolvePeerTagServer(Iterable<dynamic> tags) async {
  final local = tagRendezvousServer(tags);
  if (local != null || tags.isEmpty) return local;
  final servers = await fetchTagServers();
  for (final tag in tags) {
    for (final server in servers) {
      if (server.defaultTags.contains(tag)) {
        return TagRendezvousServer(server.host, server.key);
      }
    }
  }
  return null;
}

/// Sets or clears the custom server (and its public key) for [tag].
///
/// Сервер выбирается из общего реестра портала (`GET /api/v1/servers`), ключ
/// подставляется из реестра. Ручной ввод остаётся запасным вариантом для
/// серверов, которых нет в общем списке.
Future<void> editTagServerDialog(String tag) async {
  final map = loadTagRendezvousServers();
  final entry = map[tag];
  final currentServer =
      entry is Map ? (entry['server'] ?? '').toString().trim() : '';
  final servers = await fetchTagServers();
  final serverController = TextEditingController(text: currentServer);
  final keyController = TextEditingController(
      text: entry is Map ? (entry['key'] ?? '').toString() : '');
  var manual =
      servers.isEmpty || TagServerEntry.byHost(servers, currentServer) == null;
  var serverListExpanded = false;
  gFFI.dialogManager.show((setState, close, context) {
    submit() {
      final server = serverController.text.trim();
      final key = keyController.text.trim();
      if (server.isEmpty) {
        map.remove(tag);
      } else if (key.isEmpty) {
        showToast(translate('Public key is required for the custom server'));
        return;
      } else {
        map[tag] = {'server': server, 'key': key};
      }
      saveTagRendezvousServers(map);
      close();
    }

    cancel() => close();

    return CustomAlertDialog(
      title: Text('${translate('Server')}: $tag'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final server in servers.where((s) => s.defaultTags.contains(tag)))
            Text('${translate('Default')}: ${server.label}'),
          if (!manual)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(4),
                  onTap: () =>
                      setState(() => serverListExpanded = !serverListExpanded),
                  child: InputDecorator(
                    decoration: InputDecoration(
                      labelText: translate('Shared server list'),
                      suffixIcon: Icon(serverListExpanded
                          ? Icons.arrow_drop_up
                          : Icons.arrow_drop_down),
                    ),
                    child: Text(
                      TagServerEntry.byHost(
                              servers, serverController.text.trim())
                          ?.label ??
                          serverController.text.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (serverListExpanded) ...[
                  const SizedBox(height: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 180),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(
                            color: Theme.of(context).dividerColor),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: servers.length,
                        itemBuilder: (context, index) {
                          final server = servers[index];
                          final selected = server.host ==
                              serverController.text.trim();
                          return ListTile(
                            dense: true,
                            selected: selected,
                            title: Text(server.label,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis),
                            trailing: selected
                                ? const Icon(Icons.check, size: 18)
                                : null,
                            onTap: () {
                              serverController.text = server.host;
                              keyController.text = server.key;
                              setState(() => serverListExpanded = false);
                            },
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ],
            ),
          if (manual) ...[
            TextField(
              controller: serverController,
              autofocus: true,
              decoration: const InputDecoration(hintText: 'host:port'),
            ).workaroundFreezeLinuxMint(),
            const SizedBox(height: 12),
            TextField(
              controller: keyController,
              decoration: InputDecoration(hintText: translate('Public Key')),
            ).workaroundFreezeLinuxMint(),
          ],
          if (!manual && serverController.text.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            TextField(
              controller: keyController,
              enabled: false,
              decoration: InputDecoration(hintText: translate('Public Key')),
            ).workaroundFreezeLinuxMint(),
          ],
          if (servers.isNotEmpty) ...[
            const SizedBox(height: 4),
            TextButton(
              onPressed: () => setState(() => manual = !manual),
              child: Text(manual
                  ? translate('Shared server list')
                  : translate('Other server (manual input)')),
            ),
          ],
        ],
      ),
      actions: [
        dialogButton('Cancel', onPressed: cancel, isOutline: true),
        dialogButton('OK', onPressed: submit),
      ],
      onSubmit: submit,
      onCancel: cancel,
    );
  });
}

/// Lists address book tags and lets the user set a custom server for each.
Future<void> showTagServersDialog() async {
  final map = loadTagRendezvousServers();
  final servers = await fetchTagServers();
  final tags = <String>{
    ...gFFI.abModel.currentAbTags.map((e) => e.toString()),
    ...map.keys,
  }.toList()
    ..sort();
  gFFI.dialogManager.show((setState, close, context) {
    return CustomAlertDialog(
      title: Text(translate('Server')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${translate('Shared server list')}: ${servers.length}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            if (tags.isEmpty) Text(translate('Tags')),
            for (final tag in tags)
              ListTile(
                dense: true,
                title: Text(tag),
                subtitle: Text(_tagServerLabel(map[tag])),
                trailing: const Icon(Icons.edit_rounded, size: 18),
                onTap: () {
                  close();
                  unawaited(editTagServerDialog(tag));
                },
              ),
          ],
        ),
      ),
      actions: [
        dialogButton('Close', onPressed: close, isOutline: true),
      ],
      onCancel: close,
    );
  });
}
