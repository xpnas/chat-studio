import '../models.dart';
import '../studio_dtos.dart';
import '../studio_http_client.dart';

/// Slash command skills and bundles endpoints.
mixin CapabilitiesApiMixin on StudioApiHost {
  // Contracts verified against official v1.0.3 api/hermes/{skills,skill-bundles}.ts.
  Future<List<Map<String, dynamic>>> commandSkills() async {
    final data = await request(
      '/api/hermes/skills',
      query: {'profile': profile},
    );
    final unique = <String, Map<String, dynamic>>{};
    for (final category in asList(data['categories'])) {
      for (final item in asList(asMap(category)['skills'])) {
        final skill = asMap(item);
        if (skill['enabled'] != false && text(skill['name']).isNotEmpty) {
          unique.putIfAbsent(text(skill['name']), () => skill);
        }
      }
    }
    return unique.values.toList();
  }

  Future<List<CapabilityItem>> commandSkillsTyped() async {
    final data = await request(
      '/api/hermes/skills',
      query: {'profile': profile},
    );
    final unique = <String, CapabilityItem>{};
    for (final rawCategory in asList(data['categories'])) {
      final categoryMap = asMap(rawCategory);
      final categoryName = text(categoryMap['name']);
      for (final item in asList(categoryMap['skills'])) {
        final skill = CapabilityItem.fromJson(
          asMap(item),
          fallbackCategory: categoryName,
        );
        if (skill.enabled && skill.name.isNotEmpty) {
          unique.putIfAbsent(skill.name, () => skill);
        }
      }
    }
    return unique.values.toList(growable: false);
  }

  Future<List<Map<String, dynamic>>> commandBundles() async => asList(
    (await request(
      '/api/hermes/bundles',
      query: {'profile': profile},
    ))['bundles'],
  ).map(asMap).toList();

  Future<Map<String, dynamic>> createCommandBundle(
    String name,
    String description,
    List<String> skills,
  ) async {
    final data = await request(
      '/api/hermes/bundles',
      method: 'POST',
      query: {'profile': profile},
      body: {'name': name, 'description': description, 'skills': skills},
    );
    final bundle = asMap(data['bundle']);
    if (text(bundle['commandName']).isEmpty) {
      throw const ApiException('服务端未返回 Bundle 命令名称');
    }
    return bundle;
  }
}
