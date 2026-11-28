import 'dart:async';

import 'package:flutter/material.dart';

import '../../common.dart';
import '../../models/platform_model.dart';

/// Desktop wallpaper thumbnail of a peer, served by the inventory portal
/// (`GET /api/v1/devices/{id}/wallpaper`). Shows [fallback] while loading and
/// when there is no wallpaper.
class PeerWallpaper extends StatefulWidget {
  final String peerId;
  final Widget fallback;

  const PeerWallpaper(
      {Key? key, required this.peerId, required this.fallback})
      : super(key: key);

  @override
  State<PeerWallpaper> createState() => _PeerWallpaperState();
}

class _PeerWallpaperState extends State<PeerWallpaper> {
  Timer? _retryTimer;
  int _attempt = 0;

  @override
  void didUpdateWidget(PeerWallpaper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.peerId != widget.peerId) {
      _retryTimer?.cancel();
      _retryTimer = null;
      _attempt = 0;
    }
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = basePeerId(widget.peerId);
    final base = bind.mainGetInventoryPortalBase().trim();
    if (id.isEmpty || base.isEmpty) {
      return widget.fallback;
    }
    // Refresh at most once an hour: the URL is the image cache key.
    final hour = DateTime.now().millisecondsSinceEpoch ~/ 3600000;
    final url =
        '$base/api/v1/devices/${Uri.encodeComponent(id)}/wallpaper?h=$hour';
    final token = bind.mainGetInventoryPortalToken().trim();
    return Image.network(
      _attempt == 0 ? url : '$url&retry=$_attempt',
      headers: token.isEmpty ? null : {'Authorization': 'Bearer $token'},
      fit: BoxFit.cover,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (frame == null) return widget.fallback;
        return Stack(
          fit: StackFit.expand,
          children: [
            child,
            // Keeps the white card text readable on light wallpapers.
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x33000000), Color(0x99000000)],
                ),
              ),
            ),
          ],
        );
      },
      errorBuilder: (context, error, stackTrace) {
        _retryTimer ??= Timer(const Duration(minutes: 1), () {
          _retryTimer = null;
          setState(() => _attempt++);
        });
        return widget.fallback;
      },
    );
  }
}
