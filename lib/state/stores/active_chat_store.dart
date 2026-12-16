import 'package:flutter/foundation.dart';

/// Domain store signaling active single-chat timeline, streaming, and context changes.
class ActiveChatStore extends ChangeNotifier {
  bool _disposed = false;

  void notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
