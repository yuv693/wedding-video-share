import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:pro_video_editor/pro_video_editor.dart';
import 'package:record/record.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../services/backend.dart';

class WeddingInvitationScreen extends StatefulWidget {
  const WeddingInvitationScreen({super.key});
  @override
  State<WeddingInvitationScreen> createState()=>_WeddingInvitationScreenState();
}
class _WeddingInvitationScreenState extends State<WeddingInvitationScreen>{
  bool loading=true,saving=false;
  String? error;
  List<Map<String,dynamic>> projects=[],invitations=[];
  @override
  void initState(){super.initState();load();}
  Future<void> load() async{
    try{
      final user=supabase.auth.currentUser;
      if(user==null) throw Exception('Please sign in again.');
      final p=await supabase.from('wedding_projects').select('id,title').eq('owner_customer_id',user.id).order('created_at',ascending:false);
      final rows=await supabase.from('digital_wedding_invitations').select('id,project_id,title,template_key,event_details,rsvp_enabled,published_at,public_slug,created_at').eq('owner_customer_id',user.id).order('created_at',ascending:false);
      if(!mounted)return;
      setState(() { projects=List<Map<String,dynamic>>.from(p); invitations=List<Map<String,dynamic>>.from(rows); });
    }catch(e){error='Could not load invitations: $e';}
    finally{if(mounted)setState(()=>loading=false);}
  }
  Future<void> _chooseInvitationPhoto(TextEditingController controller, VoidCallback refresh) async {
    try {
      final result = await FilePicker.platform.pickFiles(type: FileType.image, allowMultiple: false, withData: false);
      final path = result?.files.single.path;
      if (path == null) return;
      final file = File(path);
      final extension = path.split('.').last.toLowerCase();
      final mime = switch (extension) {
        'png' => 'image/png',
        'webp' => 'image/webp',
        _ => 'image/jpeg',
      };
      final user = supabase.auth.currentUser;
      if (user == null) throw Exception('Please sign in again.');
      if (await file.length() > 12 * 1024 * 1024) throw Exception('Invitation photo must be 12 MB or smaller.');
      final storagePath = '${user.id}/${DateTime.now().microsecondsSinceEpoch}.${extension == 'jpeg' ? 'jpg' : extension}';
      await supabase.storage.from('wedding-invitation-assets').upload(
        storagePath,
        file,
        fileOptions: FileOptions(contentType: mime, upsert: true),
      );
      controller.text = supabase.storage.from('wedding-invitation-assets').getPublicUrl(storagePath);
      refresh();
    } catch (e) {
      if (mounted) setState(() => error = 'Photo upload failed: $e');
    }
  }

