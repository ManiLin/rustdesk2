import 'package:flutter/material.dart';

/// Keep the remote ID and the connect action in the same position throughout
/// the home window. The optional count has room for all four digits.
class MotrixPageHeader extends StatelessWidget {
  final String title;
  final int? count;
  final Widget? quickConnect;

  const MotrixPageHeader({
    super.key,
    required this.title,
    this.count,
    this.quickConnect,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      runSpacing: 12,
      children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(
            child: Text(title,
                style: const TextStyle(
                    fontSize: 26, height: 1.1, fontWeight: FontWeight.w700)),
          ),
          if (count != null) ...[
            const SizedBox(width: 10),
            Container(
              constraints: const BoxConstraints(minWidth: 48),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withOpacity(0.12),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text('$count',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600)),
            ),
          ],
        ]),
        if (quickConnect != null) quickConnect!,
      ],
    );
  }
}
