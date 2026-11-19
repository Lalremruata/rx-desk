import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rx_desk/features/backup/data/drive_api.dart';
import 'package:rx_desk/features/backup/data/drive_auth.dart';

/// A tiny in-memory Google Drive (files.list / create / get / delete) behind
/// an `http` MockClient. Uploaded bytes are kept so downloads round-trip.
class FakeDrive {
  final files = <Map<String, dynamic>>[]; // id, name, mimeType, parents, createdTime, size, bytes
  final requests = <http.Request>[];

  /// Throw this (or answer with this HTTP status) on every request.
  Object? failWith;
  int _id = 0;

  http.Client client() => MockClient(handle);

  List<Map<String, dynamic>> get backups => files.where((f) => f['mimeType'] != DriveApi.folderMime).toList();

  static const _json = {'content-type': 'application/json'};

  Future<http.Response> handle(http.Request req) async {
    requests.add(req);
    final fail = failWith;
    if (fail is int) {
      return http.Response(jsonEncode({'error': {'code': fail, 'message': 'fail'}}), fail, headers: _json);
    }
    if (fail != null) throw fail;
    final path = req.url.path;

    if (req.method == 'GET' && path == '/drive/v3/about') {
      return http.Response(jsonEncode({'user': {'emailAddress': 'counter@example.com'}}), 200, headers: _json);
    }
    if (req.method == 'GET' && path == '/drive/v3/files') {
      final q = req.url.queryParameters['q'] ?? '';
      var list = files.toList();
      if (q.contains("name='${DriveApi.folderName}'")) {
        list = list.where((f) => f['mimeType'] == DriveApi.folderMime).toList();
      } else {
        final parent = RegExp(r"'([^']+)' in parents").firstMatch(q)!.group(1);
        list = list.where((f) => (f['parents'] as List).contains(parent) && f['mimeType'] != DriveApi.folderMime).toList();
      }
      // Two results per page, to exercise paging.
      final start = int.tryParse(req.url.queryParameters['pageToken'] ?? '') ?? 0;
      final page = list.skip(start).take(2).toList();
      return http.Response(
        jsonEncode({
          'files': [for (final f in page) Map.of(f)..remove('bytes')],
          if (start + 2 < list.length) 'nextPageToken': '${start + 2}',
        }),
        200,
        headers: _json,
      );
    }
    if (req.method == 'POST' && path == '/drive/v3/files') {
      final meta = jsonDecode(req.body) as Map<String, dynamic>;
      final f = {'id': 'f${++_id}', 'parents': <String>[], ...meta, 'createdTime': _created()};
      files.add(f);
      return http.Response(jsonEncode(f), 200, headers: _json);
    }
    if (req.method == 'POST' && path == '/upload/drive/v3/files') {
      final (meta, bytes) = _multipart(req);
      final f = {'id': 'f${++_id}', ...meta, 'createdTime': _created(), 'size': '${bytes.length}', 'bytes': bytes};
      files.add(f);
      return http.Response(jsonEncode(Map.of(f)..remove('bytes')), 200, headers: _json);
    }
    final id = path.split('/').last;
    if (req.method == 'GET' && path.startsWith('/drive/v3/files/')) {
      final f = files.where((f) => f['id'] == id).firstOrNull;
      if (f == null) return http.Response('{"error":{"code":404,"message":"not found"}}', 404, headers: _json);
      if (req.url.queryParameters['alt'] == 'media') {
        return http.Response.bytes(f['bytes'] as List<int>, 200, headers: {'content-type': DriveApi.fileMime});
      }
      return http.Response(jsonEncode({'id': id, 'trashed': false}), 200, headers: _json);
    }
    if (req.method == 'DELETE') {
      files.removeWhere((f) => f['id'] == id);
      return http.Response('', 204);
    }
    return http.Response('unexpected ${req.method} $path', 500);
  }

  /// Later uploads get later times, so "newest first" is well defined.
  String _created() => DateTime.utc(2026, 11, 9).add(Duration(minutes: _id)).toIso8601String();

  /// multipart/related: a JSON metadata part, then the media part.
  static (Map<String, dynamic>, Uint8List) _multipart(http.Request req) {
    final boundary = RegExp(r'boundary="?([^";]+)"?').firstMatch(req.headers['content-type']!)!.group(1)!;
    final parts = latin1.decode(req.bodyBytes).split('--$boundary').where((p) => p.contains('\r\n\r\n')).toList();
    String body(String part) => part.substring(part.indexOf('\r\n\r\n') + 4).trim();
    final meta = jsonDecode(body(parts[0])) as Map<String, dynamic>;
    final media = parts[1];
    final headers = media.substring(0, media.indexOf('\r\n\r\n')).toLowerCase();
    final data = body(media);
    final bytes = headers.contains('base64') ? base64Decode(data.replaceAll(RegExp(r'\s'), '')) : Uint8List.fromList(latin1.encode(data));
    return (meta, bytes);
  }
}

class FakeAuth implements DriveAuth {
  FakeAuth(this.drive);

  final FakeDrive drive;
  String? email = 'counter@example.com';

  @override
  Future<String?> restore() async => email;

  @override
  Future<String> signIn() async => email = 'counter@example.com';

  @override
  Future<void> signOut() async => email = null;

  @override
  Future<http.Client> client() async => drive.client();
}
