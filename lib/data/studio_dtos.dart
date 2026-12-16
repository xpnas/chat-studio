import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'models.dart';

double _doubleValue(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value.trim()) ?? 0;
  return 0;
}

/// Immutable descriptor for a workspace file or directory entry.
@immutable
class WorkspaceEntry {
  const WorkspaceEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    this.size = 0,
    this.mimeType = '',
  });

  factory WorkspaceEntry.fromJson(Map<String, dynamic> json) {
    final mime = text(json['mime']).trim();
    return WorkspaceEntry(
      name: text(json['name']),
      path: text(json['path']),
      isDirectory: flag(json['isDir']) || flag(json['isDirectory']),
      size: integer(json['size']),
      mimeType: mime.isNotEmpty ? mime : text(json['mimeType']).trim(),
    );
  }

  final String name;
  final String path;
  final bool isDirectory;
  final int size;
  final String mimeType;

  bool get isImage =>
      mimeType.startsWith('image/') ||
      RegExp(
        r'\.(png|jpe?g|gif|webp|bmp)$',
        caseSensitive: false,
      ).hasMatch(name);

  bool get isText =>
      mimeType.startsWith('text/') ||
      const {
        'application/json',
        'application/xml',
        'application/yaml',
      }.contains(mimeType) ||
      RegExp(
        r'\.(txt|md|json|yaml|yml|xml|csv|log|dart|py|js|ts|html|css|sh|sql|toml|ini|conf)$',
        caseSensitive: false,
      ).hasMatch(name);

  Map<String, dynamic> toMap() => {
    'name': name,
    'path': path,
    'isDir': isDirectory,
    'size': size,
    'mimeType': mimeType,
  };
}

/// Immutable server workspace directory response.
@immutable
class WorkspaceDirectoryListing {
  const WorkspaceDirectoryListing({
    required this.absolutePath,
    required this.currentPath,
    required this.parentPath,
    required this.entries,
  });

  factory WorkspaceDirectoryListing.fromJson(Map<String, dynamic> json) =>
      WorkspaceDirectoryListing(
        absolutePath: text(json['absolutePath']),
        currentPath: text(json['path']),
        parentPath: text(json['parent']),
        entries: List<WorkspaceEntry>.unmodifiable(
          asList(
            json['entries'],
          ).map((entry) => WorkspaceEntry.fromJson(asMap(entry))),
        ),
      );

  final String absolutePath;
  final String currentPath;
  final String parentPath;
  final List<WorkspaceEntry> entries;
}

/// Immutable workspace file content response with unified field fallback.
@immutable
class WorkspaceFileContent {
  const WorkspaceFileContent({
    required this.path,
    required this.name,
    required this.content,
    required this.base64,
    this.mimeType = '',
    this.size = 0,
  });

  factory WorkspaceFileContent.fromJson(Map<String, dynamic> json) {
    final contentText = text(json['content']);
    final fallbackText = contentText.isNotEmpty
        ? contentText
        : text(json['text']);
    final encoded = text(json['base64']);
    final mime = text(json['mime']).trim();
    return WorkspaceFileContent(
      path: text(json['path']),
      name: text(json['name']),
      content: fallbackText,
      base64: encoded.isNotEmpty ? encoded : contentText,
      mimeType: mime.isNotEmpty ? mime : text(json['mimeType']).trim(),
      size: integer(json['size']),
    );
  }

  final String path;
  final String name;
  final String content;
  final String base64;
  final String mimeType;
  final int size;

  Uint8List? decodedBytes() {
    if (base64.isEmpty) return null;
    try {
      return base64Decode(base64);
    } catch (_) {
      return null;
    }
  }
}

/// Immutable aggregate usage metrics for diagnostics views.
@immutable
class UsageSummary {
  const UsageSummary({
    this.totalSessions = 0,
    this.totalInputTokens = 0,
    this.totalOutputTokens = 0,
    this.totalCost = 0,
  });

  factory UsageSummary.fromJson(Map<String, dynamic> json) => UsageSummary(
    totalSessions: _doubleValue(
      json['total_sessions'] ?? json['totalSessions'],
    ),
    totalInputTokens: _doubleValue(
      json['total_input_tokens'] ?? json['totalInputTokens'],
    ),
    totalOutputTokens: _doubleValue(
      json['total_output_tokens'] ?? json['totalOutputTokens'],
    ),
    totalCost: _doubleValue(json['total_cost'] ?? json['totalCost']),
  );

