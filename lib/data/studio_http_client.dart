import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../core/server_address.dart';
import 'models.dart';
import 'protocol_capabilities.dart';

/// Host contract consumed by domain API mixins.
abstract class StudioApiHost {
  String get profile;
  bool get enablePluginAgents;
  int get identityGeneration;
  ProtocolCapabilities get capabilities;

  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? body,
    Map<String, String>? query,
    bool public = false,
    Duration timeout = const Duration(seconds: 25),
  });
}

/// Core authenticated HTTP, streaming download, and multipart transport client.
class StudioHttpClient {
  StudioHttpClient(this.address, {http.Client? client, this.onIdentityChanged})
    : _client = client ?? http.Client();

  final ServerAddress address;
  final http.Client _client;
  final void Function()? onIdentityChanged;

  int identityGeneration = 0;
  String _token = '';
  String _profile = 'default';
  void Function()? onUnauthorized;

  final _images = <String, Uint8List>{};
  int _imageBytes = 0;
  final _agentIcons = <String, Future<Uint8List?>>{};
  final _failedAgentIcons = <String>{};

  String get token => _token;
  set token(String value) {
    if (value == _token) return;
    _token = value;
    resetIdentity();
  }

  String get profile => _profile;
  set profile(String value) {
    if (value == _profile) return;
    _profile = value;
    resetIdentity();
  }

