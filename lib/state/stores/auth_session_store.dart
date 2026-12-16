import 'package:flutter/foundation.dart';
import '../../data/models.dart';

/// Domain store for server selection, authentication, profile, theme, and connection state.
class AuthSessionStore extends ChangeNotifier {
  Account? account;
  List<String> profiles = [];
  List<Map<String, dynamic>> servers = [];
  String serverInput = '';
  bool savedLocalHttp = false;
  String language = 'zh';
  String theme = 'system';
  bool booting = true;
  bool busy = false;
  bool connected = false;
  String? error;
  bool readingHintSeen = true;

  bool _disposed = false;

  bool get authenticated => account != null;

  void notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
