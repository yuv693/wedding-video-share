import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pro_video_editor/pro_video_editor.dart';
import 'package:share_plus/share_plus.dart';
import '../services/backend.dart';
import 'wedding_ai_couple_swap_screen.dart';
import '../data/wedding_reel_templates.dart';
import '../services/editor_media_sync_service.dart';

class WeddingReelsScreen extends StatefulWidget {
  const WeddingReelsScreen({super.key, required this.projectId, required this.projectTitle});
  final String projectId;
  final String projectTitle;
  @override
  State<WeddingReelsScreen> createState() => _WeddingReelsScreenState();
}

class _WeddingReelsScreenState extends State<WeddingReelsScreen> {
  bool loading = true, rendering = false;
  double progress = 0;
  String? error, outputPath, backupWarning, editorProjectId;
  final _mediaSync = EditorMediaSyncService();
  String preset = 'couple_entry';
  final titleController = TextEditingController();
  final brideNameController = TextEditingController();
  final groomNameController = TextEditingController();
  final captionController = TextEditingController();
  final promptController = TextEditingController();
  bool warmFilter = false;
  WeddingReelTemplate? selectedTemplate;
  File? couplePhoto;
  List<Map<String,dynamic>> clips = [];
  List<Map<String,dynamic>> tracks = [];

  static const presets = {
    'couple_entry': 'Couple entry',
    'bride_groom_entry': 'Bride / groom entry',
    'ceremony': 'Ceremony',
    'family_moments': 'Family moments',
    'teaser': 'Wedding teaser',
  };

  @override
  void initState() { super.initState(); load(); }

  @override
  void dispose() {
    titleController.dispose();
    brideNameController.dispose();
    groomNameController.dispose();
    captionController.dispose();
    promptController.dispose();
    super.dispose();
  }

  void _applyPrompt() {
    final prompt = promptController.text.trim();
    if (prompt.isEmpty) {
      setState(() => error = 'Describe the wedding video you want to create.');
      return;
    }
    final text = prompt.toLowerCase();
    final categoryPreset = text.contains('bride') || text.contains('dulhan') || text.contains('entry')
        ? 'bride_groom_entry'
        : text.contains('haldi') || text.contains('mehndi') || text.contains('sangeet') || text.contains('family')
            ? 'family_moments'
            : text.contains('ceremony') || text.contains('nikah') || text.contains('varmala') || text.contains('phere')
                ? 'ceremony'
                : text.contains('teaser') || text.contains('trailer')
                    ? 'teaser'
                    : 'couple_entry';
    final title = prompt.length > 54 ? '${prompt.substring(0, 51).trim()}…' : prompt;
    setState(() {
      preset = categoryPreset;
      titleController.text = title;
      captionController.text = 'A wedding story made with love';
      warmFilter = text.contains('romantic') || text.contains('golden') || text.contains('cinematic') || text.contains('warm');
      selectedTemplate = null;
      error = null;
    });
  }

  Future<void> _pickCouplePhoto() async {
    try {
      final result = await FilePicker.platform.pickFiles(type: FileType.image, allowMultiple: false);
      final path = result?.files.single.path;
      if (path == null) return;
      if (!mounted) return;
      setState(() => couplePhoto = File(path));
    } catch (e) {
      if (mounted) setState(() => error = 'Could not select couple photo: $e');
    }
  }

