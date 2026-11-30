import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../services/backend.dart';
import '../services/editor_media_sync_service.dart';

class _ReelAsset {
  const _ReelAsset({required this.file, required this.title, required this.cloud});
  final File file;
  final String title;
  final bool cloud;
}

class WeddingInstagramHandoffScreen extends StatefulWidget {
  const WeddingInstagramHandoffScreen({super.key});
  @override
  State<WeddingInstagramHandoffScreen> createState()=>_WeddingInstagramHandoffScreenState();
}

class _WeddingInstagramHandoffScreenState extends State<WeddingInstagramHandoffScreen>{
  bool loading=true;
  String? error;
  List<_ReelAsset> reels=[];
  final _mediaSync=EditorMediaSyncService();

  @override
  void initState(){super.initState();load();}

  Future<void> load()async{
    setState(()=>loading=true);
    try{
      final found=<String,_ReelAsset>{};
      final dir=await getApplicationDocumentsDirectory();
      final entries=await dir.list().toList();
      final local=entries.whereType<File>().where((e)=>e.path.split('/').last.startsWith('wedding-reel-')&&e.path.endsWith('.mp4')).toList();
      local.sort((a,b)=>b.lastModifiedSync().compareTo(a.lastModifiedSync()));
      for(final file in local){
        found[file.path]=_ReelAsset(file:file,title:file.path.split('/').last,cloud:false);
      }

      final user=supabase.auth.currentUser;
      if(user==null)throw Exception('Please sign in again to load saved reels.');
      final rows=await supabase.from('wedding_reel_exports')
        .select('id,project_id,editor_project_id,export_drive_file_id,preset_key,created_at,status')
        .eq('owner_customer_id',user.id)
        .eq('status','ready')
        .not('export_drive_file_id','is',null)
        .order('created_at',ascending:false)
        .limit(30);
      for(final raw in rows.whereType<Map>()){
        final row=Map<String,dynamic>.from(raw);
        final editorId=row['editor_project_id']?.toString();
        final driveId=row['export_drive_file_id']?.toString();
        if(editorId==null||editorId.isEmpty||driveId==null||driveId.isEmpty)continue;
        try{
          final file=await _mediaSync.downloadFile(
            editorProjectId:editorId,
            fileId:driveId,
            filename:'wedding-reel-${row['id']}.mp4',
          );
          found[file.path]=_ReelAsset(
            file:file,
            title:'${row['preset_key']??'Wedding Reel'} • ${row['created_at']??''}',
            cloud:true,
          );
        }catch(e){
          error='Some saved Drive reels could not be restored: $e';
        }
      }
      if(mounted)setState(()=>reels=found.values.toList());
    }catch(e){
      if(mounted)setState(()=>error='Could not load saved reels: $e');
    }finally{
      if(mounted)setState(()=>loading=false);
    }
  }

  Future<void> _share(_ReelAsset reel)async{
    try{
      await Share.shareXFiles(
        [XFile(reel.file.path,mimeType:'video/mp4')],
        text:'Wedding Reel',
      );
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Could not open Android sharing: $e')));
    }
  }

  @override
  Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(
      title:const Text('Instagram Reels'),
      actions:[IconButton(onPressed:loading?null:load,icon:const Icon(Icons.refresh),tooltip:'Refresh saved reels')],
    ),
    body:loading?const Center(child:CircularProgressIndicator()):ListView(padding:const EdgeInsets.all(16),children:[
      const Text('Choose an exported 9:16 wedding reel and send it to Instagram using Android sharing. Select Instagram if installed, then finish the post inside Instagram. Reels saved to your Google Drive can also be restored here.'),
      const SizedBox(height:12),
      const Card(child:Padding(padding:EdgeInsets.all(16),child:Text('This uses Instagram’s supported Android share flow. Automatic publishing from inside this app requires a Meta developer app, professional account authorization, approved publishing permissions and Meta app review. Never enter your Instagram password here.'))),
      if(error!=null)Padding(padding:const EdgeInsets.only(bottom:10),child:Text(error!,style:const TextStyle(color:Colors.orange))),
      if(reels.isEmpty)const Text('No exported reels found on this device or connected Google Drive. Create a 9:16 reel from a wedding project first.'),
      ...reels.map((reel)=>Card(child:ListTile(
        leading:Icon(reel.cloud?Icons.cloud_done_outlined:Icons.video_library_outlined),
        title:Text(reel.title),
        subtitle:Text('${(reel.file.lengthSync()/1024/1024).toStringAsFixed(1)} MB • ${reel.cloud?'Restored from Google Drive':'On this device'}'),
        trailing:IconButton(icon:const Icon(Icons.send_outlined),tooltip:'Share to Instagram',onPressed:()=>_share(reel)),
      ))),
    ]),
  );
}
