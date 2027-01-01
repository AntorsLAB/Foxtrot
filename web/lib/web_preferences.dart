import 'dart:convert';
import 'dart:typed_data';
import 'package:shared_preferences/shared_preferences.dart';

// Only hashed-account layout preferences are persisted in the browser.
// No login, music, tokens or listening session are stored here.
class ArtistImages {
  bool _allowed(String key)=>RegExp(r'^ui-v0[0-9]{2}-[a-f0-9]{64}$').hasMatch(key);
  Future<Uint8List?> read(String key) async {
    if(!_allowed(key))return null;
    final value=(await SharedPreferences.getInstance()).getString('foxtrot.web.$key');
    return value==null?null:base64Decode(value);
  }
  Future<void> put(String key, Uint8List bytes) async {
    if(!_allowed(key)||bytes.length>256*1024)return;
    await (await SharedPreferences.getInstance()).setString('foxtrot.web.$key',base64Encode(bytes));
  }
  Future<void> remove(String key) async {
    if(_allowed(key))await (await SharedPreferences.getInstance()).remove('foxtrot.web.$key');
  }
}
