import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../services/backend.dart';

const int _chunkBytes=8*1024*1024;
const int _maxMediaBytes=40000000000;
const _secure=FlutterSecureStorage();
Map<String,dynamic> _map(dynamic v){if(v is Map<String,dynamic>)return v;if(v is Map)return v.map((k,v)=>MapEntry(k.toString(),v));return <String,dynamic>{};}
String _mime(String name){switch(name.toLowerCase().split('.').last){case 'jpg':case 'jpeg':return 'image/jpeg';case 'png':return 'image/png';case 'gif':return 'image/gif';case 'webp':return 'image/webp';case 'heic':return 'image/heic';case 'mp4':return 'video/mp4';case 'mov':return 'video/quicktime';case 'm4v':return 'video/x-m4v';case 'webm':return 'video/webm';case 'mkv':return 'video/x-matroska';case '3gp':return 'video/3gpp';default:return 'application/octet-stream';}}

class WeddingQrMediaShareScreen extends StatefulWidget {
 const WeddingQrMediaShareScreen({super.key});
 @override State<WeddingQrMediaShareScreen> createState()=>_WeddingQrMediaShareScreenState();
}
class _WeddingQrMediaShareScreenState extends State<WeddingQrMediaShareScreen>{
 bool _loading=true,_busy=false;
 String? _error,_status;
 List<Map<String,dynamic>> _shares=[];
 final Map<String,String> _tokens={},_pins={};
 @override void initState(){super.initState();_load();}
 Future<void> _load() async{
  setState(()=>_loading=true);
  try{
   final r=await supabase.functions.invoke('wedding-qr-media',body:{'action':'list'}),d=_map(r.data);
   if(r.status!=200||d['ok']!=true)throw Exception(d['error']??'Could not load shares.');
   final rows=(d['shares'] as List? ?? const []).whereType<Map>().map((e)=>Map<String,dynamic>.from(e)).toList();
   final tokens=<String,String>{},pins=<String,String>{};
   for(final row in rows){final id=row['id'].toString();final t=await _secure.read(key:'qr_media_token_'+id);final p=await _secure.read(key:'qr_media_pin_'+id);if(t!=null)tokens[id]=t;if(p!=null)pins[id]=p;}
   if(!mounted)return;setState(() {_shares=rows;_tokens..clear()..addAll(tokens);_pins..clear()..addAll(pins);});
  }catch(e){if(mounted)setState(()=>_error='Load failed: '+e.toString());}
  finally{if(mounted)setState(()=>_loading=false);}
 }
 Future<Map<String,String>?> _details({String title='My wedding media',String pin=''}) async{
  final tc=TextEditingController(text:title),pc=TextEditingController(text:pin);
  final v=await showDialog<Map<String,String>>(context:context,builder:(ctx)=>AlertDialog(
   title:const Text('Private QR share'),
   content:Column(mainAxisSize:MainAxisSize.min,children:[
    TextField(controller:tc,maxLength:120,decoration:const InputDecoration(labelText:'Share title')),
    TextField(controller:pc,keyboardType:TextInputType.number,maxLength:8,obscureText:true,decoration:const InputDecoration(labelText:'PIN (4–8 digits)')),
   ]),
   actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,{'title':tc.text.trim(),'pin':pc.text.trim()}),child:const Text('Continue'))],
  ));
  tc.dispose();pc.dispose();if(v==null)return null;
  if(v['title']!.isEmpty||!RegExp(r'^\d{4,8}$').hasMatch(v['pin']!)){if(mounted)setState(()=>_error='Share title is required and PIN must be 4–8 digits.');return null;}
  return v;
 }
 Future<void> _createShare() async{
  final pick=await FilePicker.platform.pickFiles(type:FileType.media,allowMultiple:false,withReadStream:true);
  if(pick==null||pick.files.isEmpty)return;final file=pick.files.single,mime=_mime(pick.files.single.name);
  if(file.size<=0||file.size>_maxMediaBytes||!(mime.startsWith('image/')||mime.startsWith('video/'))){setState(()=>_error='Choose a valid photo or video up to 40 GB.');return;}
  final detail=await _details(title:file.name);if(detail==null)return;
  setState(() {_busy=true;_error=null;_status='Preparing your Google Drive upload…';});
  try{
   final start=await supabase.functions.invoke('wedding-qr-media',body:{'action':'create_upload','title':detail['title'],'filename':file.name,'mimeType':mime,'sizeBytes':file.size,'pin':detail['pin']});
   final data=_map(start.data);if(start.status!=200||data['ok']!=true)throw Exception(data['error']??'Could not prepare upload.');
   final id=data['shareId'].toString(),token=data['token'].toString(),url=data['shareUrl'].toString(),upload=Uri.parse(data['uploadUrl'].toString());
   if(upload.scheme!='https'||upload.host!='www.googleapis.com'||!RegExp(r'^[a-f0-9]{64}$').hasMatch(token))throw Exception('Google Drive returned invalid upload details.');
   await _secure.write(key:'qr_media_token_'+id,value:token);await _secure.write(key:'qr_media_pin_'+id,value:detail['pin']);
   final source=file.readStream??(file.path!=null?File(file.path!).openRead():null);if(source==null)throw Exception('Android could not open the selected file.');
   final iterator=StreamIterator<List<int>>(source),buffer=<int>[];var ended=false,offset=0,fileId='';
   try{
    while(offset<file.size){
     final wanted=min(_chunkBytes,file.size-offset);
     while(buffer.length<wanted&&!ended){if(await iterator.moveNext())buffer.addAll(iterator.current);else ended=true;}
     if(buffer.isEmpty)throw Exception('Selected file stream ended early.');
     final take=min(wanted,buffer.length),chunk=Uint8List.fromList(buffer.sublist(0,take));buffer.removeRange(0,take);var sentOffset=0;
     while(sentOffset<chunk.length){
      if(mounted)setState(()=>_status='Uploading '+file.name+': '+(((offset+sentOffset)/file.size)*100).toStringAsFixed(0)+'%');
      final begin=offset+sentOffset,end=offset+chunk.length-1;
      final response=await http.put(upload,headers:{'Content-Type':mime,'Content-Length':(chunk.length-sentOffset).toString(),'Content-Range':'bytes '+begin.toString()+'-'+end.toString()+'/'+file.size.toString()},body:Uint8List.sublistView(chunk,sentOffset)).timeout(const Duration(minutes:5));
      if(response.statusCode==200||response.statusCode==201){final meta=_map(jsonDecode(response.body));fileId=meta['id']?.toString()??'';final actual=int.tryParse(meta['size']?.toString()??'')??-1;if(fileId.isEmpty||actual!=file.size)throw Exception('Google Drive did not verify the full uploaded file.');offset=file.size;sentOffset=chunk.length;break;}
      if(response.statusCode==308){final range=response.headers['range'];final match=range==null?null:RegExp(r'bytes=0-(\d+)').firstMatch(range);final accepted=match==null?offset: int.parse(match.group(1)!)+1;final advanced=accepted-(offset+sentOffset);if(advanced<=0||advanced>chunk.length-sentOffset)throw Exception('Google Drive returned an invalid upload checkpoint.');sentOffset+=advanced;continue;}
      throw Exception('Google Drive upload failed (HTTP '+response.statusCode.toString()+').');
     }
     if(fileId.isEmpty)offset+=chunk.length;
    }
   }finally{await iterator.cancel();}
   if(fileId.isEmpty)throw Exception('Google Drive did not confirm the uploaded file.');
   final done=await supabase.functions.invoke('wedding-qr-media',body:{'action':'finalize_upload','shareId':id,'fileId':fileId}),finish=_map(done.data);
   if(done.status!=200||finish['ok']!=true)throw Exception(finish['error']??'Uploaded file could not be verified.');
   if(mounted)setState(()=>_status='Upload complete. Your QR share is ready.');
   await _load();if(mounted)await _showQr(id,url);
  }catch(e){if(mounted)setState(()=>_error='Upload failed: '+e.toString());}
  finally{if(mounted)setState(()=>_busy=false);}
 }
 Future<void> _showQr(String id,String url) async{
  await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(
   title:const Text('Your QR is ready'),
   content:Column(mainAxisSize:MainAxisSize.min,children:[Container(color:Colors.white,padding:const EdgeInsets.all(12),child:QrImageView(data:url,size:220)),const SizedBox(height:8),const Text('QR image aur PIN alag-alag share karein.'),SelectableText(url)]),
   actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close')),TextButton(onPressed:()=>_shareQr(url),child:const Text('Share QR image')),FilledButton(onPressed:()=>Share.share('Private media PIN: '+(_pins[id]??''),subject:'Private media PIN'),child:const Text('Share PIN separately'))],
  ));
 }
 Future<void> _shareQr(String url) async{
  try{final painter=QrPainter(data:url,version:QrVersions.auto,gapless:true),bytes=await painter.toImageData(1024,format:ui.ImageByteFormat.png);if(bytes==null)throw Exception('QR image could not be created.');final dir=await getTemporaryDirectory(),file=File(dir.path+'/wedding-qr-share.png');await file.writeAsBytes(bytes.buffer.asUint8List(),flush:true);await Share.shareXFiles([XFile(file.path)],text:'Scan this QR code to open the private wedding photo/video. PIN will be sent separately.');}
  catch(e){if(mounted)setState(()=>_error='QR share failed: '+e.toString());}
 }
 Future<void> _changePin(Map<String,dynamic> share) async{
  final id=share['id'].toString(),v=await _details(title:share['title'].toString(),pin:_pins[id]??'');if(v==null)return;
  try{final r=await supabase.functions.invoke('wedding-qr-media',body:{'action':'set_pin','shareId':id,'pin':v['pin']});final d=_map(r.data);if(r.status!=200||d['ok']!=true)throw Exception(d['error']??'PIN update failed.');await _secure.write(key:'qr_media_pin_'+id,value:v['pin']);if(mounted)setState(()=>_pins[id]=v['pin']!);if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('PIN updated. Share the new PIN separately.')));}
  catch(e){if(mounted)setState(()=>_error='PIN update failed: '+e.toString());}
 }
 Future<void> _revoke(Map<String,dynamic> share) async{
  final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Revoke QR access?'),content:const Text('QR link access will stop immediately. The original photo/video stays in your Google Drive.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Revoke'))]));
  if(yes!=true)return;try{final id=share['id'].toString(),r=await supabase.functions.invoke('wedding-qr-media',body:{'action':'revoke','shareId':id}),d=_map(r.data);if(r.status!=200||d['ok']!=true)throw Exception(d['error']??'Revoke failed.');await _secure.delete(key:'qr_media_token_'+id);await _secure.delete(key:'qr_media_pin_'+id);await _load();}
  catch(e){if(mounted)setState(()=>_error='Revoke failed: '+e.toString());}
 }
 String _pretty(dynamic raw){final n=(raw as num?)?.toDouble()??0;if(n<1024)return n.toInt().toString()+' B';if(n<1048576)return (n/1024).toStringAsFixed(1)+' KB';if(n<1073741824)return (n/1048576).toStringAsFixed(1)+' MB';return (n/1073741824).toStringAsFixed(2)+' GB';}
 @override Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(title:const Text('QR Photo / Video Share'),actions:[IconButton(onPressed:_busy?null:_load,icon:const Icon(Icons.refresh))]),
  body:_loading?const Center(child:CircularProgressIndicator()):ListView(padding:const EdgeInsets.all(16),children:[
   const Card(child:Padding(padding:EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('Free private media sharing',style:TextStyle(fontWeight:FontWeight.bold,fontSize:17)),SizedBox(height:6),Text('Upload a photo or video to your own connected Google Drive. Create a QR code protected by a PIN. Send the QR image and PIN separately on WhatsApp. No OTP or receiver login.')] ))),
   FilledButton.icon(onPressed:_busy?null:_createShare,icon:const Icon(Icons.add_photo_alternate_outlined),label:const Text('Upload photo / video and create QR')),
   if(_busy)const LinearProgressIndicator(),if(_status!=null)Padding(padding:const EdgeInsets.symmetric(vertical:8),child:Text(_status!)),if(_error!=null)Padding(padding:const EdgeInsets.symmetric(vertical:8),child:Text(_error!,style:const TextStyle(color:Colors.red))),
   if(_shares.isEmpty)const Padding(padding:EdgeInsets.all(16),child:Text('No QR photo/video shares yet.')),
   ..._shares.map((s){final id=s['id'].toString(),revoked=s['revoked_at']!=null,uploaded=s['upload_status']=='uploaded',token=_tokens[id],url=token==null?null:supabaseUrl+'/functions/v1/wedding-qr-media?token='+token;return Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(s['title']?.toString()??s['original_filename'].toString(),style:Theme.of(context).textTheme.titleMedium),Text(s['original_filename'].toString()+' • '+_pretty(s['file_size_bytes'])),Text(revoked?'Access revoked':uploaded?'Active private share':'Upload incomplete'),
    if(!revoked&&uploaded&&url!=null)Wrap(spacing:8,runSpacing:8,children:[OutlinedButton.icon(onPressed:()=>_showQr(id,url),icon:const Icon(Icons.qr_code),label:const Text('Show / share QR')),OutlinedButton.icon(onPressed:()=>Share.share('Private media PIN: '+(_pins[id]??'')),icon:const Icon(Icons.password),label:const Text('Share PIN')),TextButton(onPressed:()=>_changePin(s),child:const Text('Change PIN')),TextButton(onPressed:()=>_revoke(s),child:const Text('Revoke QR'))]) else if(!revoked)TextButton(onPressed:()=>_revoke(s),child:const Text('Revoke incomplete share')),
   ])) );}),
  ]),
 );
}