  void resetIdentity() {
    identityGeneration++;
    onIdentityChanged?.call();
  }

  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? body,
    Map<String, String>? query,
    bool public = false,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final generation = identityGeneration;
    final uri = address.uri.replace(path: path, queryParameters: query);
    final req = http.Request(method, uri)..followRedirects = false;
    req.headers.addAll({
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      if (!public) 'Authorization': 'Bearer $_token',
      if (!public) 'X-Hermes-Profile': _profile,
    });
    if (body != null) req.body = jsonEncode(body);
    try {
      final response = await (() async => http.Response.fromStream(
        await _client.send(req),
      ))().timeout(timeout);
      if (generation != identityGeneration) {
        throw const StaleProtocolResponse();
      }
      if (response.statusCode == 401 && !public) onUnauthorized?.call();
      Map<String, dynamic> data;
      try {
        data = asMap(jsonDecode(utf8.decode(response.bodyBytes)));
      } on FormatException {
        if (response.statusCode == 404 && response.body.trim() == 'Not Found') {
          throw const ApiException('Not Found', 404);
        }
        throw ApiException('服务返回了非 JSON 内容，请检查地址和反向代理', response.statusCode);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiException(
          text(data['error']).isEmpty
              ? '请求失败 (${response.statusCode})'
              : text(data['error']),
          response.statusCode,
        );
      }
      return data;
    } on TimeoutException {
      throw const ApiException('连接超时，请检查服务器是否在线');
    } on SocketException {
      throw const ApiException('无法连接服务器，请检查网络、地址和局域网权限');
    } on http.ClientException {
      throw const ApiException('网络连接失败，请检查地址与 HTTPS 证书');
    }
  }

  Future<Map<String, dynamic>> multipart(
    String path,
    List<http.MultipartFile> files, {
    Map<String, String> fields = const {},
    Future<void>? cancel,
    void Function(double)? onProgress,
  }) async {
    final abort = Completer<void>();
    void stop() {
      if (!abort.isCompleted) abort.complete();
    }

    cancel?.then((_) => stop());
    final req =
        ProgressMultipartRequest(
            'POST',
            address.uri.replace(path: path),
            abortTrigger: abort.future,
            onProgress: onProgress,
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer $_token',
            'X-Hermes-Profile': _profile,
            'Accept': 'application/json',
          })
          ..fields.addAll(fields)
          ..files.addAll(files);
    try {
      final response =
          await (() async => http.Response.fromStream(
            await _client.send(req),
          ))().timeout(
            const Duration(seconds: 120),
            onTimeout: () {
              stop();
              throw const ApiException('上传或识别超时，请重试');
            },
          );
      if (response.statusCode == 401) onUnauthorized?.call();
      Map<String, dynamic> data;
      try {
        data = asMap(jsonDecode(utf8.decode(response.bodyBytes)));
      } on FormatException {
        throw ApiException(
          '服务返回了无效内容 (${response.statusCode})',
          response.statusCode,
        );
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw ApiException(
          text(data['error']).isEmpty
              ? '上传失败 (${response.statusCode})'
              : text(data['error']),
          response.statusCode,
        );
      }
      return data;
    } on http.RequestAbortedException {
      throw const ApiException('已取消');
    } on SocketException {
      throw const ApiException('网络连接失败，请重试');
    } on http.ClientException {
      throw const ApiException('上传连接失败，请检查网络和证书');
    }
  }

  void retryAgentIcons() {
    for (final file in _failedAgentIcons) {
      _agentIcons.remove(file);
    }
    _failedAgentIcons.clear();
  }

  Future<Uint8List?> agentIcon(String file) => _agentIcons.putIfAbsent(
    file,
    () => _loadAgentIcon(file).then((bytes) {
      if (bytes == null) _failedAgentIcons.add(file);
      return bytes;
    }),
  );

  Future<Uint8List?> _loadAgentIcon(String file) async {
    // Static Agent Manager assets are public. Never attach credentials or follow
    // redirects, and bound the response before decoding an icon.
    if (!RegExp(r'^[a-z0-9_-]+\.(png|svg)$').hasMatch(file)) return null;
    try {
      final request = http.Request(
        'GET',
        address.uri.resolve('/coding-agents/$file'),
      )..followRedirects = false;
      final response = await _client
          .send(request)
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        await response.stream.listen(null).cancel();
        return null;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final part in response.stream.timeout(
        const Duration(seconds: 10),
      )) {
        if (bytes.length + part.length > 2 * 1024 * 1024) return null;
        bytes.add(part);
      }
      final result = bytes.takeBytes();
      if (result.isEmpty) return null;
      if (file.endsWith('.svg') &&
          !RegExp(
            r'<svg(?:\s|>)',
          ).hasMatch(utf8.decode(result, allowMalformed: false))) {
        return null;
      }
      if (file.endsWith('.png') &&
          (result.length < 8 ||
              result[0] != 137 ||
              result[1] != 80 ||
              result[2] != 78 ||
              result[3] != 71)) {
        return null;
      }
      return result;
    } catch (_) {
      return null;
    }
  }

  /// Download to a unique temporary file with bounded memory and backpressure.
  Future<File> downloadToTemp(
    Uri uri,
    Directory directory, {
    Future<void>? cancel,
    void Function(int received, int? total)? onProgress,
    int? maxBytes,
  }) async {
    final scope = _profile, credential = _token;
    final abort = Completer<void>();
    void stop() {
      if (!abort.isCompleted) abort.complete();
    }

    cancel?.then((_) => stop());
    final target = File('${directory.path}/download.part');
    final req = http.AbortableRequest('GET', uri, abortTrigger: abort.future)
      ..followRedirects = false
      ..headers.addAll({
        'Authorization': 'Bearer $credential',
        'X-Hermes-Profile': scope,
      });
    RandomAccessFile? output;
    final timer = Timer(const Duration(minutes: 30), stop);
    var success = false;
    void check() {
      if (abort.isCompleted || scope != _profile || credential != _token) {
        stop();
        throw const ApiException('下载已取消或登录状态已变化');
      }
    }

    try {
      check();
      final response = await _client
          .send(req)
          .timeout(const Duration(seconds: 45));
      if (response.statusCode == 401) onUnauthorized?.call();
      if (response.statusCode != 200) {
        stop();
        throw ApiException(
          response.statusCode == 403
              ? '没有权限下载此文件'
              : response.statusCode == 404
              ? '文件已失效或被删除'
              : '下载失败（${response.statusCode}）',
          response.statusCode,
        );
      }
      final total = response.contentLength;
      if (maxBytes != null && total != null && total > maxBytes) {
        throw const ApiException('音频过大，转文字最多支持 49 MB，请先分段');
      }
      output = await target.open(mode: FileMode.writeOnly);
      var received = 0;
      final clock = Stopwatch()..start();
      onProgress?.call(0, total);
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 60),
      )) {
        check();
        if (maxBytes != null && received + chunk.length > maxBytes) {
          throw const ApiException('音频过大，转文字最多支持 49 MB，请先分段');
        }
        await output.writeFrom(chunk);
        received += chunk.length;
        if (total != null && received > total) {
          throw const ApiException('下载大小与服务端声明不一致');
        }
        if (clock.elapsedMilliseconds >= 100) {
          onProgress?.call(received, total);
          clock.reset();
        }
      }
      check();
      if (total != null && received != total) {
        throw const ApiException('下载不完整，请重试');
      }
      await output.close();
      output = null;
      onProgress?.call(received, total);
      success = true;
      return target;
    } on TimeoutException {
      stop();
      throw const ApiException('下载超时，请检查网络后重试');
    } on http.RequestAbortedException {
      throw const ApiException('下载已取消');
    } on http.ClientException {
      throw const ApiException('下载连接中断，请重试');
    } on SocketException {
      throw const ApiException('无法连接下载服务器');
    } on FileSystemException {
      throw const ApiException('无法写入文件，请检查剩余存储空间');
    } finally {
      timer.cancel();
      stop();
      await output?.close();
      if (!success && await target.exists()) await target.delete();
    }
  }

  Future<Uint8List> previewBytes(
    Uri uri, {
    String cacheKey = '',
    bool thumbnail = false,
    Future<void>? cancel,
  }) async {
    final scope = _profile, credential = _token;
    final key = '$scope|$credential|$cacheKey|$thumbnail';
    final cached = thumbnail ? _images.remove(key) : null;
    if (cached != null) {
      _images[key] = cached;
      return cached;
    }
    final abort = Completer<void>();
    void stop() {
      if (!abort.isCompleted) abort.complete();
    }

    cancel?.then((_) => stop());
    final request =
        http.AbortableRequest('GET', uri, abortTrigger: abort.future)
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer $credential',
            'X-Hermes-Profile': scope,
          });
    final limit = thumbnail ? 8 * 1024 * 1024 : 25 * 1024 * 1024;
    try {
      return await (() async {
        final response = await _client.send(request);
        if (response.statusCode == 401) onUnauthorized?.call();
        if (response.statusCode < 200 || response.statusCode >= 300) {
          stop();
          throw ApiException(
            response.statusCode == 404
                ? '附件已失效或被删除'
                : response.statusCode == 403
                ? '没有权限查看此附件'
                : '附件读取失败 (${response.statusCode})',
            response.statusCode,
          );
        }
        if ((response.contentLength ?? 0) > limit) {
          stop();
          throw const ApiException('附件过大，请在 Studio 查看');
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          if (bytes.length + chunk.length > limit) {
            stop();
            throw const ApiException('附件过大，请在 Studio 查看');
          }
          bytes.add(chunk);
        }
        if (scope != _profile || credential != _token) {
          throw const ApiException('会话已切换');
        }
        final result = bytes.takeBytes();
        if (thumbnail && result.isNotEmpty) {
          while (_images.isNotEmpty &&
              (_imageBytes + result.length > 12 * 1024 * 1024 ||
                  _images.length >= 12)) {
            _imageBytes -= _images.remove(_images.keys.first)!.length;
          }
          _images[key] = result;
          _imageBytes += result.length;
        }
        return result;
      })().timeout(
        const Duration(seconds: 45),
        onTimeout: () {
          stop();
          throw const ApiException('附件读取超时，点击重试');
        },
      );
    } on http.RequestAbortedException {
      throw const ApiException('已取消读取附件');
    } on http.ClientException {
      throw const ApiException('附件下载连接失败');
    } on SocketException {
      throw const ApiException('无法连接附件服务器');
    }
  }

  /// Official profile/user configured TTS. No provider credentials in the App.
  Future<(Uint8List, String)> synthesizeSpeech(
    String text, {
    Future<void>? cancel,
  }) async {
    if (text.trim().isEmpty || text.length > 12000) {
      throw const ApiException('语音回复需为 1–12000 字符，请选择较短回复');
    }
    final scope = _profile, credential = _token;
    final abort = Completer<void>();
    void stop() {
      if (!abort.isCompleted) abort.complete();
    }

    cancel?.then((_) => stop());
    final req =
        http.AbortableRequest(
            'POST',
            address.uri.replace(path: '/api/studio/tts/synthesize'),
            abortTrigger: abort.future,
          )
          ..followRedirects = false
          ..headers.addAll({
            'Authorization': 'Bearer $credential',
            'X-Hermes-Profile': scope,
            'Content-Type': 'application/json',
            'Accept': 'audio/*, application/json',
          })
          ..body = jsonEncode({'text': text});
    try {
      return await (() async {
        final response = await _client.send(req);
        if (response.statusCode == 401) onUnauthorized?.call();
        if (response.statusCode < 200 || response.statusCode >= 300) {
          stop();
          throw ApiException(
            '语音合成失败（${response.statusCode}），请在 Web 配置 TTS 服务',
            response.statusCode,
          );
        }
        const limit = 20 * 1024 * 1024;
        final mime = (response.headers['content-type'] ?? '').split(';').first;
        if (!mime.startsWith('audio/') ||
            (response.contentLength ?? 0) > limit) {
          stop();
          throw const ApiException('语音响应格式无效或文件过大');
        }
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in response.stream) {
          if (bytes.length + chunk.length > limit) {
            stop();
            throw const ApiException('语音文件超过 20 MB');
          }
          bytes.add(chunk);
        }
        if (scope != _profile || credential != _token || abort.isCompleted) {
          throw const ApiException('已取消语音回复');
        }
        if (bytes.isEmpty) throw const ApiException('服务端未返回音频');
        return (bytes.takeBytes(), mime);
      })().timeout(
        const Duration(seconds: 60),
        onTimeout: () {
          stop();
          throw const ApiException('语音合成超时');
        },
      );
    } on http.RequestAbortedException {
      throw const ApiException('已取消语音回复');
    } on http.ClientException {
      throw const ApiException('语音服务连接失败');
    } on SocketException {
      throw const ApiException('语音服务连接失败');
    }
  }

  void close() {
    _images.clear();
    _imageBytes = 0;
    _client.close();
  }
}

class ProgressMultipartRequest extends http.MultipartRequest
    with http.Abortable {
  ProgressMultipartRequest(
    super.method,
    super.url, {
    this.abortTrigger,
    this.onProgress,
  });

  @override
  final Future<void>? abortTrigger;
  final void Function(double)? onProgress;

  @override
  http.ByteStream finalize() {
    final total = contentLength;
    var sent = 0, lastPercent = -1;
    return http.ByteStream(
      super.finalize().map((chunk) {
        sent += chunk.length;
        final progress = total == 0 ? 0.0 : (sent / total).clamp(0.0, 1.0);
        final percent = (progress * 100).floor();
        if (percent != lastPercent) {
          lastPercent = percent;
          onProgress?.call(progress);
        }
        return chunk;
      }),
    );
  }
}
