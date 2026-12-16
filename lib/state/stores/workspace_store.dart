import 'package:flutter/foundation.dart';

/// Domain store for server workspace notices and workspace file state updates.
class WorkspaceStore extends ChangeNotifier {
  String? notice;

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
