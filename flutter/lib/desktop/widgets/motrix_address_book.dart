import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

typedef BookTab = ({String name, String label, int? count});
typedef BookAction = ({String label, VoidCallback onPressed});

class MotrixBookToolbar extends StatelessWidget {
  final Color fillColor;
  final MotrixBookSearch search;
  final BookAction refresh;
  final bool refreshing;
  final BookAction? addId;
  final BookAction? addTag;

  const MotrixBookToolbar({
    super.key,
    required this.fillColor,
    required this.search,
    required this.refresh,
    required this.refreshing,
    this.addId,
    this.addTag,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
      decoration: BoxDecoration(
        color: fillColor,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Flexible(child: search),
        _bookButton(Icons.refresh_rounded, refresh, busy: refreshing),
        if (addId case final action?)
          _bookButton(Icons.add_to_queue_rounded, action),
        if (addTag case final action?)
          _bookButton(Icons.new_label_outlined, action),
      ]),
    );
  }
}

Widget _bookButton(IconData icon, BookAction action, {bool busy = false}) {
  return SizedBox.square(
    dimension: 34,
    child: IconButton(
      padding: EdgeInsets.zero,
      icon: busy
          ? const SizedBox.square(
              dimension: 14, child: CircularProgressIndicator(strokeWidth: 1.6))
          : Icon(icon, size: 18),
      tooltip: action.label,
      onPressed: busy ? null : action.onPressed,
    ),
  );
}

class MotrixBookSearch extends StatefulWidget {
  final String query;
  final String hint;
  final String closeLabel;
  final ValueChanged<String> onChanged;

  const MotrixBookSearch({
    super.key,
    required this.query,
    required this.hint,
    required this.closeLabel,
    required this.onChanged,
  });

  @override
  State<MotrixBookSearch> createState() => _MotrixBookSearchState();
}

class _MotrixBookSearchState extends State<MotrixBookSearch> {
  late final _controller = TextEditingController(text: widget.query);
  late bool _expanded = widget.query.isNotEmpty;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_shortcut);
  }

  @override
  void didUpdateWidget(MotrixBookSearch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != _controller.text) {
      _controller.text = widget.query;
      _expanded = widget.query.isNotEmpty;
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_shortcut);
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool _shortcut(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.keyF ||
        !HardwareKeyboard.instance.isControlPressed ||
        Focus.maybeOf(context, scopeOk: true)?.descendantsAreFocusable ==
            false ||
        ModalRoute.of(context)?.isCurrent != true) return false;
    _open();
    return true;
  }

  void _open() {
    setState(() => _expanded = true);
    _focus.requestFocus();
    _controller.selection =
        TextSelection(baseOffset: 0, extentOffset: _controller.text.length);
  }

  void _close() {
    _controller.clear();
    widget.onChanged('');
    setState(() => _expanded = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!_expanded) {
      return _bookButton(
        Icons.search_rounded,
        (label: '${widget.hint} (Ctrl+F)', onPressed: _open),
      );
    }
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
      child: Container(
        width: 188,
        height: 32,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(children: [
          const SizedBox(width: 8),
          const Icon(Icons.search_rounded, size: 16),
          const SizedBox(width: 6),
          Expanded(
              child: TextField(
            controller: _controller,
            focusNode: _focus,
            onChanged: widget.onChanged,
            textAlignVertical: TextAlignVertical.center,
            style: const TextStyle(fontSize: 13),
            decoration: InputDecoration.collapsed(hintText: widget.hint),
          )),
          IconButton(
            constraints: const BoxConstraints.tightFor(width: 30, height: 30),
            padding: EdgeInsets.zero,
            icon: const Icon(Icons.close, size: 16),
            tooltip: widget.closeLabel,
            onPressed: _close,
          ),
        ]),
      ),
    );
  }
}

const _tabStyle = TextStyle(fontSize: 13, fontWeight: FontWeight.w600);
const _tagStyle = TextStyle(fontSize: 12, fontWeight: FontWeight.w500);

double _textWidth(BuildContext context, String label, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(
        text: label, style: DefaultTextStyle.of(context).style.merge(style)),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width.ceilToDouble();
  painter.dispose();
  return width;
}

/// Keep the same segmented strip when search or a narrow window takes space.
class MotrixBookTabs extends StatefulWidget {
  final List<BookTab> books;
  final String current;
  final ValueChanged<String>? onSelect;
  final Color fillColor;

  const MotrixBookTabs({
    super.key,
    required this.books,
    required this.current,
    required this.onSelect,
    required this.fillColor,
  });

  @override
  State<MotrixBookTabs> createState() => _MotrixBookTabsState();
}

