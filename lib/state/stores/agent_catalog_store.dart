import 'package:flutter/foundation.dart';
import '../../data/agent_catalog.dart';
import '../../data/models.dart';

/// Domain store for agent availability, model choices, and voice capabilities.
class AgentCatalogStore extends ChangeNotifier {
  List<ModelChoice> models = [];
  List<AgentChoice> agents = const [];
  bool agentsLoaded = false;
  bool agentsLoading = false;
  String? agentsError;
  String? agentsErrorKind;
  String? agentsErrorDetail;
  int? agentsErrorStatus;
  String? sttProvider;
  String voiceHint = '请在服务端配置语音识别（STT）；仅配置 TTS 不能语音输入';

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
