import 'package:flutter/material.dart';

class BookMenuItem {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool? checked;
  final bool dividerBefore;
  final List<BookMenuItem> options;

  const BookMenuItem(
    this.icon,
    this.label, {
    this.onTap,
    this.checked,
    this.dividerBefore = false,
    this.options = const [],
  });
}

/// Both levels use the same anchored menu, including its scrolling and focus.
class MotrixBookMenuButton extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final String tooltip;
  final Color fillColor;
  final List<BookMenuItem> Function() items;

  const MotrixBookMenuButton({
    super.key,
    this.icon = Icons.more_vert,
    this.enabled = true,
    required this.tooltip,
    required this.fillColor,
    required this.items,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 32,
      height: 36,
      child: PopupMenuButton<VoidCallback>(
        enabled: enabled,
        icon: Icon(icon, size: 18),
        tooltip: tooltip,
        padding: EdgeInsets.zero,
        position: PopupMenuPosition.under,
        offset: const Offset(0, 4),
        color: fillColor,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: Theme.of(context).dividerColor),
        ),
        constraints: const BoxConstraints.tightFor(width: 308),
        itemBuilder: (_) => [_BookMenuPanel(items())],
        onSelected: (action) => action(),
      ),
    );
  }
}

class _BookMenuPanel extends PopupMenuEntry<VoidCallback> {
  final List<BookMenuItem> items;

  const _BookMenuPanel(this.items);

  // The actual height depends on permissions, text size and the active page.
  @override
  double get height => 0;

  @override
  bool represents(VoidCallback? value) => false;

  @override
  State<_BookMenuPanel> createState() => _BookMenuPanelState();
}

class _BookMenuPanelState extends State<_BookMenuPanel> {
  BookMenuItem? _page;

  @override
  Widget build(BuildContext context) {
    final page = _page;
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (page != null) ...[
            _row(
              BookMenuItem(Icons.arrow_back_rounded, page.label),
              () => setState(() => _page = null),
              back: true,
            ),
            Divider(height: 9, color: colors.onSurface.withOpacity(.1)),
          ],
          for (final item in page?.options ?? widget.items) ...[
            if (item.dividerBefore)
              Divider(height: 9, color: colors.onSurface.withOpacity(.1)),
            _row(item, _handler(item)),
          ],
        ],
      ),
    );
  }

  VoidCallback? _handler(BookMenuItem item) {
    if (item.options.isNotEmpty) {
      return () => setState(() => _page = item);
    }
    final action = item.onTap;
    return action == null ? null : () => Navigator.pop(context, action);
  }

  Widget _row(BookMenuItem item, VoidCallback? onTap, {bool back = false}) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final choices =
        _page != null || widget.items.every((entry) => entry.checked != null);
    final selected = choices && item.checked == true;
    final color = onTap == null
        ? theme.disabledColor
        : selected
            ? accent
            : theme.colorScheme.onSurface;
    final radius = BorderRadius.circular(10);
    return Semantics(
      button: true,
      enabled: onTap != null,
      checked: item.checked,
      label: back ? MaterialLocalizations.of(context).backButtonTooltip : null,
      child: Material(
        color: selected ? accent.withOpacity(.14) : Colors.transparent,
        borderRadius: radius,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          hoverColor: accent.withOpacity(.1),
          focusColor: accent.withOpacity(.12),
          child: Container(
            constraints: const BoxConstraints(minHeight: 36),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(children: [
              Icon(item.icon,
                  size: 17, color: color.withOpacity(onTap == null ? .35 : .8)),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(
                item.label,
                style: TextStyle(
                  color: color,
                  fontSize: 13,
                  height: 1.25,
                  letterSpacing: 0,
                  fontWeight:
                      selected || back ? FontWeight.w600 : FontWeight.w500,
                ),
              )),
              if (item.options.isNotEmpty || item.checked != null)
                const SizedBox(width: 8),
              if (item.options.isNotEmpty)
                Icon(Icons.chevron_right_rounded,
                    size: 18, color: color.withOpacity(.65))
              else if (selected)
                Icon(Icons.check_rounded, size: 17, color: accent)
              else if (!choices && item.checked != null)
                Icon(
                    item.checked!
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded,
                    size: 17,
                    color: item.checked! && onTap != null ? accent : color),
            ]),
          ),
        ),
      ),
    );
  }
}
