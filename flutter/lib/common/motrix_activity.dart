import 'package:flutter/foundation.dart';

import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/connection_history.dart';
import 'package:flutter_hbb/models/platform_model.dart';

/// Strings of the Motrix-style pages that RustDesk's dictionaries do not
/// have: Russian UI gets Russian text, other languages the English one.
String motrixText(String en, String ru) =>
    translate('Settings') == 'Настройки' ? ru : en;

/// Only the main window persists activity, including connections from other tabs.
class ConnectionActivity {
  // The legacy key also counted failed attempts. Leave it intact.
  static const _key = 'motrix-successful-connections';
  static final history = ConnectionHistory(bind.mainGetLocalOption(key: _key));
  static final outgoing = ValueNotifier<int>(0);
  static Future<void> _pending = Future.value();

  static Future<void> handleEvent(Map<String, dynamic> event) async {
    final active = event['active'];
    if (active is! int || active < 0) return;
    final id = event['connected_peer'];
    if (id is String && id.isNotEmpty) {
      history.record(id, DateTime.now());
      // The event stream can deliver a second login before the first write finishes.
      _pending = _pending.then((_) async {
        await bind.mainSetLocalOption(key: _key, value: history.encode());
      }).catchError((Object error) {
        debugPrint('Could not save connection history: $error');
      });
    }
    outgoing.value = active;
    await _pending;
  }
}