class _MotrixBookTabsState extends State<MotrixBookTabs> {
  static const _arrowWidth = 28.0;
  static const _duration = Duration(milliseconds: 160);
  static const _countStyle =
      TextStyle(fontSize: 11, fontWeight: FontWeight.w500);
  final _scroll = ScrollController(keepScrollOffset: false);
  final _selected = GlobalKey();
  bool _canBack = false;
  bool _canForward = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_updateArrows);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(MotrixBookTabs oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.current != oldWidget.current) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _revealCurrent());
    }
  }

  void _revealCurrent() {
    if (!mounted || !_scroll.hasClients) return;
    final target = _selected.currentContext?.findRenderObject();
    if (target != null) {
      _scroll.position.ensureVisible(target, alignment: .5);
    }
  }

  void _updateArrows() {
    final position = _scroll.position;
    final back = position.extentBefore > .5;
    final forward = position.extentAfter > .5;
    if (_canBack == back && _canForward == forward) return;
    setState(() {
      _canBack = back;
      _canForward = forward;
    });
  }

  void _wheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) return;
    if (event.scrollDelta.dy > 0 ? !_canForward : !_canBack) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (_scroll.hasClients) {
        _scroll.position.pointerScroll(event.scrollDelta.dy);
      }
    });
  }

  void _page(bool forward) {
    final position = _scroll.position;
    final delta =
        forward ? position.viewportDimension : -position.viewportDimension;
    position.animateTo(
      (position.pixels + delta).clamp(0.0, position.maxScrollExtent).toDouble(),
      duration: _duration,
      curve: Curves.easeOut,
    );
  }

  Widget _arrow(BuildContext context, bool forward) {
    final strings = MaterialLocalizations.of(context);
    final enabled = forward ? _canForward : _canBack;
    return SizedBox.square(
      dimension: _arrowWidth,
      child: IconButton(
        tooltip:
            forward ? strings.nextPageTooltip : strings.previousPageTooltip,
        padding: EdgeInsets.zero,
        icon:
            Icon(forward ? Icons.chevron_right : Icons.chevron_left, size: 18),
        onPressed: enabled ? () => _page(forward) : null,
      ),
    );
  }

  Widget _strip(BuildContext context, Widget content, double width) {
    final scrollView = ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
      child: SingleChildScrollView(
        controller: _scroll,
        scrollDirection: Axis.horizontal,
        child: content,
      ),
    );
    // Soften the cut through partially visible names at each scrollable edge.
    final fill = widget.fillColor;
    final clear = fill.withOpacity(0);
    final fade = 12 / math.max(width, 24);
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        gradient: !_canBack && !_canForward
            ? null
            : LinearGradient(
                begin: AlignmentDirectional.centerStart,
                end: AlignmentDirectional.centerEnd,
                colors: [
                  _canBack ? fill : clear,
                  clear,
                  clear,
                  _canForward ? fill : clear
                ],
                stops: [0, fade, 1 - fade, 1],
              ),
      ),
      child: scrollView,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text =
        theme.textTheme.titleLarge?.color ?? theme.colorScheme.onSurface;
    final active = theme.brightness == Brightness.dark
        ? const Color(0xFF0A0A0A)
        : Colors.white;
    final height =
        math.max(28.0, MediaQuery.textScalerOf(context).scale(18) + 10);
    final radius = BorderRadius.circular(999);
    return LayoutBuilder(builder: (context, constraints) {
      final width = math.max(0.0, constraints.maxWidth - 8);
      double names = 0, counts = 0;
      for (final book in widget.books) {
        names += 24 + _textWidth(context, book.label, _tabStyle);
        if (names > width) break;
        if (book.count != null) {
          counts += 6 + _textWidth(context, '${book.count}', _countStyle);
        }
      }
      final showCounts = names + counts <= width;
      final arrows = names > width && widget.books.length > 1 && width >= 112;
      final maxTab = width - (arrows ? 2 * _arrowWidth : 0);

      Widget segment(BookTab book) {
        final selected = book.name == widget.current;
        return Semantics(
          key: ValueKey(book.name),
          selected: selected,
          button: true,
          child: Tooltip(
            message: book.count == null
                ? book.label
                : '${book.label} · ${book.count}',
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxTab),
              child: AnimatedContainer(
                duration: _duration,
                height: height,
                decoration: BoxDecoration(
                  color: selected ? active : Colors.transparent,
                  borderRadius: radius,
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: radius,
                    hoverColor: text.withOpacity(.06),
                    onTap: selected || widget.onSelect == null
                        ? null
                        : () => widget.onSelect!(book.name),
                    child: Padding(
                      key: selected ? _selected : null,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Flexible(
                            child: Text(
                          book.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _tabStyle.copyWith(
                            fontWeight:
                                selected ? FontWeight.w600 : FontWeight.w500,
                            color: selected ? text : text.withOpacity(.7),
                          ),
                        )),
                        if (showCounts && book.count != null) ...[
                          const SizedBox(width: 6),
                          Text('${book.count}',
                              style: _countStyle.copyWith(
                                  color: text.withOpacity(.65))),
                        ],
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }

      final content = Row(
        mainAxisSize: MainAxisSize.min,
        children: widget.books.map(segment).toList(),
      );
      return NotificationListener<ScrollMetricsNotification>(
        onNotification: (_) {
          _revealCurrent();
          _updateArrows();
          return false;
        },
        child: Listener(
          onPointerSignal: _wheel,
          child: Container(
            decoration:
                BoxDecoration(color: widget.fillColor, borderRadius: radius),
            padding: const EdgeInsets.all(4),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (arrows) _arrow(context, false),
              Flexible(child: _strip(context, content, maxTab)),
              if (arrows) _arrow(context, true),
            ]),
          ),
        ),
      );
    });
  }
}