  Future<void> _chooseReferenceVideo(TextEditingController controller, VoidCallback refresh) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.video,
        allowMultiple: false,
        withData: false,
      );
      final path = result?.files.single.path;
      if (path == null) return;
      final file = File(path);
      final extension = path.split('.').last.toLowerCase();
      const allowed = {'mp4', 'mov', 'webm'};
      if (!allowed.contains(extension)) {
        throw Exception('Choose an MP4, MOV or WebM video.');
      }
      final size = await file.length();
      if (size > 50 * 1024 * 1024) {
        throw Exception('Reference video must be 50 MB or smaller.');
      }
      final user = supabase.auth.currentUser;
      if (user == null) throw Exception('Please sign in again.');
      final storagePath = '${user.id}/${DateTime.now().microsecondsSinceEpoch}.$extension';
      final contentType = switch (extension) {
        'mov' => 'video/quicktime',
        'webm' => 'video/webm',
        _ => 'video/mp4',
      };
      await supabase.storage.from('wedding-invitation-reference-videos').upload(
        storagePath,
        file,
        fileOptions: FileOptions(contentType: contentType, upsert: false),
      );
      controller.text = storagePath;
      refresh();
    } catch (e) {
      if (mounted) setState(() => error = 'Reference video upload failed: $e');
    }
  }

  bool _isSupportedInstagramReference(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    return host == 'instagram.com' || host == 'www.instagram.com' || host == 'instagr.am';
  }

  List<Map<String, String>> _parseExtraFunctions(String value) {
    return value.split('\n').map((line) => line.trim()).where((line) => line.isNotEmpty).take(11).map((line) {
      final parts = line.split('|').map((part) => part.trim()).toList();
      return <String, String>{
        'name': parts.isNotEmpty ? parts[0] : '',
        'date_time': parts.length > 1 ? parts[1] : '',
        'venue': parts.length > 2 ? parts[2] : '',
        'address': parts.length > 3 ? parts[3] : '',
      };
    }).toList();
  }

  Future<Uint8List> _buildInvitationSlide({
    required int slide,
    required Map<String, dynamic> details,
    required String title,
    required Color accent,
    required Color paper,
    ui.Image? couplePhoto,
  }) async {
    const width = 1080.0;
    const height = 1920.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, width, height));
    final backgroundPaint = Paint()..shader = ui.Gradient.linear(
      const Offset(0, 0), const Offset(width, height),
      [paper, Color.lerp(paper, accent, 0.12)!],
    );
    canvas.drawRect(const Rect.fromLTWH(0, 0, width, height), backgroundPaint);
    final border = Paint()..color = accent.withOpacity(0.65)..style = PaintingStyle.stroke..strokeWidth = 5;
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(38, 38, width - 76, height - 76), const Radius.circular(42)), border);
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(58, 58, width - 116, height - 116), const Radius.circular(34)), border..strokeWidth = 2);

    final isRtl = (details['language'] ?? '').toString() == 'ur';
    void drawText(String value, double top, double maxWidth, TextStyle style, {int maxLines = 3}) {
      if (value.trim().isEmpty) return;
      final painter = TextPainter(
        text: TextSpan(text: value, style: style),
        textDirection: isRtl ? ui.TextDirection.rtl : ui.TextDirection.ltr,
        textAlign: TextAlign.center,
        maxLines: maxLines,
        ellipsis: '…',
      )..layout(maxWidth: maxWidth);
      painter.paint(canvas, Offset((width - painter.width) / 2, top));
    }

    final bride = (details['bride'] ?? '').toString();
    final groom = (details['groom'] ?? '').toString();
    final couple = [bride, groom].where((v) => v.trim().isNotEmpty).join('  &  ');
    final function = (details['function_name'] ?? '').toString();
    final date = (details['date_time'] ?? '').toString();
    final venue = (details['venue'] ?? '').toString();
    final address = (details['address'] ?? '').toString();
    final hosts = (details['family_hosts'] ?? '').toString();
    final message = (details['custom_message'] ?? '').toString();
    final wording = (details['optional_religious_wording'] ?? '').toString();
    final community = (details['community'] ?? '').toString();

    drawText(community.isEmpty ? 'YOU ARE INVITED' : community.toUpperCase(), 170, 900,
      TextStyle(fontSize: 32, letterSpacing: 8, color: accent, fontWeight: FontWeight.w600));
    drawText(switch (slide) {
      0 => title,
      1 => 'THE CELEBRATION',
      2 => 'SAVE THE DATE',
      3 => 'THE VENUE',
      4 => 'WITH LOVE',
      _ => 'JOIN US',
    }, 280, 900, TextStyle(fontSize: 54, color: accent, fontWeight: FontWeight.w700));

    if (slide == 0 && couplePhoto != null) {
      final target = Rect.fromLTWH(150, 470, 780, 720);
      final imageRatio = couplePhoto.width / couplePhoto.height;
      final targetRatio = target.width / target.height;
      final crop = imageRatio > targetRatio
          ? Rect.fromLTWH((couplePhoto.width - couplePhoto.height * targetRatio) / 2, 0, couplePhoto.height * targetRatio, couplePhoto.height.toDouble())
          : Rect.fromLTWH(0, (couplePhoto.height - couplePhoto.width / targetRatio) / 2, couplePhoto.width.toDouble(), couplePhoto.width / targetRatio);
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(target, const Radius.circular(38)));
      canvas.drawImageRect(couplePhoto, crop, target, Paint()..filterQuality = FilterQuality.high);
      canvas.restore();
      drawText(couple.isEmpty ? title : couple, 1260, 900, TextStyle(fontSize: 62, color: accent, fontWeight: FontWeight.w700), maxLines: 2);
      drawText(function, 1390, 850, TextStyle(fontSize: 38, color: const Color(0xFF55464A)));
    } else {
      drawText(couple, 540, 900, TextStyle(fontSize: 66, color: accent, fontWeight: FontWeight.w700), maxLines: 3);
      drawText(switch (slide) {
        1 => function,
        2 => date,
        3 => venue,
        4 => hosts,
        _ => 'We would be delighted by your presence',
      }, 780, 850, TextStyle(fontSize: 54, color: const Color(0xFF55464A), height: 1.35), maxLines: 4);
      drawText(switch (slide) {
        1 => date,
        2 => function,
        3 => address,
        4 => wording.isNotEmpty ? wording : message,
        _ => [date, venue].where((v) => v.trim().isNotEmpty).join('\n'),
      }, 1080, 850, TextStyle(fontSize: 38, color: const Color(0xFF55464A), height: 1.5), maxLines: 6);
    }
    drawText(switch (slide) {
      0 => 'A NEW BEGINNING',
      1 => 'A DAY TO REMEMBER',
      2 => 'MARK YOUR CALENDAR',
      3 => 'WE LOOK FORWARD TO WELCOMING YOU',
      4 => message,
      _ => 'Your blessings mean the world to us',
    }, 1580, 850, TextStyle(fontSize: 32, color: accent, height: 1.4), maxLines: 4);
    final picture = recorder.endRecording();
    final image = await picture.toImage(width.toInt(), height.toInt());
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final bytes = data!.buffer.asUint8List();
    image.dispose();
    return bytes;
  }

  Future<void> generateInvitationVideo(Map<String, dynamic> row) async {
    if (saving) return;
    setState(() { saving = true; error = null; });
    ui.Image? couplePhoto;
    try {
      final details = row['event_details'] is Map
          ? Map<String, dynamic>.from(row['event_details'] as Map)
          : <String, dynamic>{};
      final photoUrl = (details['photo_url'] ?? '').toString();
      if (photoUrl.isNotEmpty) {
        final response = await http.get(Uri.parse(photoUrl)).timeout(const Duration(seconds: 25));
        if (response.statusCode != 200) throw Exception('Could not download the selected invitation photo.');
        final codec = await ui.instantiateImageCodec(response.bodyBytes);
        couplePhoto = (await codec.getNextFrame()).image;
        codec.dispose();
      }
      final template = (row['template_key'] ?? '').toString();
      final palette = switch (template) {
        'muslim_nikah' || 'muslim_walima' => (const Color(0xFF17634F), const Color(0xFFFFF9E9)),
        'christian_classic' => (const Color(0xFF405D7A), const Color(0xFFF5F7FB)),
        'jain_traditional' => (const Color(0xFF8B4B27), const Color(0xFFFFF8ED)),
        'buddhist_traditional' => (const Color(0xFF8B5B20), const Color(0xFFFFF8E8)),
        'parsi_traditional' => (const Color(0xFF7B3E3E), const Color(0xFFFFF6F2)),
        'custom_minimal' => (const Color(0xFF46535D), const Color(0xFFF7F8F8)),
        _ => (const Color(0xFF8A4058), const Color(0xFFFFF8F3)),
      };
      final directory = await getApplicationDocumentsDirectory();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      final frames = <StopMotionFrame>[];
      for (var i = 0; i < 6; i++) {
        final bytes = await _buildInvitationSlide(
          slide: i,
          details: details,
          title: (row['title'] ?? 'Wedding Invitation').toString(),
          accent: palette.$1,
          paper: palette.$2,
          couplePhoto: couplePhoto,
        );
        final frameFile = File('${directory.path}/invitation-${stamp}-${i + 1}.png');
        await frameFile.writeAsBytes(bytes, flush: true);
        frames.add(StopMotionFrame(
          image: EditorLayerImage.file(frameFile),
          duration: const Duration(seconds: 8),
        ));
      }
      final slideshowPath = '${directory.path}/invitation-${stamp}-slides.mp4';
      await ProVideoEditor.instance.renderStopMotionToFile(
        slideshowPath,
        StopMotionRenderData(
          frames: frames,
          frameRate: 12,
          fit: StopMotionFit.contain,
          resolution: const Size(1080, 1920),
        ),
      );

      var finalPath = slideshowPath;
      final audioTracks = <VideoAudioTrack>[];
      final voiceoverPath = (details['voiceover_path'] ?? '').toString().trim();
      if (voiceoverPath.isNotEmpty) {
        final user = supabase.auth.currentUser;
        if (user == null || !voiceoverPath.startsWith('${user.id}/')) {
          throw Exception('The invitation voice message is not linked to your account. Record it again.');
        }
        final signedUrl = await supabase.storage
            .from('wedding-invitation-voiceovers')
            .createSignedUrl(voiceoverPath, 3600);
        final voiceResponse = await http.get(Uri.parse(signedUrl)).timeout(const Duration(seconds: 40));
        if (voiceResponse.statusCode != 200 || voiceResponse.bodyBytes.length > 20 * 1024 * 1024) {
          throw Exception('Could not download the saved voice message or it exceeds 20 MB.');
        }
        final voiceFile = File('${directory.path}/invitation-${stamp}-voiceover.m4a');
        await voiceFile.writeAsBytes(voiceResponse.bodyBytes, flush: true);
        audioTracks.add(VideoAudioTrack(path: voiceFile.path, volume: 1.0));
      }
      final musicUrl = (details['music_url'] ?? '').toString().trim();
      if (musicUrl.isNotEmpty) {
        final uri = Uri.tryParse(musicUrl);
        if (uri == null || uri.scheme != 'https') throw Exception('Music URL must be a secure HTTPS link.');
        final musicResponse = await http.get(uri).timeout(const Duration(seconds: 40));
        if (musicResponse.statusCode != 200 || musicResponse.bodyBytes.length > 20 * 1024 * 1024) {
          throw Exception('Music download failed or the audio file exceeds 20 MB.');
        }
        final musicExtension = uri.path.split('/').last.contains('.')
            ? uri.path.split('/').last.split('.').last.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '')
            : 'mp3';
        final musicPath = '${directory.path}/invitation-${stamp}-music.${musicExtension.isEmpty ? 'mp3' : musicExtension}';
        await File(musicPath).writeAsBytes(musicResponse.bodyBytes, flush: true);
        audioTracks.add(VideoAudioTrack(path: musicPath, volume: voiceoverPath.isNotEmpty ? 0.22 : 0.85));
      }
      if (audioTracks.isNotEmpty) {
        finalPath = '${directory.path}/invitation-${stamp}-final.mp4';
        await ProVideoEditor.instance.renderVideoToFile(
          finalPath,
          VideoRenderData(
            videoSegments: [VideoSegment(video: EditorVideo.file(File(slideshowPath)))],
            audioTracks: audioTracks,
            outputFormat: VideoOutputFormat.mp4,
          ),
        );
      }
      await Share.shareXFiles(
        [XFile(finalPath)],
        text: 'Wedding invitation video • ${row['title'] ?? 'Wedding Invitation'}',
      );
      if (mounted) setState(() => error = null);
    } catch (e) {
      if (mounted) setState(() => error = 'Invitation video could not be created: $e');
    } finally {
      couplePhoto?.dispose();
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> createInvitation() async{
    if(projects.isEmpty){setState(()=>error='Pehle Wedding Studio mein project banayein.');return;}
    final title=TextEditingController(text:'Wedding Invitation');
    final bride=TextEditingController(),groom=TextEditingController(),venue=TextEditingController(),address=TextEditingController(),date=TextEditingController(),functionName=TextEditingController(),contact=TextEditingController(),map=TextEditingController();
    String projectId=projects.first['id'].toString(),template='hindu_traditional',community='Hindu',presentationStyle='classic_card',language='gu';
    final hosts=TextEditingController(),message=TextEditingController(),optionalWording=TextEditingController(),extraFunctions=TextEditingController(),musicUrl=TextEditingController(),photoUrl=TextEditingController(),referenceVideoUrl=TextEditingController(),referenceVideoPath=TextEditingController();
    final voiceRecorder = AudioRecorder();
    String? voiceoverPath;
    bool recordingVoiceover = false;
    bool generatingAiCopy = false;
    Future<void> generateAiCopy(StateSetter refresh) async {
      if (generatingAiCopy) return;
      refresh(() => generatingAiCopy = true);
      try {
        final response = await supabase.functions.invoke('wedding-invitation-ai-copy', body: {
          'projectId': projectId,
          'language': language,
          'community': community,
          'bride': bride.text.trim(),
          'groom': groom.text.trim(),
          'functionName': functionName.text.trim(),
          'dateTime': date.text.trim(),
          'venue': venue.text.trim(),
          'familyHosts': hosts.text.trim(),
          'customMessage': message.text.trim(),
        });
        final data = response.data is Map
            ? Map<String, dynamic>.from(response.data as Map)
            : <String, dynamic>{};
        if (response.status != 200 || data['ok'] != true) {
          throw Exception(data['error']?.toString() ?? 'AI invitation service is not ready.');
        }
        final copy = data['copy'] is Map
            ? Map<String, dynamic>.from(data['copy'] as Map)
            : <String, dynamic>{};
        refresh(() {
          if ((copy['headline'] ?? '').toString().isNotEmpty) title.text = copy['headline'].toString();
          message.text = [
            copy['invitation_message'],
            copy['closing_line'],
          ].where((value) => value != null && value.toString().trim().isNotEmpty).join('\n\n');
          optionalWording.text = (copy['blessing_line'] ?? '').toString();
        });
      } catch (e) {
        if (mounted) setState(() => error = 'AI invitation wording: $e');
      } finally {
        refresh(() => generatingAiCopy = false);
      }
    }
    Future<void> toggleVoiceover(StateSetter refresh) async {
      try {
        if (recordingVoiceover) {
          final stoppedPath = await voiceRecorder.stop();
          refresh(() => recordingVoiceover = false);
          if (stoppedPath == null) throw Exception('Voice recording did not produce an audio file.');
          final audioFile = File(stoppedPath);
          if (await audioFile.length() > 20 * 1024 * 1024) {
            await audioFile.delete();
            throw Exception('Voice recording must be 20 MB or smaller.');
          }
          final user = supabase.auth.currentUser;
          if (user == null) throw Exception('Please sign in again before saving your voice message.');
          final storagePath = '${user.id}/${DateTime.now().microsecondsSinceEpoch}.m4a';
          await supabase.storage.from('wedding-invitation-voiceovers').upload(
            storagePath,
            audioFile,
            fileOptions: const FileOptions(contentType: 'audio/mp4', upsert: false),
          );
          await audioFile.delete();
          refresh(() { recordingVoiceover = false; voiceoverPath = storagePath; });
        } else {
          if (!await voiceRecorder.hasPermission()) throw Exception('Microphone permission was not granted.');
          final directory = await getApplicationDocumentsDirectory();
          final path = '${directory.path}/invitation-voice-${DateTime.now().millisecondsSinceEpoch}.m4a';
          await voiceRecorder.start(
            const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 128000, sampleRate: 44100, numChannels: 1),
            path: path,
          );
          refresh(() => recordingVoiceover = true);
        }
      } catch (e) {
        if (mounted) setState(() => error = 'Voice recording: $e');
      }
    }
    bool rsvp=false;
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
      title:const Text('Create digital invitation'),
      content:SizedBox(width:420,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:title,decoration:const InputDecoration(labelText:'Invitation title')),
        DropdownButtonFormField<String>(value:projectId,decoration:const InputDecoration(labelText:'Wedding project'),items:projects.map((p)=>DropdownMenuItem<String>(value:p['id'].toString(),child:Text(p['title'].toString()))).toList(),onChanged:(v){if(v!=null)refresh(()=>projectId=v);}),
        DropdownButtonFormField<String>(value:community,decoration:const InputDecoration(labelText:'Community / tradition'),items:const [
          DropdownMenuItem(value:'Hindu',child:Text('Hindu')),
          DropdownMenuItem(value:'Muslim',child:Text('Muslim')),
          DropdownMenuItem(value:'Sikh',child:Text('Sikh')),
          DropdownMenuItem(value:'Christian',child:Text('Christian')),
          DropdownMenuItem(value:'Jain',child:Text('Jain')),
          DropdownMenuItem(value:'Buddhist',child:Text('Buddhist')),
          DropdownMenuItem(value:'Parsi',child:Text('Parsi')),
          DropdownMenuItem(value:'Other',child:Text('Other / Custom')),
        ],onChanged:(v){if(v!=null)refresh((){community=v;template=switch(v){'Hindu'=>'hindu_traditional','Muslim'=>'muslim_nikah','Sikh'=>'sikh_anand_karaj','Christian'=>'christian_classic','Jain'=>'jain_traditional','Buddhist'=>'buddhist_traditional','Parsi'=>'parsi_traditional',_=>'custom_minimal'};});}),
        DropdownButtonFormField<String>(value:template,decoration:const InputDecoration(labelText:'Invitation design'),items:const [
          DropdownMenuItem(value:'hindu_traditional',child:Text('Hindu traditional')),
          DropdownMenuItem(value:'muslim_nikah',child:Text('Muslim Nikah')),
          DropdownMenuItem(value:'muslim_walima',child:Text('Muslim Walima')),
          DropdownMenuItem(value:'sikh_anand_karaj',child:Text('Sikh Anand Karaj')),
          DropdownMenuItem(value:'christian_classic',child:Text('Christian classic')),
          DropdownMenuItem(value:'jain_traditional',child:Text('Jain traditional')),
          DropdownMenuItem(value:'buddhist_traditional',child:Text('Buddhist traditional')),
          DropdownMenuItem(value:'parsi_traditional',child:Text('Parsi traditional')),
          DropdownMenuItem(value:'custom_minimal',child:Text('Simple / Custom')),
          DropdownMenuItem(value:'modern_editorial',child:Text('Modern Editorial 2027')),
        ],onChanged:(v){if(v!=null)refresh(()=>template=v);}),
        DropdownButtonFormField<String>(value:language,decoration:const InputDecoration(labelText:'Invitation language'),items:const [DropdownMenuItem(value:'gu',child:Text('Gujarati')),DropdownMenuItem(value:'hi',child:Text('Hindi')),DropdownMenuItem(value:'ur',child:Text('Urdu')),DropdownMenuItem(value:'en',child:Text('English'))],onChanged:(v){if(v!=null)refresh(()=>language=v);}),
        DropdownButtonFormField<String>(value:presentationStyle,decoration:const InputDecoration(labelText:'Invitation format'),items:const [
          DropdownMenuItem(value:'classic_card',child:Text('Classic digital card')),
          DropdownMenuItem(value:'scrolling_webpage',child:Text('Scrolling invitation webpage')),
          DropdownMenuItem(value:'cinematic_animated',child:Text('Animated cinematic webpage')),
        ],onChanged:(v){if(v!=null)refresh(()=>presentationStyle=v);}),
        TextField(controller:bride,decoration:const InputDecoration(labelText:'Bride name')),
        TextField(controller:groom,decoration:const InputDecoration(labelText:'Groom name')),
        TextField(controller:functionName,decoration:const InputDecoration(labelText:'Function name (e.g. Nikah, Haldi, Reception)')),
        TextField(controller:date,decoration:const InputDecoration(labelText:'Function date and time')),
        TextField(controller:venue,decoration:const InputDecoration(labelText:'Venue / hall name')),
        TextField(controller:address,decoration:const InputDecoration(labelText:'Full address / area / city')),
        TextField(controller:map,decoration:const InputDecoration(labelText:'Map link (optional)')),
        TextField(controller:contact,decoration:const InputDecoration(labelText:'RSVP contact (optional)')),
        TextField(controller:hosts,decoration:const InputDecoration(labelText:'Family / hosts (optional)')),
        TextField(controller:message,decoration:const InputDecoration(labelText:'Personal message (optional)'),maxLines:3),
        TextField(controller:optionalWording,decoration:const InputDecoration(labelText:'Optional religious / blessing wording (your choice)'),maxLines:2),
        OutlinedButton.icon(
          onPressed: generatingAiCopy ? null : () => generateAiCopy(refresh),
          icon: generatingAiCopy
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.auto_awesome),
          label: Text(generatingAiCopy ? 'Writing invitation…' : 'Generate invitation wording with AI'),
        ),
        const Text('AI uses your selected language and the event details above. Review the wording before saving.'),
        TextField(controller:extraFunctions,decoration:const InputDecoration(labelText:'Other functions (one per line: Name | Date/time | Venue | Address)'),maxLines:4),
        TextField(controller:referenceVideoUrl,decoration:const InputDecoration(labelText:'Instagram Reel inspiration link (optional)',helperText:'Public HTTPS link only. This stores the reference; it does not download the Reel.'),keyboardType:TextInputType.url),
        OutlinedButton.icon(onPressed:()=>_chooseReferenceVideo(referenceVideoPath,()=>refresh((){})),icon:const Icon(Icons.video_library_outlined),label:const Text('Upload reference video (MP4 / MOV / WebM, max 50 MB)')),
        TextField(controller:referenceVideoPath,decoration:const InputDecoration(labelText:'Private uploaded reference video'),readOnly:true),
        TextField(controller:musicUrl,decoration:const InputDecoration(labelText:'Optional music URL (your uploaded / licensed audio)'),keyboardType:TextInputType.url),
        OutlinedButton.icon(
          onPressed: () => toggleVoiceover(refresh),
          icon: Icon(recordingVoiceover ? Icons.stop_circle_outlined : Icons.mic_none),
          label: Text(recordingVoiceover ? 'Stop voice recording' : 'Record your invitation voice'),
        ),
        if (voiceoverPath != null) const Text('Voice message uploaded securely • it will be mixed into the invitation video.'),
        OutlinedButton.icon(onPressed:()=>_chooseInvitationPhoto(photoUrl,()=>refresh((){})),icon:const Icon(Icons.photo_library_outlined),label:const Text('Choose and upload couple photo')),
        TextField(controller:photoUrl,decoration:const InputDecoration(labelText:'Uploaded invitation photo URL'),readOnly:true),
        SwitchListTile(value:rsvp,title:const Text('Enable RSVP field'),contentPadding:EdgeInsets.zero,onChanged:(v)=>refresh(()=>rsvp=v)),
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed: recordingVoiceover || generatingAiCopy ? null : () => Navigator.pop(ctx,true),child:const Text('Save draft'))],
    )));
    if(ok!=true){
      if (recordingVoiceover) await voiceRecorder.stop();
      await voiceRecorder.dispose();
      for(final c in [title,bride,groom,venue,address,date,functionName,contact,map,hosts,message,optionalWording,extraFunctions,musicUrl,photoUrl,referenceVideoUrl,referenceVideoPath]){c.dispose();}
      return;
    }
    setState(()=>saving=true);
    try{
      final user=supabase.auth.currentUser;if(user==null)throw Exception('Please sign in again.');
      final reference = referenceVideoUrl.text.trim();
      if (reference.isNotEmpty && !_isSupportedInstagramReference(reference)) throw Exception('Enter a valid HTTPS Instagram Reel link.');
      await supabase.from('digital_wedding_invitations').insert({
        'project_id':projectId,'owner_customer_id':user.id,'title':title.text.trim().isEmpty?'Wedding Invitation':title.text.trim(),
        'template_key':template,'rsvp_enabled':rsvp,
        'event_details':{'presentation_style':presentationStyle,'community':community,'language':language,'family_hosts':hosts.text.trim(),'custom_message':message.text.trim(),'optional_religious_wording':optionalWording.text.trim(),'bride':bride.text.trim(),'groom':groom.text.trim(),'function_name':functionName.text.trim(),'date_time':date.text.trim(),'venue':venue.text.trim(),'address':address.text.trim(),'map_link':map.text.trim(),'rsvp_contact':contact.text.trim(),'functions':[{'name':functionName.text.trim(),'date_time':date.text.trim(),'venue':venue.text.trim(),'address':address.text.trim()},..._parseExtraFunctions(extraFunctions.text)],'music_url':musicUrl.text.trim(),'voiceover_path':voiceoverPath,'photo_url':photoUrl.text.trim(),'reference_video_url':reference,'reference_video_path':referenceVideoPath.text.trim()},
      });
      await load();
    }catch(e){if(mounted)setState(()=>error='Save failed: $e');}
    finally{if (recordingVoiceover) await voiceRecorder.stop(); await voiceRecorder.dispose(); for(final c in [title,bride,groom,venue,address,date,functionName,contact,map,hosts,message,optionalWording,extraFunctions,musicUrl,photoUrl,referenceVideoUrl,referenceVideoPath]){c.dispose();}if(mounted)setState(()=>saving=false);}
  }
  Future<void> editInvitation(Map<String,dynamic> row) async {
    final details = row['event_details'] is Map
        ? Map<String,dynamic>.from(row['event_details'] as Map)
        : <String,dynamic>{};
    final title = TextEditingController(text: row['title']?.toString() ?? '');
    final bride = TextEditingController(text: details['bride']?.toString() ?? '');
    final groom = TextEditingController(text: details['groom']?.toString() ?? '');
    final date = TextEditingController(text: details['date_time']?.toString() ?? '');
    final venue = TextEditingController(text: details['venue']?.toString() ?? '');
    final address = TextEditingController(text: details['address']?.toString() ?? '');
    final functionName = TextEditingController(text: details['function_name']?.toString() ?? '');
    String community = details['community']?.toString() ?? 'Other';
    final map = TextEditingController(text: details['map_link']?.toString() ?? '');
    final contact = TextEditingController(text: details['rsvp_contact']?.toString() ?? '');
    final hosts = TextEditingController(text: details['family_hosts']?.toString() ?? '');
    final message = TextEditingController(text: details['custom_message']?.toString() ?? '');
    final optionalWording = TextEditingController(text: details['optional_religious_wording']?.toString() ?? '');
    final extraFunctions = TextEditingController(text: ((details['functions'] is List ? (details['functions'] as List).skip(1) : const []).whereType<Map>().map((e) => [e['name'],e['date_time'],e['venue'],e['address']].map((v) => v?.toString() ?? '').join(' | ')).join('\n')));
    final musicUrl = TextEditingController(text: details['music_url']?.toString() ?? '');
    final voiceoverPath = TextEditingController(text: details['voiceover_path']?.toString() ?? '');
    final photoUrl = TextEditingController(text: details['photo_url']?.toString() ?? '');
    final referenceVideoUrl = TextEditingController(text: details['reference_video_url']?.toString() ?? '');
    final referenceVideoPath = TextEditingController(text: details['reference_video_path']?.toString() ?? '');
    String language = details['language']?.toString() ?? 'gu';
    String template = row['template_key']?.toString() ?? 'hindu_traditional';
    String presentationStyle = details['presentation_style']?.toString() ?? 'classic_card';
    bool rsvp = row['rsvp_enabled'] == true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => AlertDialog(
          title: const Text('Edit invitation draft'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(controller: title, decoration: const InputDecoration(labelText: 'Invitation title')),
                DropdownButtonFormField<String>(
                  value: community,
                  decoration: const InputDecoration(labelText: 'Community / tradition'),
                  items: const ['Hindu','Muslim','Sikh','Christian','Jain','Buddhist','Parsi','Other'].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
                  onChanged: (v) { if (v != null) refresh(() { community = v; }); },
                ),
                DropdownButtonFormField<String>(
                  value: template,
                  decoration: const InputDecoration(labelText: 'Design template'),
                  items: const [
                    DropdownMenuItem(value: 'hindu_traditional', child: Text('Hindu traditional')),
                    DropdownMenuItem(value: 'muslim_nikah', child: Text('Muslim Nikah')),
                    DropdownMenuItem(value: 'muslim_walima', child: Text('Muslim Walima')),
                    DropdownMenuItem(value: 'sikh_anand_karaj', child: Text('Sikh Anand Karaj')),
                    DropdownMenuItem(value: 'christian_classic', child: Text('Christian classic')),
                    DropdownMenuItem(value: 'jain_traditional', child: Text('Jain traditional')),
                    DropdownMenuItem(value: 'buddhist_traditional', child: Text('Buddhist traditional')),
                    DropdownMenuItem(value: 'parsi_traditional', child: Text('Parsi traditional')),
                    DropdownMenuItem(value: 'custom_minimal', child: Text('Simple / Custom')),
                    DropdownMenuItem(value: 'modern_editorial', child: Text('Modern Editorial 2027')),
                  ],
                  onChanged: (v) { if (v != null) refresh(() => template = v); },
                ),
                DropdownButtonFormField<String>(
                  value: language,
                  decoration: const InputDecoration(labelText: 'Invitation language'),
                  items: const [DropdownMenuItem(value:'gu',child:Text('Gujarati')),DropdownMenuItem(value:'hi',child:Text('Hindi')),DropdownMenuItem(value:'ur',child:Text('Urdu')),DropdownMenuItem(value:'en',child:Text('English'))],
                  onChanged: (v) { if (v != null) refresh(() => language = v); },
                ),
                DropdownButtonFormField<String>(
                  value: presentationStyle,
                  decoration: const InputDecoration(labelText: 'Invitation format'),
                  items: const [
                    DropdownMenuItem(value: 'classic_card', child: Text('Classic digital card')),
                    DropdownMenuItem(value: 'scrolling_webpage', child: Text('Scrolling invitation webpage')),
                    DropdownMenuItem(value: 'cinematic_animated', child: Text('Animated cinematic webpage')),
                  ],
                  onChanged: (v) { if (v != null) refresh(() => presentationStyle = v); },
                ),
                TextField(controller: bride, decoration: const InputDecoration(labelText: 'Bride name')),
                TextField(controller: groom, decoration: const InputDecoration(labelText: 'Groom name')),
                TextField(controller: functionName, decoration: const InputDecoration(labelText: 'Function name')),
                TextField(controller: date, decoration: const InputDecoration(labelText: 'Function date and time')),
                TextField(controller: venue, decoration: const InputDecoration(labelText: 'Venue / hall name')),
                TextField(controller: address, decoration: const InputDecoration(labelText: 'Full address / area / city')),
                TextField(controller: map, decoration: const InputDecoration(labelText: 'Map link (optional)')),
                TextField(controller: contact, decoration: const InputDecoration(labelText: 'RSVP contact (optional)')),
                TextField(controller: hosts, decoration: const InputDecoration(labelText: 'Family / hosts (optional)')),
                TextField(controller: message, decoration: const InputDecoration(labelText: 'Personal message (optional)'), maxLines: 3),
                TextField(controller: optionalWording, decoration: const InputDecoration(labelText: 'Optional religious / blessing wording (your choice)'), maxLines: 2),
                TextField(controller: extraFunctions, decoration: const InputDecoration(labelText: 'Other functions (one per line: Name | Date/time | Venue | Address)'), maxLines: 4),
                TextField(controller: referenceVideoUrl, decoration: const InputDecoration(labelText: 'Instagram Reel inspiration link (optional)', helperText: 'Public HTTPS link only. This stores the reference; it does not download the Reel.'), keyboardType: TextInputType.url),
                OutlinedButton.icon(onPressed: () => _chooseReferenceVideo(referenceVideoPath, () => refresh(() {})), icon: const Icon(Icons.video_library_outlined), label: const Text('Upload reference video (MP4 / MOV / WebM, max 50 MB)')),
                TextField(controller: referenceVideoPath, decoration: const InputDecoration(labelText: 'Private uploaded reference video'), readOnly: true),
                TextField(controller: musicUrl, decoration: const InputDecoration(labelText: 'Optional music URL (uploaded / licensed audio)'), keyboardType: TextInputType.url),
                TextField(controller: voiceoverPath, readOnly: true, decoration: const InputDecoration(labelText: 'Recorded voice message (private cloud storage)')),
                OutlinedButton.icon(onPressed: () => _chooseInvitationPhoto(photoUrl, () => refresh(() {})), icon: const Icon(Icons.photo_library_outlined), label: const Text('Choose and upload couple photo')),
                TextField(controller: photoUrl, decoration: const InputDecoration(labelText: 'Uploaded invitation photo URL'), readOnly: true),
                SwitchListTile(
                  value: rsvp,
                  title: const Text('Enable RSVP (draft setting)'),
                  contentPadding: EdgeInsets.zero,
                  onChanged: (v) => refresh(() => rsvp = v),
                ),
              ]),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save changes')),
          ],
        ),
      ),
    );
    if (ok == true) {
      final reference = referenceVideoUrl.text.trim();
      if (reference.isNotEmpty && !_isSupportedInstagramReference(reference)) {
        setState(() => error = 'Enter a valid HTTPS Instagram Reel link.');
      } else {
      setState(() => saving = true);
      try {
        await supabase.from('digital_wedding_invitations').update({
          'title': title.text.trim().isEmpty ? 'Wedding Invitation' : title.text.trim(),
          'template_key': template,
          'rsvp_enabled': rsvp,
          'event_details': {
            'presentation_style': presentationStyle,
            'community': community,
            'language': language,
            'family_hosts': hosts.text.trim(),
            'custom_message': message.text.trim(),
            'optional_religious_wording': optionalWording.text.trim(),
            'music_url': musicUrl.text.trim(),
            'voiceover_path': voiceoverPath.text.trim(),
            'photo_url': photoUrl.text.trim(),
            'reference_video_url': reference,
            'reference_video_path': referenceVideoPath.text.trim(),
            'bride': bride.text.trim(),
            'groom': groom.text.trim(),
            'function_name': functionName.text.trim(),
            'date_time': date.text.trim(),
            'venue': venue.text.trim(),
            'address': address.text.trim(),
            'functions': [{'name': functionName.text.trim(), 'date_time': date.text.trim(), 'venue': venue.text.trim(), 'address': address.text.trim()}, ..._parseExtraFunctions(extraFunctions.text)],
            'map_link': map.text.trim(),
            'rsvp_contact': contact.text.trim(),
          },
          'updated_at': DateTime.now().toIso8601String(),
        }).eq('id', row['id']).eq('owner_customer_id', supabase.auth.currentUser!.id);
        await load();
      } catch (e) {
        if (mounted) setState(() => error = 'Could not update invitation: $e');
      } finally {
        if (mounted) setState(() => saving = false);
      }
      }
    }
    for (final c in [title, bride, groom, date, venue, address, functionName, map, contact, hosts, message, optionalWording, extraFunctions, musicUrl, photoUrl, referenceVideoUrl, referenceVideoPath]) {
      c.dispose();
    }
  }

  Future<void> publishInvitation(Map<String,dynamic> row) async {
    setState(() => saving = true);
    try {
      final response = await supabase.functions.invoke(
        'wedding-invitation-public',
        body: {'action': 'publish', 'invitationId': row['id']},
      );
      final data = response.data;
      if (response.status < 200 || response.status >= 300 || data is! Map || data['ok'] != true) {
        throw Exception(data is Map ? (data['error'] ?? 'Publish failed') : 'Publish failed');
      }
      final link = data['publicUrl']?.toString() ?? '';
      await load();
      if (link.isNotEmpty && mounted) {
        await Share.share(link, subject: 'Wedding invitation');
      }
    } catch (e) {
      if (mounted) setState(() => error = 'Could not publish invitation: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> unpublishInvitation(Map<String,dynamic> row) async {
    setState(() => saving = true);
    try {
      final response = await supabase.functions.invoke(
        'wedding-invitation-public',
        body: {'action': 'unpublish', 'invitationId': row['id']},
      );
      final data = response.data;
      if (response.status < 200 || response.status >= 300 || data is! Map || data['ok'] != true) {
        throw Exception(data is Map ? (data['error'] ?? 'Unpublish failed') : 'Unpublish failed');
      }
      await load();
    } catch (e) {
      if (mounted) setState(() => error = 'Could not unpublish invitation: $e');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> showRsvpResponses(Map<String,dynamic> row) async {
    try {
      final responses = await supabase.from('wedding_invitation_rsvps')
          .select('guest_name,guest_email,attending,guest_count,message,created_at')
          .eq('invitation_id', row['id']).order('created_at', ascending: false);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Guest RSVP responses'),
          content: SizedBox(
            width: 440,
            child: responses.isEmpty
                ? const Text('No guest responses yet.')
                : ListView(
                    shrinkWrap: true,
                    children: responses.map((r) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(r['guest_name']?.toString() ?? 'Guest'),
                      subtitle: Text([
                        r['attending'] == true ? 'Attending' : 'Not attending',
                        'Guests: ${r['guest_count'] ?? 1}',
                        if ((r['guest_email'] ?? '').toString().isNotEmpty) r['guest_email'].toString(),
                        if ((r['message'] ?? '').toString().isNotEmpty) r['message'].toString(),
                      ].join(' • ')),
                    )).toList(),
                  ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
        ),
      );
    } catch (e) {
      if (mounted) setState(() => error = 'Could not load RSVP responses: $e');
    }
  }

  Future<void> toggleRsvp(Map<String,dynamic> row,bool value)async{
    try{await supabase.from('digital_wedding_invitations').update({'rsvp_enabled':value,'updated_at':DateTime.now().toIso8601String()}).eq('id',row['id']).eq('owner_customer_id',supabase.auth.currentUser!.id);await load();}
    catch(e){if(mounted)setState(()=>error='Could not update RSVP: $e');}
  }
  Future<void> deleteDraft(Map<String,dynamic> row)async{
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Delete invitation draft?'),content:const Text('This only deletes this invitation draft; wedding photos and videos are untouched.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Delete'))]));
    if(ok!=true)return;
    try{await supabase.from('digital_wedding_invitations').delete().eq('id',row['id']).eq('owner_customer_id',supabase.auth.currentUser!.id);await load();}
    catch(e){if(mounted)setState(()=>error='Delete failed: $e');}
  }
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Digital Wedding Invitations')),
    body:loading?const Center(child:CircularProgressIndicator()):ListView(padding:const EdgeInsets.all(16),children:[
      const Chip(label:Text('Free feature')),
      const Text('Create a separate invitation for each function. Add couple photo and details, then create a 48-second vertical MP4 invitation. Instagram references are saved separately and are not automatically copied or analysed.'),
      const SizedBox(height:12),
      FilledButton.icon(onPressed:saving?null:createInvitation,icon:const Icon(Icons.add),label:Text(saving?'Saving…':'Create invitation draft')),
      if(error!=null)Text(error!,style:const TextStyle(color:Colors.red)),
      if(invitations.isEmpty)const Card(child:Padding(padding:EdgeInsets.all(16),child:Text('No invitation drafts yet.'))),
      ...invitations.map((row){
        final details=row['event_details'] is Map?Map<String,dynamic>.from(row['event_details'] as Map):<String,dynamic>{};
        return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(row['title'].toString(),style:Theme.of(context).textTheme.titleMedium),
          Text('Community: ${details['community'] ?? 'Custom'} • Design: ${row['template_key']}'),
          if ((details['reference_video_url'] ?? '').toString().isNotEmpty) const Text('Instagram inspiration link saved • Reference only; no automatic download or video generation.'),
          if ((details['reference_video_path'] ?? '').toString().isNotEmpty) const Text('Private reference video uploaded • saved for reference, not automatically analysed'),
          OutlinedButton.icon(onPressed: saving ? null : () => generateInvitationVideo(row), icon: const Icon(Icons.movie_creation_outlined), label: const Text('Create 48-second invitation MP4')),
          if ((details['function_name'] ?? '').toString().isNotEmpty) Text('Function: ${details['function_name']}'),
          if((details['bride']??'').toString().isNotEmpty||(details['groom']??'').toString().isNotEmpty)Text('${details['bride']??''} & ${details['groom']??''}'),
          if((details['date_time']??'').toString().isNotEmpty)Text('Date: ${details['date_time']}'),
          if((details['venue']??'').toString().isNotEmpty)Text('Venue: ${details['venue']}'),
          if((details['address']??'').toString().isNotEmpty)Text('Address: ${details['address']}'),
          SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('RSVP enabled (draft setting)'),value:row['rsvp_enabled']==true,onChanged:(v)=>toggleRsvp(row,v)),
          if (row['published_at'] == null) ...[
            FilledButton.icon(
              onPressed: saving ? null : () => publishInvitation(row),
              icon: const Icon(Icons.public),
              label: const Text('Publish share link'),
            ),
          ] else ...[
            Text('Published invitation • Guest link active', style: TextStyle(color: Colors.green.shade700)),
            Wrap(spacing: 8, children: [
              OutlinedButton.icon(
                onPressed: saving ? null : () => Share.share(
                  '${supabaseUrl}/functions/v1/wedding-invitation-public?slug=${row['public_slug']}',
                  subject: 'Wedding invitation',
                ),
                icon: const Icon(Icons.share_outlined),
                label: const Text('Share link'),
              ),
              OutlinedButton.icon(
                onPressed: saving ? null : () => showRsvpResponses(row),
                icon: const Icon(Icons.people_outline),
                label: const Text('View RSVPs'),
              ),
              TextButton.icon(
                onPressed: saving ? null : () => unpublishInvitation(row),
                icon: const Icon(Icons.link_off),
                label: const Text('Unpublish'),
              ),
            ]),
          ],
          Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
            TextButton.icon(onPressed: saving ? null : () => editInvitation(row), icon: const Icon(Icons.edit_outlined), label: const Text('Edit')),
            TextButton.icon(onPressed: saving ? null : () => deleteDraft(row), icon: const Icon(Icons.delete_outline), label: const Text('Delete draft')),
          ]),
        ])));
      }),
    ]),
  );
}