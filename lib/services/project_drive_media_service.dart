import 'dart:io';

import '../services/backend.dart';
import 'editor_media_sync_service.dart';

/// Stores wedding module media in the signed-in customer's Google Drive.
/// Supabase keeps only Drive file IDs and metadata.
class ProjectDriveMediaService {
  final EditorMediaSyncService _sync = EditorMediaSyncService();

  Future<String> editorProjectId(String projectId) async {
    final user = supabase.auth.currentUser;
    if (user == null) throw Exception('Please sign in again.');
    final existing = await supabase
        .from('wedding_editor_projects')
        .select('id')
        .eq('project_id', projectId)
        .eq('owner_customer_id', user.id)
        .order('updated_at', ascending: false)
        .limit(1)
        .maybeSingle();
    if (existing != null) return existing['id'].toString();

    final project = await supabase
        .from('wedding_projects')
        .select('id,owner_customer_id,title')
        .eq('id', projectId)
        .eq('owner_customer_id', user.id)
        .single();
    final created = await supabase.from('wedding_editor_projects').insert({
      'project_id': projectId,
      'owner_customer_id': user.id,
      'name': '${project['title']} media',
      'timeline_json': {'version': 1, 'clips': [], 'audioTracks': [], 'overlays': [], 'transitions': []},
    }).select('id').single();
    return created['id'].toString();
  }

  Future<Map<String, dynamic>> upload({
    required String projectId,
    required File file,
    required String filename,
    required String mimeType,
    required String mediaKind,
  }) async {
    final size = await file.length();
    if (size < 1 || size > 40000000000) {
      throw Exception('Media file is empty or exceeds the 40 GB Google Drive upload limit.');
    }
    if (!const {'video', 'audio', 'image'}.contains(mediaKind) ||
        !mimeType.startsWith('$mediaKind/')) {
      throw Exception('The selected media type is not supported for Google Drive upload.');
    }
    final editorId = await editorProjectId(projectId);
    return _sync.uploadFile(
      editorProjectId: editorId,
      file: file,
      filename: filename,
      mimeType: mimeType,
      mediaKind: mediaKind,
    );
  }

  Future<File> download({
    required String projectId,
    required String fileId,
    required String filename,
  }) async {
    final editorId = await editorProjectId(projectId);
    return _sync.downloadFile(
      editorProjectId: editorId,
      fileId: fileId,
      filename: filename,
    );
  }
}
