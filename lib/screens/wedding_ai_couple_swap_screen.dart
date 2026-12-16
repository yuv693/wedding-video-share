import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:video_player/video_player.dart';
import 'package:http/http.dart' as http;
import '../services/backend.dart';
import '../services/project_drive_media_service.dart';

class WeddingAiCoupleSwapScreen extends StatefulWidget {
  const WeddingAiCoupleSwapScreen({super.key,required this.projectId,required this.projectTitle});
  final String projectId;
  final String projectTitle;
  @override
  State<WeddingAiCoupleSwapScreen> createState()=>_WeddingAiCoupleSwapScreenState();
}
class _WeddingAiCoupleSwapScreenState extends State<WeddingAiCoupleSwapScreen>{
  File? _video,_bride,_groom;
  bool _brideConsent=false,_groomConsent=false,_creditConsent=false,_busy=false;
  String? _jobId,_status,_error,_resultPath;
  String _message='Choose a licensed wedding video and clear face photos for both people.';
  final ProjectDriveMediaService _drive = ProjectDriveMediaService();
  Future<File?> _pick({required FileType type}) async{
    final result=await FilePicker.platform.pickFiles(type:type,allowMultiple:false);
    final path=result?.files.single.path;
    return path==null?null:File(path);
  }
  Future<void> _pickVideo() async{
    final f=await _pick(type:FileType.video);if(f==null)return;
    if(await f.length()>200*1024*1024){setState(()=>_error='Video must be 200 MB or smaller.');return;}
    final controller=VideoPlayerController.file(f);
    try{await controller.initialize();if(controller.value.duration>const Duration(seconds:300)){setState(()=>_error='Choose a video of 5 minutes or less.');return;}}
    finally{await controller.dispose();}
    setState(()=>_video=f);
  }
  Future<void> _pickFace(bool bride) async{
    final f=await _pick(type:FileType.image);if(f==null)return;
    if(await f.length()>10*1024*1024){setState(()=>_error='Each face photo must be 10 MB or smaller.');return;}
    setState(()=>bride?_bride=f:_groom=f);
  }
  String _ext(File f,String fallback)=>f.path.contains('.')?f.path.split('.').last.toLowerCase():fallback;
  String _imageMime(File f){final e=_ext(f,'jpg');return e=='png'?'image/png':e=='webp'?'image/webp':'image/jpeg';}
  Future<String> _upload(File file,String prefix,String fallback,String mime) async{
    final result = await _drive.upload(
      projectId: widget.projectId,
      file: file,
      filename: '${DateTime.now().microsecondsSinceEpoch}_$prefix.${_ext(file,fallback)}',
      mimeType: mime,
      mediaKind: prefix == 'template' ? 'video' : 'image',
    );
    final fileId = result['fileId']?.toString();
    if (fileId == null || fileId.isEmpty) throw Exception('Google Drive did not confirm the uploaded file.');
    return fileId;
  }
  Future<void> _submit() async{
    if(_video==null||_bride==null||_groom==null){setState(()=>_error='Select the wedding video and both face photos first.');return;}
    if(!_brideConsent||!_groomConsent){setState(()=>_error='Both people must confirm consent before face replacement.');return;}
    if(!_creditConsent){setState(()=>_error='Confirm that the external AI provider may charge credits for this video.');return;}
    setState(()=>_busy=true);_error=null;_status=null;
    try{
      final editorProjectId = await _drive.editorProjectId(widget.projectId);
      final fileIds=await Future.wait([
        _upload(_video!,'template','mp4','video/mp4'),
        _upload(_bride!,'bride','jpg',_imageMime(_bride!)),
        _upload(_groom!,'groom','jpg',_imageMime(_groom!)),
      ]);
      final response=await supabase.functions.invoke('wedding-ai-couple-swap',body:{
        'action':'submit','projectId':widget.projectId,'editorProjectId':editorProjectId,
        'templateDriveFileId':fileIds[0],'brideDriveFileId':fileIds[1],'groomDriveFileId':fileIds[2],
        'brideConsent':_brideConsent,'groomConsent':_groomConsent,
      });
      final data=response.data is Map?Map<String,dynamic>.from(response.data):<String,dynamic>{};
      if(response.status<200||response.status>=300)throw Exception(data['error']??'Could not start AI face replacement.');
      _jobId=data['jobId']?.toString();_status=data['status']?.toString()??'processing';
      _message='AI task submitted. Processing may take several minutes; check status below.';
    }catch(e){_error=e.toString();}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _refresh() async{
    if(_jobId==null)return;
    setState(()=>_busy=true);_error=null;
    try{
      final response=await supabase.functions.invoke('wedding-ai-couple-swap',body:{'action':'status','jobId':_jobId});
      final data=response.data is Map?Map<String,dynamic>.from(response.data):<String,dynamic>{};
      if(response.status<200||response.status>=300)throw Exception(data['error']??'Status check failed.');
      _status=data['status']?.toString()??'processing';
      if(_status=='ready'){
        final driveFileId=data['resultDriveFileId']?.toString();
        if(driveFileId==null||driveFileId.isEmpty)throw Exception('Google Drive result is not ready yet.');
        final file=await _drive.download(projectId:widget.projectId,fileId:driveFileId,filename:'wedding-couple-reel-$_jobId.mp4');
        _resultPath=file.path;
        _message='AI face replacement finished. Review the video before sharing.';
      }else if(_status=='needs_face_selection'){
        _message='AI detected multiple possible faces. This task needs face-selection support before it can continue.';
      }else if(_status=='failed'){
        _message='AI processing failed. Your original files are unchanged.';
      }else{
        _message='AI is processing your wedding video. Check again in a little while.';
      }
    }catch(e){_error=e.toString();}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _share() async{final p=_resultPath;if(p!=null)await Share.shareXFiles([XFile(p)],text:'My personalized wedding reel');}
  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('AI Couple Face Replacement')),
    body:ListView(padding:const EdgeInsets.all(16),children:[
      const Text('Keep the original wedding video scene and replace the bride and groom faces with the two consenting people’s photos. Use only video and photos you own or have permission to edit.'),
      const SizedBox(height:14),
      OutlinedButton.icon(onPressed:_busy?null:_pickVideo,icon:const Icon(Icons.video_library),label:Text(_video==null?'Choose wedding template video':'Video: ${_video!.path.split('/').last}')),
      const SizedBox(height:8),
      OutlinedButton.icon(onPressed:_busy?null:()=>_pickFace(true),icon:const Icon(Icons.face),label:Text(_bride==null?'Upload bride face photo':'Bride photo: ${_bride!.path.split('/').last}')),
      const SizedBox(height:8),
      OutlinedButton.icon(onPressed:_busy?null:()=>_pickFace(false),icon:const Icon(Icons.face_3),label:Text(_groom==null?'Upload groom face photo':'Groom photo: ${_groom!.path.split('/').last}')),
      const SizedBox(height:12),
      CheckboxListTile(value:_brideConsent,onChanged:_busy?null:(v)=>setState(()=>_brideConsent=v??false),contentPadding:EdgeInsets.zero,title:const Text('Bride confirms she consents to AI face replacement and processing of her photo.')),
      CheckboxListTile(value:_groomConsent,onChanged:_busy?null:(v)=>setState(()=>_groomConsent=v??false),contentPadding:EdgeInsets.zero,title:const Text('Groom confirms he consents to AI face replacement and processing of his photo.')),
      CheckboxListTile(value:_creditConsent,onChanged:_busy?null:(v)=>setState(()=>_creditConsent=v??false),contentPadding:EdgeInsets.zero,title:const Text('I understand this external AI video service may consume paid credits. I will check the price and balance in the provider account.')),
      const SizedBox(height:8),
      FilledButton.icon(onPressed:_busy?null:_submit,icon:const Icon(Icons.auto_awesome),label:Text(_busy?'Please wait…':'Create AI couple reel')),
      if(_jobId!=null)...[
        const SizedBox(height:14),Text('Job: $_jobId',style:const TextStyle(fontSize:12)),
        Text('Status: ${_status??'queued'}',style:const TextStyle(fontWeight:FontWeight.w700)),
        Text(_message),
        OutlinedButton.icon(onPressed:_busy?null:_refresh,icon:const Icon(Icons.refresh),label:const Text('Check AI result')),
      ],
      if(_resultPath!=null)FilledButton.icon(onPressed:_share,icon:const Icon(Icons.share),label:const Text('Share finished reel')),
      if(_error!=null)Padding(padding:const EdgeInsets.only(top:12),child:Text(_error!,style:const TextStyle(color:Colors.red))),
      const SizedBox(height:10),
      const Text('AI processing uses an external provider and may consume paid credits. The feature remains unavailable until the provider API key and account credits are configured.',style:TextStyle(fontSize:12,color:Colors.black54)),
    ]),
  );
}