  Future<void> _chooseWeddingTemplate() async {
    final selected = await showModalBottomSheet<WeddingReelTemplate>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.of(sheetContext).size.height * 0.78,
          child: Column(
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('120 Indian Wedding Reel Styles', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Text('Choose a style to apply its title, caption and colour mood to your saved wedding clips. These are edit presets, not preloaded source videos.'),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView.builder(
                  itemCount: weddingReelTemplates.length,
                  itemBuilder: (context, index) {
                    final template = weddingReelTemplates[index];
                    return ListTile(
                      leading: const Icon(Icons.movie_filter_outlined),
                      title: Text(template.name),
                      subtitle: Text(template.category),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(sheetContext).pop(template),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (selected == null || !mounted) return;
    final categoryPreset = switch (selected.category) {
      'Bride Entry' => 'bride_groom_entry',
      'Groom Entry' => 'bride_groom_entry',
      'Haldi' || 'Mehndi' || 'Sangeet' || 'Baraat' => 'family_moments',
      'Varmala' || 'Wedding Ceremony' || 'Muslim Wedding' || 'Gujarati Wedding' => 'ceremony',
      'Couple Romance' => 'couple_entry',
      _ => 'teaser',
    };
    setState(() {
      selectedTemplate = selected;
      preset = categoryPreset;
      titleController.text = selected.title;
      captionController.text = selected.caption;
      warmFilter = selected.warmFilter;
      error = null;
    });
  }

  Future<Uint8List?> _buildTextOverlay() async {
    final title = titleController.text.trim().isEmpty ? (presets[preset] ?? 'Wedding Highlights') : titleController.text.trim();
    final caption = captionController.text.trim();
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final background = ui.Paint()..color = const Color(0x99000000);
    canvas.drawRRect(
      ui.RRect.fromRectAndRadius(const ui.Rect.fromLTWH(40, 1450, 1000, 340), const ui.Radius.circular(28)),
      background,
    );
    var y = 1500.0;
    final brideName = brideNameController.text.trim();
    final groomName = groomNameController.text.trim();
    final coupleNames = [brideName, groomName].where((name) => name.isNotEmpty).join('  ♥  ');
    if (couplePhoto != null && await couplePhoto!.exists()) {
      final bytes = await couplePhoto!.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 420, targetHeight: 420);
      final frame = await codec.getNextFrame();
      final photo = frame.image;
      final destination = const ui.Rect.fromLTWH(350, 880, 380, 380);
      final photoPaint = ui.Paint()..filterQuality = ui.FilterQuality.high;
      canvas.save();
      canvas.clipRRect(ui.RRect.fromRectAndRadius(destination, const ui.Radius.circular(190)));
      canvas.drawImageRect(photo, ui.Rect.fromLTWH(0, 0, photo.width.toDouble(), photo.height.toDouble()), destination, photoPaint);
      canvas.restore();
      photo.dispose();
      codec.dispose();
    }
    if (coupleNames.isNotEmpty) {
      final namesPainter = TextPainter(
        text: TextSpan(text: coupleNames, style: const TextStyle(color: Color(0xFFFFD9A8), fontSize: 48, fontWeight: FontWeight.w700)),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
        maxLines: 1,
      )..layout(maxWidth: 920);
      namesPainter.paint(canvas, Offset((1080 - namesPainter.width) / 2, y));
      y += namesPainter.height + 14;
    }
    final titlePainter = TextPainter(
      text: TextSpan(text: title, style: const TextStyle(color: Colors.white, fontSize: 62, fontWeight: FontWeight.w800)),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: 2,
    )..layout(maxWidth: 920);
    titlePainter.paint(canvas, Offset((1080 - titlePainter.width) / 2, y));
    y += titlePainter.height + 18;
    if (caption.isNotEmpty) {
      final captionPainter = TextPainter(
        text: TextSpan(text: caption, style: const TextStyle(color: Colors.white, fontSize: 36, fontWeight: FontWeight.w500)),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
        maxLines: 3,
      )..layout(maxWidth: 920);
      captionPainter.paint(canvas, Offset((1080 - captionPainter.width) / 2, y));
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(1080, 1920);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    return data?.buffer.asUint8List();
  }

  Future<void> load() async {
    try {
      final row = await supabase.from('wedding_editor_projects')
          .select('id,timeline_json').eq('project_id', widget.projectId)
          .order('updated_at', ascending: false).limit(1).maybeSingle();
      editorProjectId = row?['id']?.toString();
      final timeline = row?['timeline_json'];
      if (timeline is Map) {
        clips = timeline['clips'] is List
            ? List<Map<String,dynamic>>.from((timeline['clips'] as List).whereType<Map>().map((e)=>Map<String,dynamic>.from(e)))
            : [];
        tracks = timeline['audioTracks'] is List
            ? List<Map<String,dynamic>>.from((timeline['audioTracks'] as List).whereType<Map>().map((e)=>Map<String,dynamic>.from(e)))
            : [];
        if (editorProjectId != null) {
          for (final clip in clips) {
            final path = clip['path']?.toString();
            final driveId = clip['driveFileId']?.toString();
            if ((path == null || !File(path).existsSync()) && driveId != null && driveId.isNotEmpty) {
              final restored = await _mediaSync.downloadFile(
                editorProjectId: editorProjectId!,
                fileId: driveId,
                filename: clip['name']?.toString() ?? 'Wedding clip.mp4',
              );
              clip['path'] = restored.path;
            }
          }
          for (final track in tracks) {
            final path = track['path']?.toString();
            final driveId = track['driveFileId']?.toString();
            if ((path == null || !File(path).existsSync()) && driveId != null && driveId.isNotEmpty) {
              final restored = await _mediaSync.downloadFile(
                editorProjectId: editorProjectId!,
                fileId: driveId,
                filename: track['name']?.toString() ?? 'Wedding music.mp3',
              );
              track['path'] = restored.path;
            }
          }
        }
      }
    } catch (e) { error = 'Could not load saved timeline: $e'; }
    finally { if (mounted) setState(()=>loading=false); }
  }

  Future<void> renderReel() async {
    final available = clips.where((c) {
      final p = c['path']?.toString();
      return p != null && File(p).existsSync();
    }).toList();
    if (available.isEmpty) { setState(()=>error='Add and save video clips in the timeline first.'); return; }
    setState(() { rendering=true; progress=0; error=null; outputPath=null; });
    try {
      final segments = available.map((clip) {
        final path = clip['path'].toString();
        final start = (clip['trimStartMs'] as num?)?.toInt() ?? 0;
        final end = (clip['trimEndMs'] as num?)?.toInt();
        return VideoSegment(
          video: EditorVideo.file(File(path)),
          startTime: Duration(milliseconds: start),
          endTime: end == null ? null : Duration(milliseconds: end),
          playbackSpeed: (clip['playbackSpeed'] as num?)?.toDouble() ?? 1.0,
        );
      }).toList();
      final audio = tracks.where((t)=>t['path'] is String && File(t['path'].toString()).existsSync()).map((t)=>VideoAudioTrack(
        path: t['path'].toString(),
        volume: (t['volume'] as num?)?.toDouble() ?? 1,
        startTime: Duration(milliseconds:(t['startAtMs'] as num?)?.toInt() ?? 0),
        audioStartTime: Duration(milliseconds:(t['trimStartMs'] as num?)?.toInt() ?? 0),
        audioEndTime: (t['trimEndMs'] as num?) == null ? null : Duration(milliseconds:(t['trimEndMs'] as num).toInt()),
        fadeInDuration: Duration(milliseconds:(t['fadeInMs'] as num?)?.toInt() ?? 0),
        fadeOutDuration: Duration(milliseconds:(t['fadeOutMs'] as num?)?.toInt() ?? 0),
      )).toList();
      final directory = await getApplicationDocumentsDirectory();
      final output = '${directory.path}/wedding-reel-${DateTime.now().millisecondsSinceEpoch}.mp4';
      final overlay = await _buildTextOverlay();
      final render = VideoRenderData(
        imageLayers: overlay == null ? const [] : [
          ImageLayer(
            image: EditorLayerImage.memory(overlay),
            offset: Offset.zero,
            size: const Size(1080, 1920),
            startTime: Duration.zero,
            endTime: const Duration(seconds: 7),
          ),
        ],
        colorFilters: warmFilter ? const [ColorFilter(matrix: [
          1.08, 0, 0, 0, 0.02,
          0, 1.02, 0, 0, 0.01,
          0, 0, 0.92, 0, 0,
          0, 0, 0, 1, 0,
        ])] : const [],
        composition: VideoComposition(
          canvasSize: const Size(1080,1920),
          backgroundColor: const Color(0xFF000000),
          layers: [
            VideoLayer(
              transform: const SegmentTransform(offset: Offset.zero,size: Size(1080,1920),fit: SegmentFit.cover),
              clips: segments,
            ),
          ],
        ),
        audioTracks: audio,
        outputFormat: VideoOutputFormat.mp4,
        shouldOptimizeForNetworkUse: true,
      );
      final sub = ProVideoEditor.instance.progressStream.listen((e){
        if(mounted)setState(()=>progress=e.progress.clamp(0.0,1.0));
      });
      try { await ProVideoEditor.instance.renderVideoToFile(output,render); }
      finally { await sub.cancel(); }
      if (!mounted) return;
      final user=supabase.auth.currentUser;
      if (user == null) throw Exception('Please sign in again.');
      final projectRow = await supabase.from('wedding_projects')
          .select('owner_customer_id').eq('id', widget.projectId).single();
      final projectOwnerId = projectRow['owner_customer_id'].toString();
      String? driveFileId;
      String? backupError;
      if (editorProjectId != null) {
        try {
          final uploaded = await _mediaSync.uploadFile(
            editorProjectId: editorProjectId!,
            file: File(output),
            filename: output.split('/').last,
            mimeType: 'video/mp4',
            mediaKind: 'video',
          );
          driveFileId = uploaded['fileId']?.toString();
        } catch (e) {
          backupError = 'Google Drive backup failed: $e';
        }
      } else {
        backupError = 'No saved editor timeline was found; export is available only on this device.';
      }
      try {
        await supabase.from('wedding_reel_exports').insert({
          'project_id': widget.projectId,
          'editor_project_id': editorProjectId,
          'owner_customer_id': projectOwnerId,
          'preset_key': preset,
          'aspect_ratio': '9:16',
          'export_drive_file_id': driveFileId,
          'edit_settings_json': {
            'clipCount': available.length,
            'audioTrackCount': audio.length,
            'title': titleController.text.trim().isEmpty ? presets[preset] : titleController.text.trim(),
            'brideName': brideNameController.text.trim(),
            'groomName': groomNameController.text.trim(),
            'caption': captionController.text.trim(),
            'warmFilter': warmFilter,
            'couplePhotoIncluded': couplePhoto != null,
            'templateId': selectedTemplate?.id,
            'templateName': selectedTemplate?.name,
            'localExportName': output.split('/').last,
            'driveBackedUp': driveFileId != null,
          },
          'status': driveFileId != null ? 'ready' : 'failed',
        });
      } catch (e) {
        backupError = 'Reel exported locally, but its cloud record could not be saved: $e';
      }
      if (!mounted) return;
      setState(() {
        outputPath = output;
        backupWarning = backupError;
        progress = 1;
      });
    } catch(e) { if(mounted)setState(()=>error='Reel export failed: $e'); }
    finally { if(mounted)setState(()=>rendering=false); }
  }

  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Wedding Reels • 9:16')),
    body:loading?const Center(child:CircularProgressIndicator()):ListView(padding:const EdgeInsets.all(16),children:[
      const Text('Personalize your wedding reel with a couple photo, names and message. The app renders a vertical 9:16 MP4 from your saved wedding clips and music. Your source files remain unchanged.'),
      const SizedBox(height:10),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(
                children: [
                  Icon(Icons.auto_awesome, color: Color(0xFF6F2438)),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text('ChatGPT-style Wedding Prompt Assistant',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                  Chip(label: Text('Free')),
                ],
              ),
              const SizedBox(height: 6),
              const Text('Describe the wedding reel in your own words. The lightweight on-device helper chooses an edit style and prepares the title, caption and colour mood. No ChatGPT API or extra AI model download is used.'),
              const SizedBox(height: 10),
              TextField(
                controller: promptController,
                minLines: 2,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: 'Example: Make a romantic cinematic Gujarati wedding reel with golden warm colours',
                ),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: rendering ? null : _applyPrompt,
                icon: const Icon(Icons.auto_fix_high),
                label: const Text('Apply prompt to my video'),
              ),
              const SizedBox(height: 4),
              const Text('Creates a real MP4 from your saved clips and music on this phone. It does not generate new AI footage from text.',
                style: TextStyle(fontSize: 12, color: Colors.black54)),
            ],
          ),
        ),
      ),
      const SizedBox(height:12),
      OutlinedButton.icon(
        onPressed: rendering ? null : _chooseWeddingTemplate,
        icon: const Icon(Icons.video_library_outlined),
        label: Text(selectedTemplate == null ? 'Browse 120 Indian wedding reel styles' : 'Selected: ${selectedTemplate!.name} • Change style'),
      ),
      const SizedBox(height:6),
      const Text('Template styles apply text and colour settings to your own saved clips. Licensed ready-made source videos for AI face replacement are not yet included in this gallery.', style: TextStyle(fontSize:12, color:Colors.black54)),
      const SizedBox(height:12),
      DropdownButtonFormField<String>(
        initialValue:preset,
        decoration:const InputDecoration(labelText:'Reel preset'),
        items:presets.entries.map((e)=>DropdownMenuItem(value:e.key,child:Text(e.value))).toList(),
        onChanged:rendering?null:(v)=>setState(()=>preset=v??preset),
      ),
      const SizedBox(height:12),
      TextField(controller:brideNameController,textCapitalization:TextCapitalization.words,decoration:const InputDecoration(labelText:'Bride name (optional)')),
      const SizedBox(height:8),
      TextField(controller:groomNameController,textCapitalization:TextCapitalization.words,decoration:const InputDecoration(labelText:'Groom name (optional)')),
      const SizedBox(height:8),
      TextField(controller:titleController,decoration:const InputDecoration(labelText:'Reel title (optional; preset title is used if blank)')),
      const SizedBox(height:8),
      TextField(controller:captionController,maxLines:2,decoration:const InputDecoration(labelText:'Reel caption / message (optional)')),
      SwitchListTile(contentPadding:EdgeInsets.zero,value:warmFilter,onChanged:rendering?null:(v)=>setState(()=>warmFilter=v),title:const Text('Warm wedding colour filter')),
      OutlinedButton.icon(
        onPressed: rendering ? null : _pickCouplePhoto,
        icon: const Icon(Icons.add_a_photo_outlined),
        label: Text(couplePhoto == null ? 'Add bride / groom photo' : 'Change couple photo'),
      ),
      if (couplePhoto != null) Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text('Selected photo: ${couplePhoto!.path.split('/').last}'),
      ),
      Text('Saved clips: ${clips.length} • Saved music tracks: ${tracks.length}'),
      FilledButton.icon(onPressed:rendering?null:renderReel,icon:const Icon(Icons.movie_creation_outlined),label:Text(rendering?'Rendering…':'Render vertical reel')),
      if(rendering)LinearProgressIndicator(value:progress==0?null:progress),
      if(error!=null)Padding(padding:const EdgeInsets.only(top:12),child:Text(error!,style:const TextStyle(color:Colors.red))),
      if(backupWarning!=null)Padding(padding:const EdgeInsets.only(top:10),child:Text(backupWarning!,style:const TextStyle(color:Colors.orange))),
      if(outputPath!=null)...[
        const SizedBox(height:16),
        const Text('Vertical reel exported successfully.'),
        OutlinedButton.icon(onPressed:()=>Share.shareXFiles([XFile(outputPath!)],text:captionController.text.trim().isEmpty?'Wedding Reel':captionController.text.trim()),icon:const Icon(Icons.share),label:const Text('Share reel')),
      ],
    ]),
  );
}
