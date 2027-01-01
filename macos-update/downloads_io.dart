import 'dart:io';
import 'dart:convert';
import 'package:http/http.dart' as http;

String downloadName(String value,{String fallback='Sconosciuto',bool preserveExtension=false}){
  var s=value.replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'),'_').trim();
  if(s.runes.length>100){
    final dot=s.lastIndexOf('.');
    final ext=preserveExtension&&dot>0&&s.length-dot<=9?s.substring(dot):'';
    s=String.fromCharCodes(s.runes.take(80))+ext;
  }
  s=s.replaceFirst(RegExp(r'[. ]+$'),'');
  if(s.isEmpty||s=='.'||s=='..')s=fallback;
  if(RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)',caseSensitive:false).hasMatch(s))s='_'
    +s;
  return s;
}
class DownloadSession {
  bool cancelled=false;
  http.Client? _client;
  void cancel(){cancelled=true;_client?.close();}
  void check(){if(cancelled)throw const DownloadFailure('Download annullato.');}
  Future<bool> save(Uri uri,String root,List<String> parts,int? expectedSize) async {
    check();
    if(parts.length!=3)throw const DownloadFailure('Percorso non valido.');
    final base=await Directory(root).resolveSymbolicLinks();
    var path=base;
    for(final part in parts.take(2)){
      path+=Platform.pathSeparator+downloadName(part);
      final type=await FileSystemEntity.type(path,followLinks:false);
      if(type==FileSystemEntityType.notFound){await Directory(path).create();}
      else if(type!=FileSystemEntityType.directory){throw const DownloadFailure('Cartella non valida o collegamento simbolico.');}
    }
    final destination=File(path+Platform.pathSeparator+downloadName(parts.last,preserveExtension:true));
    if(await FileSystemEntity.type(destination.path,followLinks:false)!=FileSystemEntityType.notFound)return false;
    final temp=await Directory(path).createTemp('.foxtrot-');
    final partial=File(temp.path+Platform.pathSeparator+'download.part');
    final client=http.Client();_client=client;
    var owned=false,completed=false;
    try{
      check();
      final response=await client.send(http.Request('GET',uri)..followRedirects=false).timeout(const Duration(seconds:30));
      final type=(response.headers['content-type']??'').toLowerCase();
      if(response.statusCode!=200||type.contains('json')||type.contains('xml')||type.startsWith('text/')||type.contains('zip')){
        throw const DownloadFailure('Il server non ha restituito un file audio. Verifica i permessi di download.');
      }
      final sink=partial.openWrite();
      var count=0;
      try{
        await for(final chunk in response.stream.timeout(const Duration(seconds:45))){
          check();
          if(count==0){
            final prefix=utf8.decode(chunk.take(80).toList(),allowMalformed:true).trimLeft();
            if(prefix.startsWith('{')||prefix.startsWith('<?xml')||prefix.toLowerCase().startsWith('<html')||prefix.toLowerCase().startsWith('<!doctype html'))throw const DownloadFailure('Risposta del server non audio.');
          }
          count+=chunk.length;
          if(expectedSize!=null&&expectedSize>0&&count>expectedSize)throw const DownloadFailure('Dimensione diversa dall’originale.');
          sink.add(chunk);
          await sink.flush();
        }
      }finally{await sink.close();}
      check();
      if(count==0||(response.contentLength!=null&&response.contentLength!=count)||(expectedSize!=null&&expectedSize>0&&expectedSize!=count)){
        throw const DownloadFailure('File incompleto o transcodificato: non salvato.');
      }
      if(await FileSystemEntity.type(destination.path,followLinks:false)!=FileSystemEntityType.notFound)return false;
      await destination.create(exclusive:true);owned=true;
      final output=destination.openWrite();
      try{
        await for(final chunk in partial.openRead()){check();output.add(chunk);await output.flush();}
      }finally{await output.close();}
      check();completed=true;
      return true;
    }finally{
      client.close();_client=null;
      if(owned&&!completed){try{await destination.delete();}catch(_){}}
      try{await temp.delete(recursive:true);}catch(_){}
    }
  }
}
class DownloadFailure implements Exception {
  const DownloadFailure(this.message);
  final String message;
}
