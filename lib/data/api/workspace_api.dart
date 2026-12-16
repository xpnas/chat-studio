import '../models.dart';
import '../server_workspace.dart';
import '../studio_dtos.dart';
import '../studio_http_client.dart';

/// Server workspace directory browsing and file read/write endpoints.
mixin WorkspaceApiMixin on StudioApiHost {
  Future<Map<String, dynamic>> workspaceFiles(String id, {String path = ''}) =>
      request(
        '/api/studio/sessions/${Uri.encodeComponent(id)}/workspace-files/list',
        query: {'path': path},
      );

  Future<WorkspaceDirectoryListing> workspaceFilesTyped(
    String id, {
    String path = '',
  }) async =>
      WorkspaceDirectoryListing.fromJson(await workspaceFiles(id, path: path));

  Future<Map<String, dynamic>> readWorkspaceFile(String id, String path) =>
      request(
        '/api/studio/sessions/${Uri.encodeComponent(id)}/workspace-file/read',
        query: {'path': path},
      );

  Future<WorkspaceFileContent> readWorkspaceFileTyped(
    String id,
    String path,
  ) async => WorkspaceFileContent.fromJson(await readWorkspaceFile(id, path));

  Future<void> writeWorkspaceFile(
    String id,
    String path,
    String content,
  ) async {
    await request(
      '/api/studio/sessions/${Uri.encodeComponent(id)}/workspace-file/write',
      method: 'PUT',
      body: {'path': path, 'content': content},
    );
  }

  Future<Map<String, dynamic>> workspaceFolders({String path = ''}) =>
      request('/api/studio/workspace/folders', query: {'path': path});

  Future<void> setWorkspace(String id, String path) async {
    if (!isAbsoluteServerPath(path)) {
      throw const ApiException('请从服务器目录中选择有效的绝对路径');
    }
    await request(
      '/api/studio/sessions/${Uri.encodeComponent(id)}/workspace',
      method: 'POST',
      body: {'workspace': path},
    );
  }

  Future<WorkspaceDirectoryListing> groupWorkspaceFilesTyped(
    String roomId, {
    String path = '',
  }) async => WorkspaceDirectoryListing.fromJson(
    await request(
      '/api/studio/group-chat/rooms/${Uri.encodeComponent(roomId)}/workspace-files/list',
      query: {'path': path},
    ),
  );

  Future<WorkspaceFileContent> readGroupWorkspaceFileTyped(
    String roomId,
    String path,
  ) async => WorkspaceFileContent.fromJson(
    await request(
      '/api/studio/group-chat/rooms/${Uri.encodeComponent(roomId)}/workspace-file/read',
      query: {'path': path},
    ),
  );
}
