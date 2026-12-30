import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

typedef BookTab = ({String name, String label, int? count, bool personal});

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
      return IconButton(
        constraints: const BoxConstraints.tightFor(width: 34, height: 34),
        padding: EdgeInsets.zero,
        icon: const Icon(Icons.search_rounded, size: 18),
        tooltip: '${widget.hint} (Ctrl+F)',
        onPressed: _open,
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

/// Use the searchable picker when the translated names do not fit as tabs.
class MotrixBookTabs extends StatelessWidget {
  final List<BookTab> books;
  final String current;
  final ValueChanged<String>? onSelect;
  final WidgetBuilder compact;

  const MotrixBookTabs({
    super.key,
    required this.books,
    required this.current,
    required this.onSelect,
    required this.compact,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    const countStyle = TextStyle(fontSize: 11, fontWeight: FontWeight.w600);
    return LayoutBuilder(builder: (context, constraints) {
      double remaining = constraints.maxWidth;
      for (final book in books) {
        remaining -= 42 + _textWidth(context, book.label, _tabStyle);
        if (book.count != null) {
          remaining -= 17 + _textWidth(context, '${book.count}', countStyle);
        }
        if (remaining < 0) return compact(context);
      }
      return Row(
          children: books.map((book) {
        final selected = book.name == current;
        final color =
            selected ? accent : theme.colorScheme.onSurface.withOpacity(.75);
        return Semantics(
          selected: selected,
          button: true,
          child: InkWell(
            onTap: selected || onSelect == null
                ? null
                : () => onSelect!(book.name),
            child: Container(
              constraints: const BoxConstraints(minHeight: 40),
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                  border: Border(
                      bottom: BorderSide(
                width: 2,
                color: selected ? accent : Colors.transparent,
              ))),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(
                    book.personal
                        ? Icons.person_outline_rounded
                        : Icons.menu_book_rounded,
                    size: 16,
                    color: color),
                const SizedBox(width: 6),
                Text(book.label, style: _tabStyle.copyWith(color: color)),
                if (book.count != null) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: color.withOpacity(selected ? .12 : .06),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text('${book.count}',
                        style: countStyle.copyWith(color: color)),
                  ),
                ],
              ]),
            ),
          ),
        );
      }).toList());
    });
  }
}

/// One row by default. Keep active filters accessible when the window narrows.
class MotrixBookTags extends StatefulWidget {
  final List<String> tags;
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
      final radius = BorderRadius.circular(6);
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
                  ? Color.alphaBlend(
                      accent.withOpacity(.12), theme.colorScheme.surface)
                  : theme.colorScheme.surface,
              shape: RoundedRectangleBorder(
                borderRadius: radius,
                side: BorderSide(color: selected ? accent : theme.dividerColor),
              ),
              child: InkWell(
                borderRadius: radius,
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