/// One row by default. Keep active filters accessible when the window narrows.
class MotrixBookTags extends StatefulWidget {
  final List<String> tags;
  final Color fillColor;
  final Set<String> selected;
  final String allLabel;
  final String moreLabel;
  final String collapseLabel;
  final String Function(String) label;
  final Color? Function(String) color;
  final ValueChanged<String?> onSelect;
  final void Function(String, Offset)? onManage;

  const MotrixBookTags({
    super.key,
    required this.tags,
    required this.fillColor,
    required this.selected,
    required this.allLabel,
    required this.moreLabel,
    required this.collapseLabel,
    required this.label,
    required this.color,
    required this.onSelect,
    this.onManage,
  });

  @override
  State<MotrixBookTags> createState() => _MotrixBookTagsState();
}

class _MotrixBookTagsState extends State<MotrixBookTags> {
  bool expanded = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    const gap = 6.0;
    final height =
        math.max(27.0, MediaQuery.textScalerOf(context).scale(16) + 10);
    final labels = widget.tags;

    Widget chip(String? tag) {
      final all = tag == null;
      final selected =
          all ? widget.selected.isEmpty : widget.selected.contains(tag);
      final label = all ? widget.allLabel : widget.label(tag);
      final color = all ? null : widget.color(tag);
      final manage = widget.onManage;
      final editable = manage != null && tag != null && color != null;
      final radius = BorderRadius.circular(999);
      return Semantics(
        selected: selected,
        button: true,
        child: Tooltip(
          message: label,
          child: GestureDetector(
            onSecondaryTapUp:
                editable ? (e) => manage(tag, e.globalPosition) : null,
            onLongPressStart:
                editable ? (e) => manage(tag, e.globalPosition) : null,
            child: Material(
              color: selected
                  ? Color.alphaBlend(accent.withOpacity(.14), widget.fillColor)
                  : widget.fillColor,
              borderRadius: radius,
              child: InkWell(
                borderRadius: radius,
                hoverColor: accent.withOpacity(.08),
                onTap: () => widget.onSelect(tag),
                child: Container(
                  height: height,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (selected)
                      Icon(Icons.check_rounded, color: accent, size: 14)
                    else if (color != null)
                      Icon(Icons.circle, color: color, size: 8),
                    if (selected || color != null) const SizedBox(width: 5),
                    Flexible(
                        child: Text(label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _tagStyle.copyWith(
                                color: selected ? accent : null))),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final active = labels.where(widget.selected.contains);
      final inactive = labels.where((tag) => !widget.selected.contains(tag));
      final visible = <String>[];
      double used = 35 + _textWidth(context, widget.allLabel, _tagStyle);
      final reserve = 32 +
          _textWidth(
              context, '${widget.moreLabel} ${labels.length}', _tagStyle);
      var withoutMore = 0;
      for (final tag in active.followedBy(inactive)) {
        used += gap + 35 + _textWidth(context, widget.label(tag), _tagStyle);
        if (used > width && !widget.selected.contains(tag)) break;
        withoutMore++;
        if (used + reserve + gap <= width || widget.selected.contains(tag)) {
          visible.add(tag);
        }
      }
      final overflow = withoutMore < labels.length;
      final shown = !overflow || expanded ? labels : visible;
      final hidden = labels.length - visible.length;
      return ConstrainedBox(
        constraints: BoxConstraints(maxHeight: 3 * height + 2 * gap),
        child: SingleChildScrollView(
          primary: false,
          child: Wrap(spacing: gap, runSpacing: gap, children: [
            chip(null),
            ...shown.map(chip),
            if (overflow)
              InkWell(
                borderRadius: BorderRadius.circular(6),
                onTap: () => setState(() => expanded = !expanded),
                child: SizedBox(
                  height: height,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const SizedBox(width: 5),
                    Flexible(
                        child: Text(
                            expanded
                                ? widget.collapseLabel
                                : '${widget.moreLabel} $hidden',
                            style: _tagStyle.copyWith(color: accent),
                            overflow: TextOverflow.ellipsis)),
                    Icon(expanded ? Icons.expand_less : Icons.expand_more,
                        size: 16, color: accent),
                    const SizedBox(width: 5),
                  ]),
                ),
              ),
          ]),
        ),
      );
    });
  }
}
