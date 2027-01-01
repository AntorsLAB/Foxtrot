import 'dart:io';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';

class ArtistImages {
  Future<File> _file(String key) async {
    final base=await getApplicationSupportDirectory();
    final directory=Directory('${base.path}/foxtrot-artist-images');
    await directory.create(recursive:true);
    return File('${directory.path}/$key.image');
  }
  Future<Uint8List?> read(String key) async {
    try { final file=await _file(key); return await file.exists()?await file.readAsBytes():null; }
    catch (_) { return null; }
  }
  Future<void> put(String key, Uint8List bytes) async {
    final file=await _file(key);
    final tmp=File('${file.path}.tmp');
    await tmp.writeAsBytes(bytes,flush:true);
    try { await tmp.rename(file.path); }
    finally { if(await tmp.exists()) await tmp.delete(); }
  }
  Future<void> remove(String key) async {
    final file=await _file(key);
    if(await file.exists()) await file.delete();
  }
}