  final double totalSessions;
  final double totalInputTokens;
  final double totalOutputTokens;
  final double totalCost;
}

/// Immutable skill usage summary for diagnostics views.
@immutable
class SkillUsageSummary {
  const SkillUsageSummary({
    this.totalSkillActions = 0,
    this.totalSkillLoads = 0,
    this.totalSkillEdits = 0,
    this.distinctSkillsUsed = 0,
  });

  factory SkillUsageSummary.fromJson(Map<String, dynamic> json) {
    final nested = asMap(json['summary']);
    final source = nested.isNotEmpty ? nested : json;
    return SkillUsageSummary(
      totalSkillActions: _doubleValue(
        source['total_skill_actions'] ?? source['totalSkillActions'],
      ),
      totalSkillLoads: _doubleValue(
        source['total_skill_loads'] ?? source['totalSkillLoads'],
      ),
      totalSkillEdits: _doubleValue(
        source['total_skill_edits'] ?? source['totalSkillEdits'],
      ),
      distinctSkillsUsed: _doubleValue(
        source['distinct_skills_used'] ?? source['distinctSkillsUsed'],
      ),
    );
  }

  final double totalSkillActions;
  final double totalSkillLoads;
  final double totalSkillEdits;
  final double distinctSkillsUsed;
}

/// Immutable descriptor for a server log file.
@immutable
class LogFileEntry {
  const LogFileEntry({required this.name, this.size = 0, this.modifiedAt = ''});

  factory LogFileEntry.fromJson(Map<String, dynamic> json) => LogFileEntry(
    name: text(json['name']),
    size: integer(json['size']),
    modifiedAt: text(json['modifiedAt'] ?? json['mtime']),
  );

  final String name;
  final int size;
  final String modifiedAt;
}

/// Immutable server log record.
@immutable
class LogEntry {
  const LogEntry({
    this.level = '',
    this.message = '',
    this.timestamp = '',
    this.raw = '',
  });

  factory LogEntry.fromJson(Map<String, dynamic> json) => LogEntry(
    level: text(json['level']),
    message: text(json['message']),
    timestamp: text(json['timestamp']),
    raw: text(json['raw']),
  );

  final String level;
  final String message;
  final String timestamp;
  final String raw;

  String get displayMessage => message.isEmpty ? raw : message;
}

/// Immutable runtime CPU/memory and active session performance snapshot.
@immutable
class RuntimePerformance {
  const RuntimePerformance({
    this.cpuPercent = 0,
    this.memoryPercent = 0,
    this.activeSessions = 0,
    this.runningSessions = 0,
  });

  factory RuntimePerformance.fromJson(Map<String, dynamic> json) {
    final system = asMap(json['system']);
    final sessions = asMap(json['sessions']);
    return RuntimePerformance(
      cpuPercent: _doubleValue(system['cpuPercent'] ?? system['cpu_percent']),
      memoryPercent: _doubleValue(
        system['memoryPercent'] ?? system['memory_percent'],
      ),
      activeSessions: _doubleValue(sessions['active']),
      runningSessions: _doubleValue(sessions['running']),
    );
  }

  final double cpuPercent;
  final double memoryPercent;
  final double activeSessions;
  final double runningSessions;
}

/// Immutable descriptor for an enabled skill/capability item.
@immutable
class CapabilityItem {
  const CapabilityItem({
    required this.name,
    this.description = '',
    this.category = '',
    this.enabled = true,
    this.pinned = false,
  });

  factory CapabilityItem.fromJson(
    Map<String, dynamic> json, {
    String fallbackCategory = '',
  }) => CapabilityItem(
    name: text(json['name']),
    description: text(json['description']),
    category: text(json['category']).isNotEmpty
        ? text(json['category'])
        : fallbackCategory,
    enabled: json['enabled'] != false,
    pinned: flag(json['pinned']),
  );

  final String name;
  final String description;
  final String category;
  final bool enabled;
  final bool pinned;

  Map<String, dynamic> toMap() => {
    'name': name,
    'description': description,
    'category': category,
    'enabled': enabled,
    'pinned': pinned,
  };
}
