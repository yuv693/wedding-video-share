import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'backend.dart';

/// Resumable Google Drive source-media sync for editable wedding timelines.
/// Upload URLs are short-lived bearer capabilities and are kept in memory only.
class EditorMediaSyncService {
  static const int chunkBytes = 8 * 1024 * 1024;
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();

  Future<List<Map<String, dynamic>>> listAssets(String editorProjectId) async {
    final response = await supabase.functions.invoke(
      'wedding-editor-media',
      body: {'action': 'list', 'editorProjectId': editorProjectId},
    );
    final data = response.data;
    if (response.status < 200 || response.status >= 300 || data is! Map || data['ok'] != true) {
      throw Exception(data is Map ? data['error'] ?? 'Could not list editor media' : 'Could not list editor media');
    }
    return (data['assets'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  Future<Map<String, dynamic>> uploadFile({
    required String editorProjectId,
    required File file,
    required String filename,
    required String mimeType,
    required String mediaKind,
    int _restartCount = 0,
  }) async {
    final size = await file.length();
    final stat = await file.stat();
    final keySuffix = base64Url.encode(utf8.encode('${file.path}:$size:${stat.modified.microsecondsSinceEpoch}')).replaceAll('=', '');
    final storageKey = 'wedding_editor_upload_${editorProjectId}_$keySuffix';
    Map<String, dynamic>? startData;
    final savedSessionId = await _secureStorage.read(key: storageKey);
    if (savedSessionId != null && savedSessionId.isNotEmpty) {
      final resumed = await supabase.functions.invoke(
        'wedding-editor-media',
        body: {'action': 'resume', 'editorProjectId': editorProjectId, 'sessionId': savedSessionId},
      );
      if (resumed.status >= 200 && resumed.status < 300 && resumed.data is Map && resumed.data['ok'] == true) {
        startData = Map<String, dynamic>.from(resumed.data as Map);
      } else {
        await _secureStorage.delete(key: storageKey);
      }
    }
    if (startData == null) {
      final start = await supabase.functions.invoke(
        'wedding-editor-media',
        body: {
          'action': 'start',
          'editorProjectId': editorProjectId,
          'filename': filename,
          'sizeBytes': size,
          'mimeType': mimeType,
          'mediaKind': mediaKind,
        },
      );
      final data = start.data;
      if (start.status < 200 || start.status >= 300 || data is! Map || data['ok'] != true) {
        throw Exception(data is Map ? data['error'] ?? 'Could not start Drive upload' : 'Could not start Drive upload');
      }
      startData = Map<String, dynamic>.from(data);
      await _secureStorage.write(key: storageKey, value: startData['sessionId'].toString());
    }
    final sessionId = startData['sessionId'].toString();
    final uploadUri = Uri.parse(startData['uploadUrl'].toString());
    String? fileId;
    var offset = 0;

    // Ask Google which bytes have already arrived. This makes interrupted uploads resumable.
    final status = await http.put(
      uploadUri,
      headers: {'Content-Length': '0', 'Content-Range': 'bytes */$size'},
      body: Uint8List(0),
    );
    if (status.statusCode == 200 || status.statusCode == 201) {
      fileId = (jsonDecode(status.body) as Map)['id']?.toString();
    } else if (status.statusCode == 404 || status.statusCode == 410) {
      if (_restartCount >= 1) throw Exception('Google Drive upload session expired. Please save again.');
      await _secureStorage.delete(key: storageKey);
      return uploadFile(editorProjectId: editorProjectId, file: file, filename: filename, mimeType: mimeType, mediaKind: mediaKind, _restartCount: _restartCount + 1);
    } else if (status.statusCode == 308) {
      final range = status.headers['range'];
      final match = range == null ? null : RegExp(r'bytes=0-(\d+)').firstMatch(range);
      offset = match == null ? 0 : int.parse(match.group(1)!) + 1;
    } else {
      throw Exception('Could not resume Google Drive upload (${status.statusCode}).');
    }

    while (fileId == null && offset < size) {
      final endExclusive = (offset + chunkBytes).clamp(0, size);
      final builder = BytesBuilder(copy: false);
      await for (final part in file.openRead(offset, endExclusive)) {
        builder.add(part);
      }
      final chunk = builder.takeBytes();
      final response = await http.put(
        uploadUri,
        headers: {
          'Content-Type': mimeType,
          'Content-Length': '${chunk.length}',
          'Content-Range': 'bytes $offset-${endExclusive - 1}/$size',
        },
        body: chunk,
      );
      if (response.statusCode == 200 || response.statusCode == 201) {
        fileId = (jsonDecode(response.body) as Map)['id']?.toString();
        offset = endExclusive;
        break;
      }
      if (response.statusCode != 308) {
        throw Exception('Google Drive upload failed (${response.statusCode}).');
      }
      final range = response.headers['range'];
      final match = range == null ? null : RegExp(r'bytes=0-(\d+)').firstMatch(range);
      offset = match == null ? endExclusive : int.parse(match.group(1)!) + 1;
      if (offset < endExclusive) throw Exception('Google Drive acknowledged only part of the upload chunk.');
    }
    if (fileId == null || fileId.isEmpty) throw Exception('Google Drive did not confirm the uploaded file.');
    final finish = await supabase.functions.invoke(
      'wedding-editor-media',
      body: {
        'action': 'finalize',
        'editorProjectId': editorProjectId,
        'sessionId': sessionId,
        'fileId': fileId,
      },
    );
    final finishData = finish.data;
    if (finish.status < 200 || finish.status >= 300 || finishData is! Map || finishData['ok'] != true) {
      throw Exception(finishData is Map ? finishData['error'] ?? 'Could not verify Drive upload' : 'Could not verify Drive upload');
    }
    await _secureStorage.delete(key: storageKey);
    return Map<String, dynamic>.from(finishData);
  }

  Future<File> downloadFile({
    required String editorProjectId,
    required String fileId,
    required String filename,
  }) async {
    final session = supabase.auth.currentSession;
    if (session == null) throw Exception('Please sign in again.');
    final uri = Uri.parse('$supabaseUrl/functions/v1/wedding-editor-media').replace(
      queryParameters: {'editorProjectId': editorProjectId, 'fileId': fileId},
    );
    final client = http.Client();
    try {
      final request = http.Request('GET', uri)
        ..headers.addAll({'Authorization': 'Bearer ${session.accessToken}', 'apikey': supabasePublishableKey});
      final response = await client.send(request);
      if (response.statusCode != 200) throw Exception('Could not restore media from Google Drive (${response.statusCode}).');
      final directory = Directory('${(await getApplicationDocumentsDirectory()).path}/wedding_editor_media');
      await directory.create(recursive: true);
      final safeName = filename.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final target = File('${directory.path}/${fileId}_$safeName');
      final sink = target.openWrite();
      await response.stream.pipe(sink);
      return target;
    } finally {
      client.close();
    }
  }
}
