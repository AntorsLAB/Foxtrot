import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:file_selector/file_selector.dart';
import 'downloads_stub.dart';
import 'web_preferences.dart';
import 'browser_media_stub.dart' if (dart.library.js_interop) 'browser_media_web.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:url_launcher/url_launcher.dart';

typedef Json = Map<String, dynamic>;
List<Json> rows(dynamic x) => x is List ? x.whereType<Map>().map((e) => Map<String,dynamic>.from(e)).toList() : [];
Json obj(dynamic x) => x is Map ? Map<String,dynamic>.from(x) : {};
String val(Json x, String key, [String fallback = '']) => x[key]?.toString() ?? fallback;
const amber = Color(0xffed8739);
const panel = Color(0xff202328);
const foxtrotVersion='1.0.20';
// One private, empty playlist stores UI preferences via the standard
// Subsonic playlist comment API. It is not a music playlist.
const layoutPlaylistName='Foxtrot · Impostazioni [sync-7e42-v1]';
const layoutCommentPrefix='Foxtrot-layout-v1:';
const layoutKeys=['homeType','favoriteKind','panels','orders','grids','columns'];
const layoutLimit=48*1024;
bool layoutEqual(dynamic a,dynamic b){
  if(a is Map&&b is Map)return a.length==b.length&&a.keys.every((k)=>b.containsKey(k)&&layoutEqual(a[k],b[k]));
  if(a is List&&b is List)return a.length==b.length&&List.generate(a.length,(i)=>layoutEqual(a[i],b[i])).every((v)=>v);
  return a==b;
}
Json copyLayout(Json data)=>obj(jsonDecode(jsonEncode(data)));
Json layoutOnly(Json data)=>{for(final k in layoutKeys)if(data.containsKey(k))k:data[k]};
// Carry only locally changed fields onto the latest server record, so a change
// to the Home tab cannot overwrite a column resized on a different device.
Json mergeLayout(Json baseline,Json local,Json remote){
  final result=copyLayout(remote);
  for(final key in {...baseline.keys,...local.keys}){
    if(layoutEqual(baseline[key],local[key])&&baseline.containsKey(key)==local.containsKey(key))continue;
    if(!local.containsKey(key)){result.remove(key);continue;}
    final old=baseline[key],next=local[key],other=remote[key];
    if(next is Map&&(old is Map||old==null)){
      result[key]=mergeLayout(obj(old),obj(next),obj(other));
    }else{result[key]=next;}
  }
  return copyLayout(result);
}
bool layoutSlot(Json p,String user)=>val(p,'name')==layoutPlaylistName&&
  val(p,'owner').toLowerCase()==user.toLowerCase()&&val(p,'songCount')=='0'&&
  // Navidrome omits the public field when false. Explicit true is never accepted.
  (p['public']==null||val(p,'public')=='false')&&val(p,'readonly')!='true'&&val(p,'id').isNotEmpty;
bool hiddenLayoutPlaylist(Json p,String user)=>layoutSlot(p,user)&&
  (val(p,'comment').startsWith(layoutCommentPrefix)||val(p,'comment').isEmpty);
String encodeLayout(Json data){
  final comment=layoutCommentPrefix+jsonEncode(layoutOnly(data));
  if(utf8.encode(comment).length>layoutLimit)throw const FormatException('Layout too large');
  return comment;
}
Json decodeLayout(String comment){
  if(!comment.startsWith(layoutCommentPrefix)||utf8.encode(comment).length>layoutLimit)throw const FormatException('Unknown layout record');
  final data=jsonDecode(comment.substring(layoutCommentPrefix.length));
  if(data is! Map||!data.keys.every((k)=>layoutKeys.contains(k))||
    !const ['random','newest','recent'].contains(data['homeType'])||
    !['panels','orders','grids','columns'].every((k)=>data[k] is Map))throw const FormatException('Invalid layout');
  return copyLayout(obj(data));
}
class SharedLayoutStore {
  SharedLayoutStore(this.n);
  final Navi n;
  Future<Json> _readSlot(String id) async {
    final p=obj((await n.get('getPlaylist',{'id':id}))['playlist']);
    if(val(p,'id')!=id||!layoutSlot(p,n.user)||rows(p['entry']).isNotEmpty)throw StateError('Layout playlist is not private and empty');
    return p;
  }
  Future<Json?> read() async {
    final listings=await n.get('getPlaylists');
    if(listings['playlists'] is! Map)throw const FormatException('Invalid playlists response');
    final candidates=rows(obj(listings['playlists'])['playlist']).where((p)=>val(p,'name')==layoutPlaylistName&&val(p,'owner').toLowerCase()==n.user.toLowerCase()).toList();
    if(candidates.isEmpty)return null;
    if(candidates.length!=1)throw StateError('Duplicate layout playlists');
    final p=await _readSlot(val(candidates.single,'id'));
    decodeLayout(val(p,'comment')); // do not adopt unmarked or damaged records
    return p;
  }
  Future<Json> sync(Json local,Json? baseline) async {
    final remote=await read();
    if(remote!=null){
      final latest=decodeLayout(val(remote,'comment'));
      if(baseline==null)return latest; // first use on another device: server wins
      final merged=mergeLayout(baseline,local,latest);
      if(layoutEqual(merged,latest))return latest;
      // Re-read before writing. There is no compare-and-swap in Subsonic;
      // verify afterwards, and never retry a conflicting write blindly.
      final id=val(remote,'id');
      final fresh=await _readSlot(id);
      if(val(fresh,'comment')!=val(remote,'comment'))throw StateError('Concurrent layout update');
      final comment=encodeLayout(merged);
      await n.post('updatePlaylist',{'playlistId':id,'public':'false','comment':comment});
      if(val(await _readSlot(id),'comment')!=comment)throw StateError('Layout write not verified');
      return merged;
    }
    final comment=encodeLayout(local);
    final created=obj((await n.post('createPlaylist',{'name':layoutPlaylistName}))['playlist']);
    final id=val(created,'id');
    if(id.isEmpty||val(created,'name')!=layoutPlaylistName||val(created,'owner').toLowerCase()!=n.user.toLowerCase()||val(created,'songCount')!='0')throw StateError('Layout playlist creation not verified');
    // Set privacy before storing preferences in the comment.
    await n.post('updatePlaylist',{'playlistId':id,'public':'false'});
    await _readSlot(id);
    await n.post('updatePlaylist',{'playlistId':id,'public':'false','comment':comment});
    if(val(await _readSlot(id),'comment')!=comment)throw StateError('Layout creation not verified');
    return local;
  }
}


String savedHomeType(dynamic value)=>const ['random','newest','recent'].contains(value)?value as String:'random';
List<String> webStreamFormats(Json song){
  final suffix=val(song,'suffix').toLowerCase();
  final codec=val(song,'codec',val(song,'audioCodec')).toLowerCase();
  if(codec.contains('alac')||suffix=='alac'||(suffix=='m4a'&&!codec.contains('aac'))){
    return const ['flac','mp3','raw'];
  }
  return const ['raw','flac','mp3'];
}
Map<String,dynamic> webStreamParameters(String id,String format,{int offsetSeconds=0})=>{'id':id,'c':'Foxtrot-Web','format':format,
  if(format=='mp3')'maxBitRate':'320' else if(format=='raw')'maxBitRate':'0',
  if(format!='raw'&&offsetSeconds>0)'timeOffset':'$offsetSeconds'};
bool webStreamUsesOffset(Json song,String format)=>format!='raw'&&val(song,'suffix').toLowerCase()!=format;
Duration webPlaybackPosition(Duration position,Duration offset)=>position+offset;
Duration webSeekTarget(Duration requested,Duration duration){
  if(requested<Duration.zero)return Duration.zero;
  if(duration>Duration.zero&&requested>=duration)return Duration(milliseconds:max(0,duration.inMilliseconds-1000));
  return requested;
}
String webPlaybackError(Object error){
  if(error is PlayerException){
    return switch(error.code){
      1=>'caricamento interrotto (1)',
      2=>'errore di rete (2)',
      3=>'errore di decodifica (3)',
      4=>'sorgente o formato non supportato (4)',
      _=>'errore audio (${error.code})'
    };
  }
  if(error is TimeoutException)return 'tempo di caricamento scaduto';
  return 'stream non disponibile';
}

// Navidrome supports one shared queue per account. Prefer index-based
// addressing when advertised; legacy servers identify the current song by ID.
class SharedListeningQueue {
  SharedListeningQueue(this.entries,this.index,this.positionMs,this.changed,this.changedBy);
  final List<Json> entries;
  final int index,positionMs;
  final String changed,changedBy;
  static SharedListeningQueue parse(Json response,{required bool indexed}){
    final key=indexed?'playQueueByIndex':'playQueue';
    if(response[key] is! Map)throw const FormatException('Coda condivisa non disponibile.');
    final data=obj(response[key]);
    final raw=data['entry'];
    if(raw!=null&&(raw is! List||raw.any((e)=>e is! Map)))throw const FormatException('Coda condivisa non valida.');
    final entries=rows(raw);
    if(entries.any((e)=>val(e,'id').isEmpty))throw const FormatException('Coda condivisa non valida.');
    final int index;
    if(entries.isEmpty){index=-1;}
    else if(indexed){
      final i=int.tryParse(val(data,'currentIndex'));
      if(i==null||i<0||i>=entries.length)throw const FormatException('Indice coda non valido.');
      index=i;
    }else{
      final id=val(data,'current');
      final i=entries.indexWhere((e)=>val(e,'id')==id);
      if(i<0)throw const FormatException('Brano corrente non disponibile.');
      index=i;
    }
    final pos=max(0,int.tryParse(val(data,'position'))??0);
    return SharedListeningQueue(entries,index,pos,val(data,'changed'),val(data,'changedBy'));
  }
  String get content=>jsonEncode({'ids':entries.map((e)=>val(e,'id')).toList(),'index':index,'position':positionMs});
  String get revision=>jsonEncode([changed,changedBy,content]);
  Map<String,dynamic> parameters({required bool indexed}){
    if(entries.isEmpty)return {};
    final currentIndex=index.clamp(0,entries.length-1).toInt();
    return {'id':entries.map((e)=>val(e,'id')).toList(),
      if(indexed)'currentIndex':'$currentIndex' else 'current':val(entries[currentIndex],'id'),
      'position':'$positionMs'};
  }
}
// Preserve the clicked album as the first entry without changing selection.
List<T> clickedFirst<T>(T clicked,List<T> selected){
  if(!selected.contains(clicked))return [clicked];
  return [clicked,...selected.where((x)=>!identical(x,clicked)&&x!=clicked)];
}
Map<String,double> responsiveWidths(Map<String,double> preferred,Map<String,double> floors,double available){
  final base=preferred.values.fold<double>(0,(a,b)=>a+b);
  final minimum=floors.values.fold<double>(0,(a,b)=>a+b);
  if(base<=available)return Map.of(preferred);
  final factor=base>minimum?((available-minimum)/(base-minimum)).clamp(0.0,1.0).toDouble():0.0;
  return {for(final key in preferred.keys)key:floors[key]!+(max(floors[key]!,preferred[key]!)-floors[key]!)*factor};
}
// Keep entry identity: duplicate song IDs are separate queue entries.
T? queueSuccessor<T>(List<T> entries,int start,Set<T> removed,{required bool repeat}){
  final begin=start.clamp(0,entries.length).toInt();
  for(final entry in entries.skip(begin)){if(!removed.contains(entry))return entry;}
  if(repeat){for(final entry in entries.take(begin)){if(!removed.contains(entry))return entry;}}
  return null;
}

// Subsonic playlist updates address entries by zero-based index.
List<String> playlistRemovalIndices(List<String> ids,Set<String> targets)=>[
  for(var i=0;i<ids.length;i++)if(targets.contains(ids[i]))'$i'
];
bool samePlaylistIds(List<String> a,List<String> b){
  if(a.length!=b.length)return false;
  for(var i=0;i<a.length;i++){if(a[i]!=b[i])return false;}
  return true;
}

// Set only in official release builds, e.g. --dart-define=FOXTROT_RELEASE_REPO=owner/repository.
const releaseRepository=String.fromEnvironment('FOXTROT_RELEASE_REPO',defaultValue:'AntorsLAB/Foxtrot');
const donationEmail=String.fromEnvironment('FOXTROT_DONATION_EMAIL');
final donateUrl=Uri.https('www.paypal.com','/cgi-bin/webscr',{
  'cmd':'_donations','business':donationEmail,'item_name':'Sostieni Foxtrot – AntorsLAB','currency_code':'EUR'
});
// Compare numeric stable versions, never accept a downgrade or prerelease.
List<int>? releaseVersion(String tag){
  final m=RegExp(r'^v?([0-9]{1,6})\.([0-9]{1,6})\.([0-9]{1,6})$').firstMatch(tag);
  return m==null?null:[for(var i=1;i<=3;i++)int.parse(m.group(i)!)];
}
bool newerRelease(String tag){
  final remote=releaseVersion(tag),local=releaseVersion(foxtrotVersion);
  if(remote==null||local==null)return false;
  for(var i=0;i<3;i++){if(remote[i]!=local[i])return remote[i]>local[i];}
  return false;
}
bool get releaseConfigured=>RegExp(r'^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}$').hasMatch(releaseRepository)&&!releaseRepository.endsWith('/.')&&!releaseRepository.endsWith('/..');
String? get releaseSuffix=>kIsWeb?'-Web-site.zip':switch(defaultTargetPlatform){
  TargetPlatform.macOS=>'-macOS.dmg',
  TargetPlatform.windows=>'-Windows-x64-Setup.exe',
  _=>null
};
String get platformLabel=>kIsWeb?'Web':switch(defaultTargetPlatform){
  TargetPlatform.macOS=>'macOS',
  TargetPlatform.windows=>'Windows',
  TargetPlatform.linux=>'Linux',
  TargetPlatform.iOS=>'iOS',
  TargetPlatform.android=>'Android',
  TargetPlatform.fuchsia=>'Fuchsia'
};

class ArtworkError implements Exception {
  const ArtworkError(this.message,{this.unauthorized=false});
  final String message;
  final bool unauthorized;
}

class Navi {
  Navi(this.base, this.user, String password) {
    final random = Random.secure();
    salt = List.generate(24, (_) => random.nextInt(16).toRadixString(16)).join();
    token = md5.convert(utf8.encode(password + salt)).toString();
    // Use the active login only for explicitly requested artwork updates.
    // No additional storage or Keychain access is needed.
    if(!kIsWeb)_artworkPassword=password;
  }
  final Uri base;
  final String user;
  late final String salt, token;
  Uri url(String endpoint, [Map<String,dynamic> params = const {}]) => base.replace(
    path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}/rest/$endpoint.view',
    queryParameters: {'u':user,'t':token,'s':salt,'v':'1.16.1','c':'Foxtrot','f':'json',...params});
  Future<Json> get(String endpoint, [Map<String,dynamic> params = const {}]) async {
    return parse(await http.get(url(endpoint,params)).timeout(const Duration(seconds:20)));
  }
  Future<Json> post(String endpoint,Map<String,dynamic> params,{String? clientName}) async {
    final body=Uri(queryParameters:params).query;
    return parse(await http.post(url(endpoint,clientName==null?const {}:{'c':clientName}),headers:{'Content-Type':'application/x-www-form-urlencoded'},body:body).timeout(const Duration(seconds:30)));
  }
  String? _nativeToken,_artworkPassword;
  void closeArtworkSession(){_nativeToken=null;_artworkPassword=null;}
  Uri nativeUrl(List<String> segments)=>base.replace(pathSegments:[
    ...base.pathSegments.where((x)=>x.isNotEmpty),...segments
  ]);
  Future<http.Response> sendNative(http.BaseRequest request,{bool authenticated=true}) async {
    if(authenticated){
      if(_nativeToken==null)throw const ArtworkError('Accedi nuovamente per modificare le immagini.');
      request.headers['X-ND-Authorization']='Bearer $_nativeToken';
    }
    request.followRedirects=false;
    final client=http.Client();
    try{
      final response=await client.send(request).then(http.Response.fromStream).timeout(const Duration(seconds:60));
      if(response.statusCode==401){
        _nativeToken=null;
        throw ArtworkError(authenticated?'Sessione scaduta.':'Credenziali Navidrome non accettate.',unauthorized:authenticated);
      }
      if(response.statusCode!=200){
        throw ArtworkError(switch(response.statusCode){
          403=>'Il server non autorizza la modifica delle immagini. Verifica i permessi e EnableArtworkUpload.',
          404=>'Funzione non disponibile sul server, oppure elemento non trovato.',
          400 || 413 || 415=>'Immagine rifiutata dal server. Verifica formato e dimensione.',
          >= 300 && < 400=>'Reindirizzamento non seguito. Usa l’indirizzo diretto del server.',
          _=>'Navidrome ha risposto con errore HTTP ${response.statusCode}. Aggiorna prima di riprovare.'
        });
      }
      final refreshed=response.headers['x-nd-authorization'];
      if(authenticated&&_artworkPassword!=null&&refreshed!=null&&refreshed.isNotEmpty){
        _nativeToken=refreshed.startsWith('Bearer ')?refreshed.substring(7):refreshed;
      }
      return response;
    }on ArtworkError{rethrow;}
    catch(_){throw const ArtworkError('Connessione non riuscita o risposta incerta. Aggiorna la libreria prima di riprovare.');}
    finally{client.close();}
  }
  Future<void> _ensureArtworkSession() async {
    if(_nativeToken!=null)return;
    final password=_artworkPassword;
    if(password==null||password.isEmpty)throw const ArtworkError('Accedi nuovamente per modificare le immagini.');
    final request=http.Request('POST',nativeUrl(['auth','login']))
      ..headers['Content-Type']='application/json'
      ..body=jsonEncode({'username':user,'password':password});
    final response=await sendNative(request,authenticated:false);
    final data=obj(jsonDecode(response.body));
    final jwt=val(data,'token');
    if(jwt.isEmpty||val(data,'username').toLowerCase()!=user.toLowerCase()){
      throw const ArtworkError('Risposta di accesso non riconosciuta.');
    }
    if(_artworkPassword==null)throw const ArtworkError('Sessione chiusa.');
    _nativeToken=jwt;
  }
  Future<void> updateArtwork(String kind,String id,{Uint8List? bytes,String extension='jpg'}) async {
    if(!['artist','playlist'].contains(kind)||id.isEmpty)throw const ArtworkError('Elemento non valido.');
    final uri=nativeUrl(['api',kind,id,'image']);
    http.BaseRequest request(){
      if(bytes==null)return http.Request('DELETE',uri);
      return http.MultipartRequest('POST',uri)
        ..files.add(http.MultipartFile.fromBytes('image',bytes,filename:'artwork.$extension'));
    }
    await _ensureArtworkSession();
    http.Response response;
    try{
      response=await sendNative(request());
    }on ArtworkError catch(e){
      if(!e.unauthorized)rethrow;
      // Retry once only for a definite authentication rejection, never
      // after a timeout or unknown outcome.
      await _ensureArtworkSession();
      response=await sendNative(request());
    }
    if(val(obj(jsonDecode(response.body)),'status')!='ok'){
      throw const ArtworkError('Risposta inattesa. Aggiorna la libreria per verificare la modifica.');
    }
  }
  Json parse(http.Response r) {
    if(r.statusCode != 200) throw Exception('Errore HTTP ${r.statusCode}');
    final j = obj(obj(jsonDecode(r.body))['subsonic-response']);
    if(j['status'] != 'ok') throw Exception(val(obj(j['error']),'message','Errore Navidrome'));
    return j;
  }
}


class FoxMark extends StatelessWidget {
  final double size;
  const FoxMark({super.key, this.size = 82});
  @override Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size), painter: const _FoxPainter());
}
class _FoxPainter extends CustomPainter {
  const _FoxPainter();
  @override void paint(Canvas canvas, Size size) {
    canvas.save();
    final scale = min(size.width, size.height) / 100;
    canvas.translate((size.width - 100 * scale) / 2,
        (size.height - 100 * scale) / 2);
    canvas.scale(scale);
    void shape(List<Offset> points, Color color) {
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (final p in points.skip(1)) { path.lineTo(p.dx, p.dy); }
      path.close();
      canvas.drawPath(path, Paint()..color = color);
    }
    shape(const [Offset(12,12),Offset(42,30),Offset(50,22),Offset(58,30),Offset(88,12),Offset(81,58),Offset(50,90),Offset(19,58)], const Color(0xffed8739));
    shape(const [Offset(19,48),Offset(50,64),Offset(81,48),Offset(70,70),Offset(50,90),Offset(30,70)], const Color(0xfff3ded0));
    shape(const [Offset(25,38),Offset(42,48),Offset(31,50)], const Color(0xff14171c));
    shape(const [Offset(75,38),Offset(58,48),Offset(69,50)], const Color(0xff14171c));
    shape(const [Offset(42,69),Offset(58,69),Offset(50,78)], const Color(0xff14171c));
    canvas.restore();
  }
  @override bool shouldRepaint(covariant _FoxPainter oldDelegate) => false;
}

// Never show raw request URLs or server responses containing authentication.
String safeError(Object e) {
  final message = e.toString().toLowerCase();
  if (e is TimeoutException) return 'Il server non risponde. Verifica indirizzo, porta e connessione.';
  if (message.contains('no route to host') || message.contains('network is unreachable')) {
    return 'NAS non raggiungibile. Verifica indirizzo, porta e permesso Rete locale di macOS.';
  }
  if (message.contains('connection refused')) return 'Connessione rifiutata. Verifica la porta di Navidrome.';
  if (message.contains('certificate') || message.contains('handshake')) return 'Certificato HTTPS non valido o non attendibile.';
  if (message.contains('incorrect') || message.contains('wrong password') || message.contains('unauthorized') || message.contains('authentication')) return 'Autenticazione non riuscita. Controlla utente e password.';
  if (message.contains('errore http 404') || e is FormatException) return 'L’indirizzo non sembra essere quello di Navidrome. Controlla URL e porta.';
  final status = RegExp(r'errore http (\d{3})').firstMatch(message);
  if (status != null) return 'Il server ha risposto con errore HTTP ${status.group(1)}.';
  return 'Operazione non riuscita. Verifica il server Navidrome e riprova.';
}

class SavedLogin {
  static const channel=MethodChannel('antorslab.foxtrot/keychain');
  static bool get supported=>!kIsWeb&&defaultTargetPlatform==TargetPlatform.macOS;
  static Future<Json> read() async {
    if(!supported)return {};
    final data=await channel.invokeMethod<String>('read');
    return data==null?{}:obj(jsonDecode(data));
  }
  static Future<void> save(Json value) async {
    if(supported)await channel.invokeMethod<void>('save',jsonEncode(value));
  }
  static Future<void> forget() async {
    if(supported)await channel.invokeMethod<void>('forget');
  }
}

const _miB=1024*1024;
int _normalCacheMiB=80;
String _memoryPressure='normal';
void _applyImageBudget(){
  final budget=switch(_memoryPressure){
    'critical'=>min(_normalCacheMiB,24),
    'warning'=>min(_normalCacheMiB,64),
    _=>_normalCacheMiB
  };
  final cache=PaintingBinding.instance.imageCache;
  cache.maximumSize=budget*4;
  cache.maximumSizeBytes=budget*_miB;
  if(_memoryPressure=='critical')cache.clear();
}
Future<void> _configureMacCache() async {
  if(kIsWeb||defaultTargetPlatform!=TargetPlatform.macOS)return;
  SavedLogin.channel.setMethodCallHandler((call) async {
    if(call.method=='memoryPressure'){
      _memoryPressure=call.arguments?.toString()??'normal';
      _applyImageBudget();
    }
  });
  try{
    final bytes=await SavedLogin.channel.invokeMethod<int>('physicalMemory');
    if(bytes!=null&&bytes>0){
      // Up to 1% of physical RAM, with conservative bounds.
      _normalCacheMiB=(bytes~/100~/_miB).clamp(48,256).toInt();
      _applyImageBudget();
    }
  }catch(_){/* Safe fallback if the native channel is unavailable. */}
}
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  _applyImageBudget();
  if(kIsWeb)unawaited(BrowserContextMenu.disableContextMenu());
  runApp(const Foxtrot());
  unawaited(_configureMacCache());
}
class Foxtrot extends StatelessWidget {
  const Foxtrot({super.key});
  @override Widget build(BuildContext context) => MaterialApp(
    title:'Foxtrot – Simple Navidrome Player', debugShowCheckedModeBanner:false,
    theme:ThemeData.dark(useMaterial3:true).copyWith(
      scaffoldBackgroundColor:const Color(0xff15171b),
      colorScheme:ColorScheme.fromSeed(seedColor:amber,brightness:Brightness.dark).copyWith(primary:const Color(0xfff29b55),onPrimary:const Color(0xff28150a)),
      inputDecorationTheme:const InputDecorationTheme(border:OutlineInputBorder()),
      cardColor:panel),
    home:const Login());
}

class Login extends StatefulWidget {
  final bool autoConnect;
  const Login({super.key,this.autoConnect=true});
  @override State<Login> createState()=>_LoginState();
}
class _LoginState extends State<Login> {
  final address=TextEditingController(), user=TextEditingController(), pass=TextEditingController();
  bool busy=false, hidden=true, remember=false, autoLogin=false, restoring=true;
  @override void initState(){super.initState();restore();}
  Future<void> restore() async {
    try{
      final saved=await SavedLogin.read();
      if(!mounted)return;
      setState((){
        address.text=kIsWeb?Uri.base.origin:val(saved,'address');user.text=val(saved,'user');pass.text=val(saved,'password');
        remember=saved.isNotEmpty;autoLogin=saved['auto']==true;restoring=false;
      });
      if(widget.autoConnect&&autoLogin&&remember&&pass.text.isNotEmpty)await connect();
    }catch(_){if(mounted)setState((){restoring=false;error='Portachiavi non disponibile. Inserisci le credenziali manualmente.';});}
  }
  Future<void> forgetLogin() async {
    try{await SavedLogin.forget();if(mounted)setState((){address.clear();user.clear();pass.clear();remember=false;autoLogin=false;error=null;});}
    catch(_){if(mounted)setState(()=>error='Impossibile rimuovere le credenziali dal Portachiavi.');}
  }
  String? error;
  Future<void> connect() async {
    if(busy||restoring)return;
    final raw=kIsWeb?Uri.base.origin:address.text.trim();
    final uri=Uri.tryParse(raw);
    if(uri==null || !['https','http'].contains(uri.scheme)||!uri.hasAuthority||uri.userInfo.isNotEmpty||uri.hasQuery||uri.hasFragment||user.text.trim().isEmpty||pass.text.isEmpty){
      setState(()=>error='Inserisci URL completo, utente e password.'); return;
    }
    setState((){busy=true;error=null;});
    try{
      final n=Navi(uri,user.text.trim(),pass.text);
      await n.get('ping');
      if(!mounted)return;
      if(SavedLogin.supported){
        try{
          if(remember){await SavedLogin.save({'address':raw,'user':user.text.trim(),'password':pass.text,'auto':autoLogin});}
          else{await SavedLogin.forget();}
        }catch(_){
          if(!mounted)return;
          await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Portachiavi'),content:const Text('Accesso riuscito, ma non è stato possibile aggiornare le credenziali salvate.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Continua'))]));
        }
      }
      if(!mounted)return;
      if(kIsWeb)TextInput.finishAutofillContext(shouldSave:true);
      pass.clear();
      Navigator.of(context).pushReplacement(MaterialPageRoute(builder:(_)=>Library(navi:n)));
    }catch(e){if(mounted)setState(()=>error='Connessione non riuscita: ${safeError(e)}');}
    finally{if(mounted)setState(()=>busy=false);}
  }
  @override void dispose(){address.dispose();user.dispose();pass.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>Scaffold(body:AutofillGroup(onDisposeAction:AutofillContextAction.cancel,child:Center(child:SingleChildScrollView(
    padding:const EdgeInsets.all(24),child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:420),
    child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const FoxMark(size:96),
      const SizedBox(height:12),const Text('F O X T R O T',textAlign:TextAlign.center,style:TextStyle(fontSize:29,fontWeight:FontWeight.w700)),
      const Text('Simple Navidrome Player',textAlign:TextAlign.center,style:TextStyle(color:amber,fontSize:15)),
      const SizedBox(height:6),const Text('AntorsLAB',textAlign:TextAlign.center,style:TextStyle(color:Colors.grey,letterSpacing:2)),
      const SizedBox(height:32),const Text('Connetti il tuo Navidrome',style:TextStyle(fontSize:18,fontWeight:FontWeight.w600)),
      const SizedBox(height:16),if(!kIsWeb)TextField(enabled:!busy&&!restoring,controller:address,keyboardType:TextInputType.url,decoration:const InputDecoration(labelText:'Indirizzo server',hintText:'https://nas.example:4533')) else if(Uri.base.scheme!='https')const Text('Connessione non cifrata: usa soltanto nella rete locale fidata.',style:TextStyle(color:Colors.orangeAccent,fontSize:12)),
      const SizedBox(height:12),TextField(enabled:!busy&&!restoring,controller:user,autofillHints:kIsWeb?const [AutofillHints.username]:null,decoration:const InputDecoration(labelText:'Utente')),
      const SizedBox(height:12),TextField(enabled:!busy&&!restoring,controller:pass,autofillHints:kIsWeb?const [AutofillHints.password]:null,obscureText:hidden,onSubmitted:(_){if(!busy)connect();},decoration:InputDecoration(labelText:'Password',suffixIcon:IconButton(onPressed:()=>setState(()=>hidden=!hidden),icon:Icon(hidden?Icons.visibility:Icons.visibility_off)))),
      if(SavedLogin.supported)...[
        CheckboxListTile(contentPadding:EdgeInsets.zero,title:const Text('Ricorda credenziali'),value:remember,onChanged:busy||restoring?null:(v)=>setState((){remember=v==true;if(!remember)autoLogin=false;})),
        if(remember)CheckboxListTile(contentPadding:EdgeInsets.zero,title:const Text('Accesso automatico'),value:autoLogin,onChanged:busy||restoring?null:(v)=>setState(()=>autoLogin=v==true)),
        if(remember)Align(alignment:Alignment.centerLeft,child:TextButton(onPressed:busy||restoring?null:forgetLogin,child:const Text('Dimentica credenziali')))
      ],
      const SizedBox(height:16),if(error!=null)Text(error!,style:const TextStyle(color:Colors.redAccent)),
      FilledButton(onPressed:busy||restoring?null:connect,child:busy||restoring?const SizedBox.square(dimension:20,child:CircularProgressIndicator(strokeWidth:2)):const Text('Connetti')),
      const SizedBox(height:12),const Text('Accedi con il tuo account Navidrome. Puoi salvare le credenziali nel gestore password del browser, non in Foxtrot. Su un PC condiviso usa una finestra in incognito, non salvare la password e disconnettiti.',style:TextStyle(fontSize:12,color:Colors.grey)),
      const SizedBox(height:20),const Text(foxtrotVersion,textAlign:TextAlign.center,style:TextStyle(color:Colors.grey,fontSize:12))
    ]))))));
}

class _HoverLink extends StatefulWidget {
  final String label;final VoidCallback action;final TextStyle? style;
  const _HoverLink({required this.label,required this.action,this.style});
  @override State<_HoverLink> createState()=>_HoverLinkState();
}
class _HoverLinkState extends State<_HoverLink>{
  bool hover=false;
  @override Widget build(BuildContext context)=>MouseRegion(cursor:SystemMouseCursors.click,onEnter:(_)=>setState(()=>hover=true),onExit:(_)=>setState(()=>hover=false),child:GestureDetector(behavior:HitTestBehavior.opaque,onTap:widget.action,child:Text(widget.label,maxLines:1,overflow:TextOverflow.ellipsis,style:(widget.style??const TextStyle()).copyWith(color:hover?amber:widget.style?.color,decoration:hover?TextDecoration.underline:TextDecoration.none))));
}
class OrderRule {
  final String key;
  final bool ascending;
  const OrderRule(this.key,[this.ascending=true]);
}
const orderFields={'artist':'Artista','album':'Album','year':'Anno','track':'Disco / traccia','title':'Titolo','duration':'Durata','genre':'Genere','playCount':'Riproduzioni','format':'Formato'};
class LibraryFrame {
  LibraryFrame({required this.section,required this.favoriteKind,required this.homeType,
    required this.artistId,required this.albumId,required this.playlistId,required this.genre,
    required this.detail,required this.artistName,required this.filter,required this.searchOpen,
    required this.scroll,required this.grid,required this.items,required this.offset,required this.more,
    required this.album,required this.artistInfo,required this.playlistInfo,required this.error,required this.reload});
  final int section,offset;
  final String favoriteKind,homeType,detail,artistName,filter;
  final String? artistId,albumId,playlistId,genre,error;
  final bool searchOpen,grid,more;
  final double scroll;
  final List<Json> items;
  final Json? album,artistInfo,playlistInfo;
  bool reload;
}
class CoverFocus extends StatefulWidget {
  final Widget child;
  final bool selected;
  final VoidCallback? play,random;
  const CoverFocus({super.key,required this.child,required this.selected,this.play,this.random});
  @override State<CoverFocus> createState()=>_CoverFocusState();
}
class _CoverFocusState extends State<CoverFocus> {
  bool hover=false;
  Widget roundButton(IconData icon,String hint,VoidCallback? action,bool primary)=>Tooltip(message:hint,child:Material(
    color:primary?amber:const Color(0xe628292d),shape:const CircleBorder(),
    child:IconButton(onPressed:action,icon:Icon(icon,color:primary?const Color(0xff17191d):amber),iconSize:24)));
  @override Widget build(BuildContext context)=>MouseRegion(cursor:SystemMouseCursors.click,onEnter:(_)=>setState(()=>hover=true),onExit:(_)=>setState(()=>hover=false),child:AnimatedScale(
    scale:hover||widget.selected?1.03:1,duration:const Duration(milliseconds:150),curve:Curves.easeOut,child:Container(
      foregroundDecoration:BoxDecoration(borderRadius:BorderRadius.circular(9),border:Border.all(color:widget.selected?amber:hover?Colors.white38:Colors.transparent,width:widget.selected?2:1)),
      child:Stack(fit:StackFit.expand,children:[
        widget.child,
        if(hover&&widget.play!=null)Center(child:Row(mainAxisSize:MainAxisSize.min,children:[
          roundButton(Icons.play_arrow,'Riproduci',widget.play,true),const SizedBox(width:8),
          roundButton(Icons.shuffle,'Casuale',widget.random,false)
        ]))
      ]))));
}
class Library extends StatefulWidget {
  final Navi navi;
  const Library({super.key,required this.navi});
  @override State<Library> createState()=>_LibraryState();
}
class _LibraryState extends State<Library> {
  Navi get n=>widget.navi;
  final player=AudioPlayer();
  static const mediaChannel=MethodChannel('antorslab.foxtrot/media');
  bool get nativeMedia=>!kIsWeb&&defaultTargetPlatform==TargetPlatform.macOS;
  bool mediaStopped=false;
  bool remoteBusy=false;
  Future<void> syncNativeMedia() async {
    if(!mounted)return;
    final song=current;
    if(kIsWeb){
      if(song==null){clearBrowserMedia();return;}
      updateBrowserMedia(val(song,'title'),val(song,'artist'),val(song,'album'),
        shownDuration.inMilliseconds/1000.0,shownPosition.inMilliseconds/1000.0,
        player.playing&&player.processingState==ProcessingState.ready&&!mediaStopped,canPrevious,canNext);
      return;
    }
    if(!nativeMedia)return;
    try{
      if(song==null){await mediaChannel.invokeMethod<void>('clear');return;}
      final state=player.processingState;
      final playing=player.playing&&state==ProcessingState.ready&&!mediaStopped;
      await mediaChannel.invokeMethod<void>('update',{
        'title':val(song,'title'),'artist':val(song,'artist'),'album':val(song,'album'),
        'duration':shownDuration.inMilliseconds/1000.0,
        'position':shownPosition.inMilliseconds/1000.0,
        'state':mediaStopped?'stopped':playing?'playing':'paused',
        'previous':canPrevious,'next':canNext,
        'seekable':shownDuration>Duration.zero
      });
    }catch(_){/* Playback still works if the OS media bridge is unavailable. */}
  }
  void disposeNativeMedia(){
    if(kIsWeb)clearBrowserMedia();
    if(!nativeMedia)return;
    mediaChannel.setMethodCallHandler(null);
    unawaited(mediaChannel.invokeMethod<void>('clear').catchError((Object _){}));
  }
  Future<void> dispatchMedia(String action,{double? value}) async {
    if(!mounted||remoteBusy||!playbackAvailable)return;
    remoteBusy=true;
    try{
      switch(action){
        case 'toggle':await togglePlayback();break;
        case 'play':
          if(!player.playing||player.processingState==ProcessingState.completed||current==null)await togglePlayback();
          break;
        case 'pause':if(player.playing)await player.pause();break;
        case 'stop':
          mediaStopped=true;
          await player.pause();
          if(current!=null)await seekTo(Duration.zero);
          mediaStopped=true;
          break;
        case 'next':
          if(canNext)await playAt(nextQueueIndex);
          break;
        case 'previous':if(canPrevious)await playAt(currentIndex-1);break;
        case 'forward':case 'rewind':case 'seek':
          final duration=shownDuration;
          if(current==null||duration<=Duration.zero)break;
          final seconds=value!=null&&value.isFinite?value.abs():15.0;
          final target=action=='seek'?seconds*1000:shownPosition.inMilliseconds+(action=='forward'?seconds:-seconds)*1000;
          await seekTo(Duration(milliseconds:target.round().clamp(0,duration.inMilliseconds).toInt()));
          break;
      }
    }catch(e){notice(safeError(e));}
    finally{remoteBusy=false;if(mounted)unawaited(syncNativeMedia());}
  }
  // The server is the sole source of persisted playback state.
  late final String sharedClient='Foxtrot-$platformLabel-${n.salt.substring(0,10)}';
  bool sessionReady=false,sharedIndexed=false,sharedOwner=false,sharedClaim=false;
  bool sharedApiKnown=false,sharedConflict=false,sharedHandoff=false;
  String sharedStatus='Connessione alla coda condivisa…';
  String? sharedRevision,sharedLastContent;
  Future<void>? sharedJob;
  Duration? pendingPosition;
  Duration streamOffset=Duration.zero;
  bool transcodeOffset=false;
  bool pendingCompleted=false;
  Timer? sessionTimer;
  AppLifecycleListener? sessionLifecycle;
  Duration get shownPosition=>current==null?Duration.zero:pendingPosition??webPlaybackPosition(player.position,streamOffset);
  Duration get shownDuration{
    if(current==null)return Duration.zero;
    final original=Duration(seconds:max(0,int.tryParse(val(current!,'duration'))??0));
    if(original>Duration.zero&&(pendingPosition!=null||webStreamFormat!='raw'))return original;
    return player.duration==null?original:player.duration!+streamOffset;
  }
  void setSharedStatus(String value){
    if(!mounted||sharedStatus==value)return;
    setState(()=>sharedStatus=value);
  }
  Future<SharedListeningQueue> readSharedQueue() async {
    if(!sharedApiKnown){
      try{
        final extensions=await n.get('getOpenSubsonicExtensions');
        final list=rows(extensions['openSubsonicExtensions']);
        sharedIndexed=list.any((e)=>val(e,'name')=='indexBasedQueue');
        transcodeOffset=list.any((e)=>val(e,'name')=='transcodeOffset');
      }catch(_){sharedIndexed=false;}
    }
    final data=await n.get(sharedIndexed?'getPlayQueueByIndex':'getPlayQueue',{'c':sharedClient});
    final result=SharedListeningQueue.parse(data,indexed:sharedIndexed);
    sharedApiKnown=true;
    return result;
  }
  SharedListeningQueue localSharedQueue(){
    // A removed/standalone track must not be reinserted into the queue.
    // The standard server API can only checkpoint a song that belongs to it.
    final index=queue.isEmpty?-1:currentFromQueue?currentIndex:
      detachedNext!=null&&queue.contains(detachedNext)?queue.indexOf(detachedNext!):0;
    final position=currentFromQueue?max(0,shownPosition.inMilliseconds):0;
    return SharedListeningQueue(List<Json>.of(queue),index,position,'',sharedClient);
  }
  Future<void> applySharedQueue(SharedListeningQueue remote) async {
    if(!mounted)return;
    switching=true;
    try{
      await player.stop();
      if(!mounted)return;
      final restored=remote.entries.map(copyTrack).toList();
      final song=remote.index>=0?restored[remote.index]:null;
      final duration=(int.tryParse(val(song??{},'duration'))??0)*1000;
      final position=duration>0?min(duration,remote.positionMs):remote.positionMs;
      setState((){
        queue=restored;queueSelected.clear();queueAnchor=null;
        currentIndex=remote.index;current=song;webStreamFormat=null;streamOffset=Duration.zero;detachedNext=null;replacementPending=false;
        pendingPosition=song==null?null:Duration(milliseconds:position);
        pendingCompleted=duration>0&&position>=duration;
        dragPosition=null;mediaStopped=false;
        // The API doesn't store scrobble flags. Avoid counting a handoff
        // again if its saved position already exceeds the usual threshold.
        historyMs=0;historyStartedAt=0;nowPlayingAnnounced=false;
        historySent=position>=(duration>0?min(240000,max(1000,duration~/2)):240000);
        lastPositionMs=position;
        for(final track in restored){stars[val(track,'id')]=val(track,'starred').isNotEmpty;}
      });
      if(song!=null)unawaited(updateCoverTint(song));
      else if(mounted)setState(()=>coverTint=const Color(0xff292424));
      sharedRevision=remote.revision;sharedLastContent=remote.content;sharedConflict=false;
    }finally{
      switching=false;
      if(mounted){setState((){});unawaited(syncNativeMedia());}
    }
  }
  Future<void> runSharedSync() async {
    try{
      final remote=await readSharedQueue();
      if(!mounted)return;
      final changed=sharedRevision!=null&&remote.revision!=sharedRevision;
      final foreign=remote.changedBy!=sharedClient;
      // A newer remote checkpoint always wins over a stale automatic writer.
      // No CAS/locking endpoint exists: verify ownership after each write too.
      if(sharedHandoff&&!switching&&!mutating){
        // Explicit Play on another device takes over the latest checkpoint,
        // even if the previous player advanced since our last poll.
        sharedHandoff=false;
        if(changed||sharedConflict||sharedRevision==null)await applySharedQueue(remote);
        sharedClaim=true;
      }else if((changed&&foreign)||sharedConflict){
        final wasPlaying=player.playing;
        sharedOwner=false;sharedClaim=false;sharedConflict=true;
        if(!switching&&!mutating){
          await applySharedQueue(remote);
          if(wasPlaying&&mounted)notice('Sessione condivisa aggiornata da un altro dispositivo. Riproduzione in pausa.');
        }
        setSharedStatus('Sessione condivisa · Navidrome');
        return;
      }
      if(sharedRevision==null){
        // No trusted baseline yet. Never overwrite an existing remote queue.
        sharedOwner=false;sharedClaim=false;
        if(!switching&&!mutating)await applySharedQueue(remote);
        else{sharedConflict=true;}
        setSharedStatus('Sessione condivisa · Navidrome');
        return;
      }
      if(!sharedOwner&&!sharedClaim){
        if(changed&&!switching&&!mutating)await applySharedQueue(remote);
        setSharedStatus('Sessione condivisa · Navidrome');
        return;
      }
      if(switching)return;
      final snapshot=localSharedQueue();
      if(!sharedIndexed&&snapshot.index>=0){
        final id=val(snapshot.entries[snapshot.index],'id');
        if(snapshot.entries.indexWhere((e)=>val(e,'id')==id)!=snapshot.index){
          // Legacy API cannot encode which duplicate is currently playing.
          setSharedStatus('Coda condivisa: il server non distingue brani duplicati.');
          sharedClaim=false;sharedOwner=false;return;
        }
      }
      if(!sharedClaim&&snapshot.content==sharedLastContent){setSharedStatus('Sessione condivisa · Navidrome');return;}
      if(snapshot.entries.any((e)=>val(e,'id').isEmpty))throw const FormatException('ID mancanti nella coda.');
      await n.post(sharedIndexed?'savePlayQueueByIndex':'savePlayQueue',snapshot.parameters(indexed:sharedIndexed),clientName:sharedClient);
      final verified=await readSharedQueue();
      if(!mounted)return;
      if(verified.content!=snapshot.content||(snapshot.entries.isNotEmpty&&verified.changedBy!=sharedClient)){
        sharedOwner=false;sharedClaim=false;sharedConflict=true;
        setSharedStatus('Sessione condivisa: aggiornamento concorrente.');
        return;
      }
      sharedRevision=verified.revision;sharedLastContent=verified.content;
      sharedOwner=snapshot.entries.isNotEmpty;sharedClaim=false;
      setSharedStatus('Sessione condivisa · Navidrome');
    }catch(_){
      // Keep local playback running during transient network failure.
      // Every subsequent write still checks the remote revision first.
      sharedHandoff=false;
      setSharedStatus('Coda condivisa non sincronizzata · verifica Navidrome');
    }
  }
  Future<void> saveListeningSession({bool claim=false}){
    if(claim)sharedClaim=true;
    if(!sessionReady||!mounted)return Future<void>.value();
    final running=sharedJob;
    if(running!=null)return running;
    final job=runSharedSync().whenComplete((){sharedJob=null;});
    sharedJob=job;
    return job;
  }
  Future<void> restoreListeningSession() async {
    switching=true;
    try{
      final remote=await readSharedQueue();
      if(!mounted)return;
      await applySharedQueue(remote);
      setSharedStatus('Sessione condivisa · Navidrome');
    }catch(_){
      setSharedStatus('Coda condivisa non disponibile · verifica Navidrome');
    }finally{
      if(mounted)setState((){sessionReady=true;switching=false;});
    }
  }
  void startSessionCheckpoints(){
    sessionLifecycle=AppLifecycleListener(
      onStateChange:(state){if(state!=ui.AppLifecycleState.resumed&&sharedOwner)unawaited(saveListeningSession());},
      onExitRequested:() async {
        try{await preferenceWrites.timeout(const Duration(seconds:3));}catch(_){}
        try{
          if(sharedOwner||sharedClaim){
            await saveListeningSession().timeout(const Duration(seconds:3));
            if(sharedOwner)await saveListeningSession().timeout(const Duration(seconds:3));
          }
        }catch(_){}
        return ui.AppExitResponse.exit;
      });
    sessionTimer=Timer.periodic(const Duration(seconds:5),(_){
      if(mounted&&!switching&&!mutating){unawaited(saveListeningSession());unawaited(syncNativeMedia());}
    });
    unawaited(restoreListeningSession());
  }
  late final Stream<Duration> uiPosition=player.positionStream.distinct((a,b)=>a.inMilliseconds~/150==b.inMilliseconds~/150);
  final search=TextEditingController();
  final focus=FocusNode();
  final rowsFocus=FocusNode(debugLabel:'Libreria');
  final queueFocus=FocusNode(debugLabel:'Coda');
  StreamSubscription<Duration>? historySubscription;
  int historyMs=0,lastPositionMs=0;
  bool historySent=false,nowPlayingAnnounced=false;
  int historyStartedAt=0,seekingCount=0;
  Future<void> announcementWrites=Future<void>.value();
  bool queueOpen=false;
  bool preferredQueueOpen=false;
  bool replacementPending=false;
  Json? detachedNext;
  final Object queueSelectionRegion=Object();
  final List<LibraryFrame> navigationHistory=[];
  final Set<Json> queueSelected=Set<Json>.identity();
  Json? queueAnchor;
  String homeType='random';
  bool preferencesReady=false;
  final Map<String,int> ratings={};
  final Set<String> ratingBusy={};
  late final StreamSubscription<PlayerState> playback;
  StreamSubscription<PlaybackEvent>? errors;
  int section=0, generation=0, offset=0, currentIndex=-1;
  bool loading=false, more=false, loadingMore=false, switching=false, mutating=false;
  bool searchOpen=true, shuffle=false, repeat=false;
  bool checkingUpdates=false;
  Uri? availableRelease;
  String? availableVersion;
  Future<void> checkUpdates({bool manual=false}) async {
    if(checkingUpdates||!mounted)return;
    if(!releaseConfigured||releaseSuffix==null){
      if(manual)notice(kIsWeb?'La versione Web viene aggiornata sul NAS.':'Canale degli aggiornamenti non ancora configurato.');
      return;
    }
    checkingUpdates=true;
    final client=http.Client();
    try{
      final endpoint=Uri.https('api.github.com','/repos/$releaseRepository/releases/latest');
      final req=http.Request('GET',endpoint)..followRedirects=false;
      req.headers['Accept']='application/vnd.github+json';
      final response=await client.send(req).timeout(const Duration(seconds:10));
      if(response.statusCode!=200)throw StateError('Release non disponibile');
      final data=await response.stream.timeout(const Duration(seconds:10)).fold<List<int>>([], (bytes,chunk){
        if(bytes.length+chunk.length>1024*1024)throw StateError('Risposta troppo grande');
        return bytes..addAll(chunk);
      });
      final release=obj(jsonDecode(utf8.decode(data)));
      final tag=val(release,'tag_name');
      if(!newerRelease(tag)||release['draft']!=false||release['prerelease']!=false){
        if(manual)notice('Foxtrot è aggiornato.');
        return;
      }
      final version=releaseVersion(tag)!.join('.');
      final filename='Foxtrot-$version${releaseSuffix!}';
      if(!rows(release['assets']).any((a)=>val(a,'name')==filename&&a['state']=='uploaded')){
        if(manual)notice('La nuova versione non è ancora disponibile per $platformLabel.');
        return;
      }
      // Never use an arbitrary URL supplied by the response; open only the expected official release page.
      final url=Uri.https('github.com','/$releaseRepository/releases/tag/$tag');
      if(!mounted)return;
      setState((){availableRelease=url;availableVersion=version;});
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Foxtrot $version disponibile'),action:SnackBarAction(label:'Apri release',onPressed:()=>unawaited(openExternal(url)))));
    }catch(_){if(manual)notice('Impossibile controllare gli aggiornamenti. Riprova più tardi.');}
    finally{client.close();checkingUpdates=false;}
  }
  Future<void> openExternal(Uri url) async {
    try{if(await launchUrl(url,mode:LaunchMode.externalApplication))return;}catch(_){}
    try{await Clipboard.setData(ClipboardData(text:url.toString()));notice('Collegamento copiato. Aprilo nel browser.');}
    catch(_){notice('Impossibile aprire il collegamento.');}
  }

  int? anchor;
  String favoriteKind='song';
  final Map<String,List<OrderRule>> savedOrders={};
  final Map<String,bool> savedGrid={};
  final Map<String,Map<String,double>> columnSizes={};
  double sidebarWidth=198,queueWidth=340,previewFraction=.46;
  final previewScroll=ScrollController();
  final previewFocus=FocusNode();
  final Map<String,Json> previewAlbums={};
  final Map<String,List<Json>> previewBatches={};
  final Map<String,String> previewFailures={};
  List<Json> previewSongs=[];
  final Set<Json> previewSelected=Set<Json>.identity();
  Json? previewAnchor;
  int previewGeneration=0;
  // The checkboxes paint before any new getAlbum requests are launched.
  bool previewPumpScheduled=false;
  final Set<String> previewInFlight={};
  final Map<String,List<Json>> _previewSortedBatches={};
  static const int previewRequestLimit=3;
  bool get previewAvailable=>itemKind=='album'&&gridMode;
  bool get previewLoading=>previewAlbums.keys.any((id)=>!previewBatches.containsKey(id)&&!previewFailures.containsKey(id));
  List<OrderRule> get previewRules=>savedOrders['albumDetail']??const [OrderRule('track')];
  List<Json>? _previewSorted;
  String _previewSortKey='';
  List<Json> get previewVisible{
    final rules=previewRules;
    final key=jsonEncode([for(final r in rules)[r.key,r.ascending]]);
    if(_previewSorted!=null&&_previewSortKey==key)return _previewSorted!;
    if(_previewSortKey!=key)_previewSortedBatches.clear();
    final result=<Json>[];
    for(final id in previewAlbums.keys){
      final batch=previewBatches[id];
      if(batch==null)continue;
      final group=_previewSortedBatches.putIfAbsent(id,(){
        final copy=List<Json>.of(batch);
        sortTracks(copy,rules:rules);
        return copy;
      });
      result.addAll(group);
    }
    _previewSortKey=key;
    _previewSorted=List<Json>.unmodifiable(result);
    return _previewSorted!;
  }
  void rebuildPreviewSongs({bool prune=false}){
    _previewSorted=null;
    previewSongs=[for(final id in previewAlbums.keys)...?previewBatches[id]];
    if(prune&&(previewSelected.isNotEmpty||previewAnchor!=null)){
      final retained=Set<Json>.identity()..addAll(previewSongs);
      previewSelected.removeWhere((x)=>!retained.contains(x));
      if(previewAnchor!=null&&!retained.contains(previewAnchor))previewAnchor=null;
    }
  }
  void resetPreview(){
    previewGeneration++;previewAlbums.clear();previewBatches.clear();previewFailures.clear();
    previewSongs=[];_previewSorted=null;_previewSortedBatches.clear();previewSelected.clear();previewAnchor=null;
  }
  void closePreview()=>endSelection();
  void tapCover(Json x,List<Json> list){
    if(mutating)return;
    if(itemKind=='album'||itemKind=='artist'||itemKind=='genre'||itemKind=='playlist'){openItem(x);}else{selectRow(x,list);}
  }
  void syncPreviewSelection(){
    if(!previewAvailable||!mounted)return;
    final next=<String,Json>{};
    for(final i in selected){
      if(i<0||i>=items.length)continue;
      final x=items[i],id=val(items[i],'id');
      if(id.isNotEmpty)next[id]=x;
    }
    if(next.isEmpty){
      if(previewAlbums.isNotEmpty)setState(resetPreview);
      return;
    }
    if(next.length==previewAlbums.length&&next.keys.every(previewAlbums.containsKey))return;
    if(previewAlbums.isEmpty&&previewScroll.hasClients)previewScroll.jumpTo(0);
    setState((){
      final hadLoadedRemoval=previewBatches.keys.any((id)=>!next.containsKey(id));
      previewBatches.removeWhere((id,_)=>!next.containsKey(id));
      _previewSortedBatches.removeWhere((id,_)=>!next.containsKey(id));
      previewFailures.removeWhere((id,_)=>!next.containsKey(id));
      previewAlbums.removeWhere((id,_)=>!next.containsKey(id));
      for(final e in next.entries){previewAlbums.putIfAbsent(e.key,()=>e.value);}
      if(hadLoadedRemoval)rebuildPreviewSongs(prune:true);
    });
    schedulePreviewLoads();
  }
  void schedulePreviewLoads(){
    if(!mounted||previewPumpScheduled||!previewAvailable||!previewLoading)return;
    previewPumpScheduled=true;
    WidgetsBinding.instance.addPostFrameCallback((_){
      previewPumpScheduled=false;
      if(mounted)pumpPreviewLoads();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }
  void pumpPreviewLoads(){
    if(!mounted||!previewAvailable)return;
    final g=previewGeneration;
    for(final id in previewAlbums.keys){
      if(previewInFlight.length>=previewRequestLimit)break;
      if(previewBatches.containsKey(id)||previewFailures.containsKey(id))continue;
      final request='$g:$id';
      if(!previewInFlight.add(request))continue;
      unawaited(loadPreviewAlbum(id,g,request));
    }
  }
  Future<void> loadPreviewAlbum(String id,int g,String request) async {
    try{
      final data=obj((await n.get('getAlbum',{'id':id}))['album']);
      if(!mounted||g!=previewGeneration||!previewAlbums.containsKey(id))return;
      if(val(data,'id')!=id)throw StateError('Album non disponibile');
      final songs=rows(data['song']);
      for(final song in songs){
        if(val(song,'album').isEmpty)song['album']=itemName(previewAlbums[id]!);
        if(val(song,'albumId').isEmpty)song['albumId']=id;
      }
      setState((){
        previewAlbums[id]=data;
        previewBatches[id]=songs;
        _previewSortedBatches.remove(id);
        for(final song in songs){
          if(!starBusy.contains('song:${val(song,'id')}'))stars[val(song,'id')]=val(song,'starred').isNotEmpty;
          if(!ratingBusy.contains(val(song,'id')))ratings[val(song,'id')]=int.tryParse(val(song,'userRating'))??0;
        }
        rebuildPreviewSongs();
      });
    }catch(e){
      if(mounted&&g==previewGeneration&&previewAlbums.containsKey(id))setState(()=>previewFailures[id]=safeError(e));
    }finally{
      previewInFlight.remove(request);
      schedulePreviewLoads();
    }
  }
  void previewSelect(Json song,List<Json> list,{bool force=false}){
    if(mutating||!previewSongs.contains(song))return;
    previewFocus.requestFocus();
    setState((){
      final from=previewAnchor==null?-1:list.indexOf(previewAnchor!),to=list.indexOf(song);
      if(!force&&HardwareKeyboard.instance.isShiftPressed&&from>=0&&to>=0){previewSelected.addAll(list.getRange(min(from,to),max(from,to)+1));}
      else{if(force){previewSelected.add(song);}else if(!previewSelected.add(song)){previewSelected.remove(song);}previewAnchor=song;}
    });
  }
  void previewSelectAll(List<Json> list,bool enabled){
    previewFocus.requestFocus();
    setState((){if(enabled){previewSelected.addAll(list);}else{previewSelected.removeAll(list);}previewAnchor=list.isEmpty?null:list.first;});
  }
  void clearPreviewSelection()=>setState((){previewSelected.clear();previewAnchor=null;});
  KeyEventResult handlePreviewKeys(FocusNode node,KeyEvent event){
    if(event is! KeyDownEvent||mutating)return KeyEventResult.ignored;
    if(event.logicalKey==LogicalKeyboardKey.keyA&&(HardwareKeyboard.instance.isMetaPressed||HardwareKeyboard.instance.isControlPressed)){
      previewSelectAll(previewVisible,true);return KeyEventResult.handled;
    }
    if(event.logicalKey==LogicalKeyboardKey.escape){if(previewSelected.isNotEmpty){clearPreviewSelection();}else{closePreview();}return KeyEventResult.handled;}
    return KeyEventResult.ignored;
  }
  void clearSelections()=>setState((){selecting=false;selected.clear();anchor=null;resetPreview();});

  double? dragPosition;
  int playCount(Json song)=>max(0,int.tryParse(val(song,'playCount'))??0);
  final Map<String,int> countRequests={};
  Future<void> refreshPlayCount(String id) async {
    if(id.isEmpty)return;
    final request=(countRequests[id]??0)+1;
    countRequests[id]=request;
    try{
      final song=obj((await n.get('getSong',{'id':id}))['song']);
      if(!mounted||countRequests[id]!=request||val(song,'id')!=id)return;
      final count=playCount(song);
      setState((){
        if(tracks){for(final row in items){if(val(row,'id')==id)row['playCount']=count;}}
        for(final row in previewSongs){if(val(row,'id')==id){row['playCount']=count;_previewSorted=null;_previewSortedBatches.remove(val(row,'albumId'));}}
        for(final row in queue){if(val(row,'id')==id)row['playCount']=count;}
        if(current!=null&&val(current!,'id')==id)current!['playCount']=count;
        _visibleKey='';
      });
    }catch(_){/* Keep last server value; refresh remains available. */}
  }
  Json? artistInfo, playlistInfo;
  final Map<String,bool> collectionStars={};
  final Set<String> starBusy={};
  String get preferenceKey=>'ui-v016-'+sha256.convert(utf8.encode('${n.base}|${n.user}')).toString();
  bool get artistDetail=>artistId!=null&&albumId==null;
  bool get favoriteRoot=>section==5&&!detailOpen;
  bool get recentRoot=>section==7||section==8;
  bool get selectable=>true;
  String get itemKind=>tracks?'song':artistRoot?'artist':playlistRoot?'playlist':genreRoot?'genre':'album';
  bool get canStar=>['song','artist','album'].contains(itemKind);
  bool get desktop=>!kIsWeb&&(defaultTargetPlatform==TargetPlatform.macOS||defaultTargetPlatform==TargetPlatform.windows||defaultTargetPlatform==TargetPlatform.linux);
  bool get playlistWritable=>playlistId!=null&&playlistInfo?['readonly']!=true&&val(playlistInfo??{},'readonly')!='true';
  String get scope=>albumId!=null?'albumDetail':playlistId!=null?'playlist:$playlistId':artistDetail?'discography':genre!=null?'genreAlbums':favoriteRoot?'favorites:$favoriteKind':'section:$section';
  Map<String,String> get fields=>switch(itemKind){
    'song'=>orderFields,
    'artist'=>{'name':'Artista','albumCount':'Album'},
    'genre'=>{'name':'Genere','albumCount':'Album','songCount':'Brani'},
    'playlist'=>{'name':'Nome playlist','songCount':'Brani','duration':'Durata','created':'Creazione'},
    _=>{'name':'Album','artist':'Artista','year':'Anno','songCount':'Brani','duration':'Durata','genre':'Genere','created':'Aggiunto il',if(section==8)'played':'Riprodotto il'}
  };
  List<OrderRule> get defaultRules=>artistDetail?const [OrderRule('year'),OrderRule('name')]:
    albumId!=null?const [OrderRule('track')]:
    (artistRoot||genreRoot||playlistRoot||section==2&&!detailOpen||favoriteRoot&&!tracks)?const [OrderRule('name')]:const [];
  List<OrderRule> get activeRules=>savedOrders[scope]??defaultRules;
  bool get gridMode=>tracks?false:savedGrid[scope]??true;
  List<OrderRule> decodeRules(dynamic v)=>rows(v).where((x)=>val(x,'key').isNotEmpty).take(4).map((x)=>OrderRule(val(x,'key'),x['asc']!=false)).toList();
  late final SharedLayoutStore sharedLayout=SharedLayoutStore(n);
  String layoutStatus='Sincronizzazione impostazioni…';
  Json? layoutBaseline;
  Json layoutSnapshot()=>copyLayout({'homeType':homeType,'favoriteKind':favoriteKind,
    'orders':savedOrders.map((k,r)=>MapEntry(k,r.map((x)=>{'key':x.key,'asc':x.ascending}).toList())),
    'grids':savedGrid,'panels':{'left':sidebarWidth,'right':queueWidth,'preview':previewFraction,'queueOpen':preferredQueueOpen,'coverTile':coverTile},'columns':columnSizes});
  void applyLayout(Json data){
    if(!mounted)return;
      setState((){
        homeType=savedHomeType(data['homeType']);
        favoriteKind=const ['artist','album','song'].contains(data['favoriteKind'])?data['favoriteKind'] as String:'song';
        savedOrders.clear();savedGrid.clear();columnSizes.clear();
        final sizes=obj(data['panels']);
        double size(String key,double fallback,double low,double high){
          final v=double.tryParse(val(sizes,key));
          return v!=null&&v.isFinite?v.clamp(low,high).toDouble():fallback;
        }
        sidebarWidth=size('left',198,150,360);queueWidth=size('right',340,320,620);previewFraction=size('preview',.46,.25,.75);
        preferredQueueOpen=sizes['queueOpen']==true;queueOpen=preferredQueueOpen;
        final oldAlbum=size('albumTile',205,150,320);
        coverTile=size('coverTile',oldAlbum!=205?oldAlbum:size('artistTile',205,150,320),150,320);
        for(final e in obj(data['columns']).entries){
          final widths=<String,double>{};
          for(final v in obj(e.value).entries){
            final w=double.tryParse(val(obj(e.value),v.key));
            if(w!=null&&w.isFinite)widths[v.key]=w.clamp(48,1200).toDouble();
          }
          columnSizes[e.key]=widths;
        }
        for(final e in obj(data['orders']).entries){savedOrders[e.key]=decodeRules(e.value);}
        for(final e in obj(data['grids']).entries){if(e.value is bool&&!e.key.startsWith('compact:'))savedGrid[e.key]=e.value as bool;}
        if(!savedOrders.containsKey('discography')){
          final d=val(data,'discography');
          if(d=='yearDesc'||d=='titleAsc'||d=='titleDesc')savedOrders['discography']=d=='yearDesc'?[const OrderRule('year',false),const OrderRule('name')]:[OrderRule('name',d=='titleAsc')];
        }
        if(!savedOrders.containsKey('section:3')){
          final mode=val(data,'trackMode');
          if(mode=='custom')savedOrders['section:3']=decodeRules(data['rules']);
          else if(orderFields.containsKey(mode))savedOrders['section:3']=[OrderRule(mode,data['trackAscending']!=false)];
        }
      });
  }
  void setLayoutStatus(String text){if(mounted&&text!=layoutStatus)setState(()=>layoutStatus=text);}
  Future<void> cacheLayout(Json data) async {
    final bytes=Uint8List.fromList(utf8.encode(jsonEncode({...data,if(layoutBaseline!=null)'syncBaseline':layoutBaseline})));
    try{await images.put(preferenceKey,bytes);}catch(_){}
  }
  Future<void> initializePreferences() async {
    try{
      final bytes=await images.read(preferenceKey)??await images.read(preferenceKey.replaceFirst('ui-v016-','ui-v015-'));
      if(bytes!=null&&mounted){
        final data=obj(jsonDecode(utf8.decode(bytes)));
        applyLayout(data);
        if(data['syncBaseline'] is Map)layoutBaseline=layoutOnly(obj(data['syncBaseline']));
      }
    }catch(_){}
    if(!mounted)return;
    final initial=layoutSnapshot();
    try{
      final shared=await sharedLayout.sync(initial,layoutBaseline);
      if(!mounted)return;
      applyLayout(shared);
      layoutBaseline=layoutSnapshot();
      await cacheLayout(layoutBaseline!);
      setLayoutStatus('Impostazioni condivise · Navidrome');
    }catch(_){
      if(!mounted)return;
      layoutBaseline??=initial;
      setLayoutStatus('Impostazioni non sincronizzate · riprova nelle impostazioni');
    }
    if(!mounted)return;
    setState(()=>preferencesReady=true);
    await load();
  }
  Future<void> preferenceWrites=Future<void>.value();
  Future<void> savePreferences({bool pull=false}) {
    if(!preferencesReady)return Future<void>.value();
    final snapshot=layoutSnapshot();
    preferenceWrites=preferenceWrites.then((_) async {
      await cacheLayout(snapshot); // keep pending changes if the server is offline
      if(!mounted)return;
      try{
        final shared=await sharedLayout.sync(snapshot,layoutBaseline);
        if(pull&&mounted&&layoutEqual(snapshot,layoutSnapshot())){
          applyLayout(shared);
          layoutBaseline=layoutSnapshot();
          await cacheLayout(layoutBaseline!);
          if(mounted)await load();
        }else{
          layoutBaseline=snapshot;
          await cacheLayout(snapshot);
        }
        setLayoutStatus('Impostazioni condivise · Navidrome');
      }catch(_){setLayoutStatus('Impostazioni non sincronizzate · riprova nelle impostazioni');}
    });
    return preferenceWrites;
  }
  String? genre;
  Color coverTint=const Color(0xff292424);
  String tintKey='';
  final Map<String,Color> coverTints={};
  final listScroll=ScrollController();
  final gridScroll=ScrollController();
  double coverTile=205;
  final tableOffsets=<String,double>{};
  double gridRowHeight=280;
  int gridColumns=3;
  static const pageSize=100;
  double volume=1;
  DownloadSession? downloadSession;
  String downloadProgress='';
  bool get downloading=>downloadSession!=null;
  Future<void> downloadSelected(List<Json> targets,String kind) async {
    if(!desktop||downloading||targets.isEmpty||!['album','song'].contains(kind))return;
    final session=DownloadSession();
    setState((){downloadSession=session;downloadProgress='Scelta cartella…';});
    int saved=0,skipped=0,failed=0;
    String? lastError;
    try{
      final folder=await getDirectoryPath(confirmButtonText:'Scarica qui');
      if(folder==null||!mounted)return;
      session.check();
      setState(()=>downloadProgress='Preparazione download…');
      final albums=<String,Json>{},songs=<Json>[],seen=<String>{};
      if(kind=='album'){
        for(final target in targets){
          session.check();
          final id=val(target,'id');if(id.isEmpty)continue;
          final a=obj((await n.get('getAlbum',{'id':id}))['album']);
          albums[id]=a;
          for(final song in rows(a['song'])){
            if(seen.add(val(song,'id')))songs.add({...song,'albumId':val(song,'albumId',id)});
          }
        }
      }else{
        songs.addAll(targets.where((song)=>seen.add(val(song,'id'))));
      }
      for(var i=0;i<songs.length;i++){
        session.check();if(!mounted)return;
        setState(()=>downloadProgress='Download ${i+1}/${songs.length}');
        try{
          var song=songs[i];
          final id=val(song,'id');
          if(id.isEmpty)throw const DownloadFailure('ID brano mancante.');
          if(val(song,'albumId').isEmpty||val(song,'suffix').isEmpty||int.tryParse(val(song,'size'))==null){
            final full=obj((await n.get('getSong',{'id':id}))['song']);
            song={...song,...full};
          }
          session.check();
          final albumId=val(song,'albumId');
          if(albumId.isNotEmpty&&!albums.containsKey(albumId)){
            albums[albumId]=obj((await n.get('getAlbum',{'id':albumId}))['album']);
          }
          final a=albums[albumId]??{};
          String first(List<String> values)=>values.firstWhere((v)=>v.trim().isNotEmpty,orElse:()=>'Sconosciuto');
          final artist=first([val(a,'albumArtist'),val(a,'artist'),val(song,'albumArtist'),val(song,'artist')]);
          final albumName=first([val(a,'name'),val(a,'title'),val(song,'album')]);
          final year=yearText(a).isNotEmpty?yearText(a):yearText(song);
          final suffix=val(song,'suffix').toLowerCase();
          final bytes=int.tryParse(val(song,'size'));
          if(!RegExp(r'^[a-z0-9]{1,8}$').hasMatch(suffix)||bytes==null||bytes<=0){
            throw const DownloadFailure('Formato o dimensione originale non disponibile.');
          }
          final track=trackNo(song)?.toString().padLeft(2,'0')??'00';
          final title=first([val(song,'title'),id]);
          final parts=[artist,'${year.isEmpty?'':'($year) '}$albumName','${discNo(song)}-$track - $title.$suffix'];
          if(await session.save(n.url('download',{'id':id,'format':'raw'}),folder,parts,bytes)){saved++;}else{skipped++;}
        }catch(e){
          if(session.cancelled)rethrow;
          failed++;
          lastError=e is DownloadFailure?e.message:'Download non riuscito: verifica connessione, spazio e permessi.';
        }
      }
      if(mounted)notice('Download: $saved salvati, $skipped già presenti, $failed non riusciti.${lastError==null?'':' $lastError'}');
    }catch(e){
      if(mounted)notice(session.cancelled?'Download annullato · $saved file salvati.':e is DownloadFailure?e.message:'Download non riuscito. Verifica la connessione e i permessi.');
    }finally{
      session.cancel();
      if(mounted)setState((){downloadSession=null;downloadProgress='';});
    }
  }
  final String sort='alphabeticalByName';
  String? error, artistId, albumId, playlistId;
  String detail='', artistName='';
  Json? album, current;
  List<Json> items=[], queue=[];
  // Local provenance only; follows individual entries even when copied or shuffled.
  final playlistOrigins=Expando<({String id,String name})>();
  List<Json> playlistEntries(Json data){
    final entries=rows(data['entry']);
    final id=val(data,'id'),name=val(data,'name');
    if(id.isNotEmpty){
      for(final entry in entries){playlistOrigins[entry]=(id:id,name:name.isEmpty?'Playlist':name);}
    }
    return entries;
  }
  Json copyTrack(Json song){
    final copy=Map<String,dynamic>.of(song);
    playlistOrigins[copy]=playlistOrigins[song];
    return copy;
  }
  // -1 means the current track is detached from the queue.
  bool get currentFromQueue=>currentIndex>=0&&currentIndex<queue.length&&identical(queue[currentIndex],current);
  bool get canPrevious=>currentFromQueue&&currentIndex>0;
  int get nextQueueIndex{
    if(currentFromQueue)return currentIndex+1<queue.length?currentIndex+1:-1;
    if(detachedNext!=null)return queue.indexOf(detachedNext!);
    return (current==null||replacementPending)&&queue.isNotEmpty?0:-1;
  }
  bool get canNext=>nextQueueIndex>=0;
  final Set<int> selected={};
  final Map<String,bool> stars={};
  final ArtistImages images=ArtistImages();
  bool selecting=false;
  Timer? debounce;
  final titles=['Home','Artisti','Album','Brani','Playlist','Preferiti','Generi','Aggiunti di recente','Riprodotti di recente'];
  final sidebarOrder=[0,7,8,1,2,3,6,5,4];
  final icons=[Icons.home_outlined,Icons.people_outline,Icons.album_outlined,Icons.music_note_outlined,Icons.playlist_play,Icons.favorite_border,Icons.category_outlined,Icons.new_releases_outlined,Icons.history];
  bool get tracks=>albumId!=null||playlistId!=null||section==3||(section==5&&favoriteKind=='song'&&!detailOpen);
  bool get artistRoot=>!detailOpen&&(section==1||section==5&&favoriteKind=='artist');
  bool get playlistRoot=>section==4&&playlistId==null;
  bool get genreRoot=>section==6&&genre==null;
  bool get detailOpen=>artistId!=null||albumId!=null||playlistId!=null||genre!=null;
  bool get alphaView=>activeRules.isNotEmpty&&activeRules.first.key=='name'&&!tracks;
  bool get serverSearch=>!detailOpen&&(section==0||section==2||section==3);
  String get heading=>detail.isNotEmpty?detail:section==0?'Home':titles[section];
  @override void initState(){
    super.initState();
    startSessionCheckpoints();
    if(kIsWeb)installBrowserMedia((action,value)=>unawaited(dispatchMedia(action,value:value)));
    if(nativeMedia){
      mediaChannel.setMethodCallHandler((call) async {
        if(call.method=='command'){
          final data=obj(call.arguments);
          await dispatchMedia(val(data,'action'),value:double.tryParse(val(data,'value')));
        }
      });
    }
    playback=player.playerStateStream.listen((s){
      if(s.playing&&s.processingState==ProcessingState.ready)mediaStopped=false;
      unawaited(syncNativeMedia());
      if(!s.playing||s.processingState==ProcessingState.completed){nowPlayingAnnounced=false;}
      if(s.playing&&s.processingState==ProcessingState.ready){announceNowPlaying();}
      if(!switching&&sharedOwner)unawaited(saveListeningSession());
      if(s.processingState==ProcessingState.completed&&s.playing&&!switching&&current!=null){
        if((currentFromQueue||detachedNext!=null)&&canNext){unawaited(playAt(nextQueueIndex,claim:false));}
        else if(currentFromQueue&&repeat){unawaited(playAt(0,claim:false));}
        else{mediaStopped=true;unawaited(player.pause());}
      }
    });
    errors=player.playbackEventStream.listen((_){},onError:(Object e,StackTrace st){if(mounted&&!switching)notice('Errore audio: ${webPlaybackError(e)}');});
    historySubscription=player.positionStream.listen(recordHistory);
    unawaited(initializePreferences());
    WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)unawaited(checkUpdates());});
  }
  void announceNowPlaying(){
    final song=current;
    if(song==null||switching||!player.playing||player.processingState!=ProcessingState.ready||nowPlayingAnnounced)return;
    final id=val(song,'id');if(id.isEmpty)return;
    if(historyStartedAt==0){historyStartedAt=DateTime.now().millisecondsSinceEpoch;}
    nowPlayingAnnounced=true;
    announcementWrites=announcementWrites.then((_) async {
      if(!mounted||!identical(song,current)||!player.playing||player.processingState!=ProcessingState.ready)return;
      try{await n.get('scrobble',{'id':id,'submission':'false'});}catch(_){/* Next resume or track change announces again. */}
    });
  }
  void recordHistory(Duration pos){
    final ms=webPlaybackPosition(pos,streamOffset).inMilliseconds,delta=ms-lastPositionMs;lastPositionMs=ms;
    if(current==null||switching||seekingCount>0||!player.playing||player.processingState!=ProcessingState.ready)return;
    announceNowPlaying();
    if(historySent)return;
    if(delta>0&&delta<=2500)historyMs+=delta;
    final duration=shownDuration.inMilliseconds;
    final threshold=duration>0?min(240000,max(1000,duration~/2)):240000;
    if(historyMs>=threshold){
      historySent=true;unawaited(saveListeningSession());
      final id=val(current!,'id');
      if(id.isNotEmpty){
        unawaited(n.get('scrobble',{'id':id,'submission':'true',if(historyStartedAt>0)'time':'$historyStartedAt'}).then<void>((_)=>refreshPlayCount(id)).catchError((Object _){
          // Do not retry an uncertain submission: the server may already have counted it.
          if(mounted){notice('Statistiche: invio ascolto non confermato.');}
        }));
      }
    }
  }
  Future<void> seekTo(Duration position) async {
    if(switching||current==null)return;
    position=webSeekTarget(position,shownDuration);
    if(pendingPosition!=null){
      setState((){pendingPosition=position;pendingCompleted=false;lastPositionMs=position.inMilliseconds;});
      unawaited(saveListeningSession(claim:true));unawaited(syncNativeMedia());return;
    }
    final format=webStreamFormat;
    if(format!=null&&webStreamUsesOffset(current!,format)&&transcodeOffset){
      final autoplay=player.playing&&player.processingState!=ProcessingState.completed;
      setState((){switching=true;pendingPosition=position;pendingCompleted=false;});
      await preparePendingTrack(autoplay:autoplay,preferredFormat:format);
      return;
    }
    seekingCount++;
    try{await player.seek(position).timeout(const Duration(seconds:10));}catch(e){notice('Salto non riuscito: ${webPlaybackError(e)}');}
    finally{lastPositionMs=shownPosition.inMilliseconds;seekingCount--;if(mounted){unawaited(saveListeningSession());unawaited(syncNativeMedia());}}
  }
  void notice(String t){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(t)));}
  @override void dispose(){sessionTimer?.cancel();sessionLifecycle?.dispose();downloadSession?.cancel();disposeNativeMedia();n.closeArtworkSession();generation++;debounce?.cancel();search.dispose();focus.dispose();rowsFocus.dispose();queueFocus.dispose();historySubscription?.cancel();playback.cancel();errors?.cancel();player.dispose();previewGeneration++;previewScroll.dispose();previewFocus.dispose();listScroll.dispose();gridScroll.dispose();super.dispose();}
  Future<void> load({bool append=false}) async {
    if(mutating||!preferencesReady)return;
    final g=++generation;
    if(!append){if(listScroll.hasClients)listScroll.jumpTo(0);if(gridScroll.hasClients)gridScroll.jumpTo(0);}
    setState((){error=null;if(append){loadingMore=true;}else{resetPreview();loading=true;offset=0;items=[];more=false;loadingMore=false;selected.clear();anchor=null;selecting=false;}});
    try{
      List<Json> result=[];bool paged=false;Json? a, ar, pl;
      if(albumId!=null){
        a=obj((await n.get('getAlbum',{'id':albumId!}))['album']);
        result=rows(a['song']);
      }else if(artistId!=null){
        ar=obj((await n.get('getArtist',{'id':artistId!}))['artist']);result=rows(ar['album']);
      }else if(playlistId!=null){
        pl=obj((await n.get('getPlaylist',{'id':playlistId!}))['playlist']);result=playlistEntries(pl);
      }else if(genre!=null){
        result=await allAlbums('byGenre',g,genreName:genre);
      }else if(genreRoot){
        result=rows(obj((await n.get('getGenres'))['genres'])['genre']);
      }else if(section==1){
        final indices=rows(obj((await n.get('getArtists'))['artists'])['index']);
        result=indices.expand((i)=>rows(i['artist'])).toList();
      }else if(recentRoot){
        paged=true;result=rows(obj((await n.get('getAlbumList2',{'type':section==7?'newest':'recent','size':'100','offset':'$offset'}))['albumList2'])['album']);
      }else if(section==0||section==2){
        paged=true;
        final q=search.text.trim();
        if(section==2){
          result=await allAlbums(sort,g,query:q);paged=false;
        }else if(q.isEmpty){
          paged=false;result=rows(obj((await n.get('getAlbumList2',{'type':homeType,'size':'24','offset':'0'}))['albumList2'])['album']);
        }else{
          result=rows(obj((await n.get('search3',{'query':q,'artistCount':'0','albumCount':'100','albumOffset':'$offset','songCount':'0'}))['searchResult3'])['album']);
        }
      }else if(section==3){
        paged=true;
        result=rows(obj((await n.get('search3',{'query':search.text.trim(),'artistCount':'0','albumCount':'0','songCount':'100','songOffset':'$offset'}))['searchResult3'])['song']);
      }else if(section==4){
        result=rows(obj((await n.get('getPlaylists'))['playlists'])['playlist']).where((p)=>!hiddenLayoutPlaylist(p,val(p,'owner'))).toList();
      }else{
        result=rows(obj((await n.get('getStarred2'))['starred2'])[favoriteKind]);
      }
      if(!mounted||g!=generation)return;
      setState((){
        items=[...items,...result];offset+=result.length;more=paged&&result.length==100;album=a;artistInfo=ar;playlistInfo=pl;
        for(final x in result){
          if(canStar&&val(x,'id').isNotEmpty){ratings[val(x,'id')]=int.tryParse(val(x,'userRating'))??0;}
          if(tracks){stars[val(x,'id')]=favoriteRoot||val(x,'starred').isNotEmpty;}
          else if(canStar){collectionStars['$itemKind:${val(x,'id')}']=favoriteRoot||val(x,'starred').isNotEmpty;}
        }
        if(a!=null){collectionStars['album:${val(a,'id')}']=val(a,'starred').isNotEmpty;ratings[val(a,'id')]=int.tryParse(val(a,'userRating'))??0;}
        if(ar!=null){collectionStars['artist:${val(ar,'id')}']=val(ar,'starred').isNotEmpty;ratings[val(ar,'id')]=int.tryParse(val(ar,'userRating'))??0;}
      });
    }catch(e){if(mounted&&g==generation)setState(()=>error='Impossibile caricare: ${safeError(e)}');}
    finally{if(mounted&&g==generation){setState((){loading=false;loadingMore=false;});if(!append&&more&&activeRules.isNotEmpty&&error==null)unawaited(completeTrackSort());}}
  }
  Future<List<Json>> allAlbums(String type,int g,{String? genreName,String query=''}) async {
    final result=<Json>[],seen=<String>{};
    for(var off=0;;off+=pageSize){
      if(!mounted||g!=generation)return [];
      final chunk=query.isEmpty?rows(obj((await n.get('getAlbumList2',{'type':type,'size':'$pageSize','offset':'$off',if(genreName!=null)'genre':genreName}))['albumList2'])['album']):rows(obj((await n.get('search3',{'query':query,'artistCount':'0','albumCount':'$pageSize','albumOffset':'$off','songCount':'0'}))['searchResult3'])['album']);
      final fresh=chunk.where((x)=>seen.add(val(x,'id'))).toList();
      result.addAll(fresh);
      if(chunk.length<pageSize||fresh.isEmpty)break;
    }
    return result;
  }
  void clearSearch(){debounce?.cancel();search.clear();searchOpen=true;}
  void rememberScreen(){
    final grid=gridMode;
    final controller=grid?gridScroll:listScroll;
    // Keep references, not copies of songs. Bound both the number of views and very large snapshots.
    final cache=items.length<=20000;
    navigationHistory.add(LibraryFrame(section:section,favoriteKind:favoriteKind,homeType:homeType,
      artistId:artistId,albumId:albumId,playlistId:playlistId,genre:genre,detail:detail,artistName:artistName,
      filter:search.text,searchOpen:searchOpen,scroll:controller.hasClients?controller.offset:0,grid:grid,
      items:cache?items:const <Json>[],offset:offset,more:more,album:album,artistInfo:artistInfo,playlistInfo:playlistInfo,
      error:error,reload:!cache||loading||debounce?.isActive==true||error!=null));
    while(navigationHistory.length>12||navigationHistory.length>1&&navigationHistory.fold<int>(0,(n,f)=>n+f.items.length)>40000){
      navigationHistory.removeAt(0);
    }
  }
  void invalidateHistory(int targetSection){
    for(final frame in navigationHistory){if(frame.section==targetSection)frame.reload=true;}
  }
  void navigate(int s){
    if(mutating)return;
    if(s!=section||detailOpen){rememberScreen();}
    setState((){if(MediaQuery.sizeOf(context).width<1000){queueOpen=false;}clearSearch();section=s;artistId=null;albumId=null;playlistId=null;genre=null;detail='';artistName='';album=null;artistInfo=null;playlistInfo=null;});load();
  }
  void openItem(Json x){
    if(mutating)return;
    if(genreRoot){
      final name=val(x,'value',val(x,'name'));if(name.isEmpty)return;
      rememberScreen();
      setState((){clearSearch();genre=name;detail=name;});load();return;
    }
    final id=val(x,'id');if(id.isEmpty)return;
    rememberScreen();
    setState((){
      clearSearch();
      if(artistRoot){artistId=id;artistName=val(x,'name');detail=artistName;artistInfo=null;album=null;}
      else if(playlistRoot){playlistId=id;playlistInfo=null;detail=val(x,'name');}
      else{albumId=id;detail=val(x,'name',val(x,'title'));artistInfo=null;album=null;}
    });
    load();
  }
  Future<void> back() async {
    if(mutating||navigationHistory.isEmpty)return;
    final previous=navigationHistory.removeLast();
    final oldHomeType=homeType,oldFavoriteKind=favoriteKind;
    debounce?.cancel();generation++;
    setState((){
      resetPreview();selected.clear();anchor=null;selecting=false;
      section=previous.section;favoriteKind=previous.favoriteKind;homeType=previous.homeType;
      artistId=previous.artistId;albumId=previous.albumId;playlistId=previous.playlistId;genre=previous.genre;
      detail=previous.detail;artistName=previous.artistName;search.text=previous.filter;searchOpen=previous.searchOpen;
      album=previous.album;artistInfo=previous.artistInfo;playlistInfo=previous.playlistInfo;
      items=previous.items;offset=previous.offset;more=previous.more;error=previous.error;
      loading=false;loadingMore=false;
      if(MediaQuery.sizeOf(context).width<1000){queueOpen=false;}
      _visibleKey='';
    });
    if(homeType!=oldHomeType||favoriteKind!=oldFavoriteKind)unawaited(savePreferences());
    var g=generation;
    if(previous.reload){
      final pending=load();g=generation;await pending;
      if(!mounted||g!=generation)return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted||g!=generation)return;
      final controller=gridMode?gridScroll:listScroll;
      if(controller.hasClients){
        controller.jumpTo((gridMode==previous.grid?previous.scroll:0.0).clamp(0.0,controller.position.maxScrollExtent).toDouble());
      }
    });
    if(!previous.reload&&more&&activeRules.isNotEmpty&&!loadingMore&&error==null)unawaited(completeTrackSort());
  }
  String itemName(Json x)=>val(x,'name',val(x,'title',val(x,'value')));
  String initial(Json x){var a=itemName(x).trim().toUpperCase();if(a.isNotEmpty){const accents={'À':'A','Á':'A','Â':'A','Ä':'A','È':'E','É':'E','Ê':'E','Ë':'E','Ì':'I','Í':'I','Î':'I','Ï':'I','Ò':'O','Ó':'O','Ô':'O','Ö':'O','Ù':'U','Ú':'U','Û':'U','Ü':'U','Ç':'C','Ñ':'N'};a=accents[a[0]]??a;}return a.isNotEmpty&&RegExp(r'^[A-Z]').hasMatch(a)?a[0]:'#';}
  String yearText(Json x){final y=int.tryParse(val(x,'year'));return y!=null&&y>0?'$y':'';}
  String genreText(Json x){
    final primary=val(x,'genre').trim();
    if(primary.isNotEmpty)return primary;
    return rows(x['genres']).map((g)=>val(g,'name').trim()).where((v)=>v.isNotEmpty).toSet().join(', ');
  }
  int discNo(Json x){final n=int.tryParse(val(x,'discNumber'));return n!=null&&n>0?n:1;}
  int? trackNo(Json x){final n=int.tryParse(val(x,'track'));return n!=null&&n>0?n:null;}
  String discTrackLabel(Json x)=>'${discNo(x)}/${trackNo(x)??'–'}';
  int cmp(Json a,Json b,String key,bool asc){
    if(key=='track'){
      final d=discNo(a).compareTo(discNo(b));
      if(d!=0)return asc?d:-d;
      final at=trackNo(a),bt=trackNo(b);
      if(at==null||bt==null)return at==null?(bt==null?0:1):-1;
      final t=at.compareTo(bt);return asc?t:-t;
    }
    int c;
    if(['year','duration','albumCount','songCount','playCount'].contains(key)){
      final av=key=='playCount'?playCount(a):int.tryParse(val(a,key)),bv=key=='playCount'?playCount(b):int.tryParse(val(b,key));
      final am=av==null||key=='year'&&av<=0,bm=bv==null||key=='year'&&bv<=0;
      if(am||bm)return am?(bm?0:1):-1;
      c=av.compareTo(bv);
    }else{
      final av=key=='name'?itemName(a):key=='format'?quality(a):key=='genre'?genreText(a):val(a,key),bv=key=='name'?itemName(b):key=='format'?quality(b):key=='genre'?genreText(b):val(b,key);
      if(av.isEmpty||bv.isEmpty)return av.isEmpty?(bv.isEmpty?0:1):-1;
      if(key=='name'){
        c=initial(a).compareTo(initial(b));if(c==0)c=av.toLowerCase().compareTo(bv.toLowerCase());
      }else if(key=='created'||key=='played'){
        final ad=DateTime.tryParse(av),bd=DateTime.tryParse(bv);
        c=ad!=null&&bd!=null?ad.compareTo(bd):av.compareTo(bv);
      }else{c=av.toLowerCase().compareTo(bv.toLowerCase());}
    }
    return asc?c:-c;
  }
  void sortTracks(List<Json> list,{List<OrderRule>? rules}){
    final applied=rules??activeRules;if(applied.isEmpty)return;
    final original=Map<Json,int>.identity();
    for(var i=0;i<list.length;i++){original[list[i]]=i;}
    list.sort((a,b){for(final rule in applied){final c=cmp(a,b,rule.key,rule.ascending);if(c!=0)return c;}return original[a]!.compareTo(original[b]!);});
  }
  List<Json>? _indexedItems, _visibleItems;
  final Map<Json,int> _itemIndices=Map<Json,int>.identity();
  List<Json> _visibleCache=[];
  String _visibleKey='';
  int indexOfItem(Json x){
    if(!identical(_indexedItems,items)){
      _indexedItems=items;
      _itemIndices.clear();
      for(var i=0;i<items.length;i++){_itemIndices.putIfAbsent(items[i],()=>i);}
    }
    return _itemIndices[x]??-1;
  }
  List<Json> get visible{
    final q=search.text.trim().toLowerCase();
    final key=jsonEncode([scope,serverSearch,q,for(final rule in activeRules)[rule.key,rule.ascending]]);
    if(identical(_visibleItems,items)&&_visibleKey==key)return _visibleCache;
    final list=items.where((x)=>q.isEmpty||serverSearch||[itemName(x),val(x,'artist'),val(x,'album')].any((s)=>s.toLowerCase().contains(q))).toList();
    sortTracks(list);
    _visibleItems=items;
    _visibleKey=key;
    _visibleCache=List<Json>.unmodifiable(list);
    return _visibleCache;
  }
  List<Json> get chosen=>visible.where((x)=>selected.contains(indexOfItem(x))).toList();
  void beginSelection(Json? x){if(x!=null)selectRow(x,visible,forceSingle:true);}
  void toggleSelection(Json x){
    final i=indexOfItem(x);if(i<0||mutating)return;
    rowsFocus.requestFocus();setState((){if(!selected.add(i))selected.remove(i);anchor=i;selecting=selected.isNotEmpty;});syncPreviewSelection();
  }
  void selectRow(Json x,List<Json> list,{bool forceSingle=false}){
    if(mutating)return;
    if(!selectable){openItem(x);return;}
    final idx=indexOfItem(x);if(idx<0)return;
    if(!desktop&&!kIsWeb&&!forceSingle){toggleSelection(x);return;}
    rowsFocus.requestFocus();
    final keyboard=HardwareKeyboard.instance;
    final shift=!forceSingle&&keyboard.isShiftPressed;
    setState((){
      if(shift&&anchor!=null&&anchor!>=0&&anchor!<items.length){
        final from=list.indexOf(items[anchor!]),to=list.indexOf(x);
        if(from>=0&&to>=0){for(var i=min(from,to);i<=max(from,to);i++){selected.add(indexOfItem(list[i]));}}
        else{selected.add(idx);anchor=idx;}
      }else if(forceSingle){selected.add(idx);anchor=idx;}
      else{if(!selected.add(idx)){selected.remove(idx);}anchor=idx;}
      selecting=selected.isNotEmpty;
    });syncPreviewSelection();
  }
  void activateRow(Json x,List<Json> list){
    if(mutating)return;
    if(tracks){unawaited(playSingleTrack(x));}else{openItem(x);}
  }
  void endSelection()=>setState((){selecting=false;selected.clear();anchor=null;resetPreview();});
  KeyEventResult handleKeys(FocusNode node,KeyEvent event){
    if(event is! KeyDownEvent||focus.hasFocus||mutating||!selectable)return KeyEventResult.ignored;
    final key=event.logicalKey;
    if(key==LogicalKeyboardKey.keyA&&(HardwareKeyboard.instance.isMetaPressed||HardwareKeyboard.instance.isControlPressed)){
      setState((){selected.addAll(visible.map(indexOfItem));selecting=selected.isNotEmpty;});syncPreviewSelection();return KeyEventResult.handled;
    }
    if(key==LogicalKeyboardKey.escape&&selecting){endSelection();return KeyEventResult.handled;}
    if(key==LogicalKeyboardKey.delete&&playlistRoot&&chosen.isNotEmpty){
      if(chosen.every(ownsPlaylist)){unawaited(deletePlaylists(chosen));}else{notice('Seleziona solo playlist di tua proprietà.');}
      return KeyEventResult.handled;
    }
    if(key==LogicalKeyboardKey.delete&&playlistWritable&&chosen.isNotEmpty){unawaited(removeSongs(chosen));return KeyEventResult.handled;}
    return KeyEventResult.ignored;
  }
  Future<List<Json>> collectSongs(List<Json> selection,String kind) async {
    if(kind=='song')return List<Json>.of(selection);
    final result=<Json>[],seen=<String>{};
    for(final x in selection){
      if(kind=='genre'){
        final albums=await allAlbums('byGenre',generation,genreName:itemName(x));
        result.addAll((await collectSongs(albums,'album')).where((e)=>seen.add(val(e,'id'))));
        continue;
      }
      final id=val(x,'id');if(id.isEmpty)continue;
      final songs=kind=='artist'?await artistSongs(id):kind=='playlist'?playlistEntries(obj((await n.get('getPlaylist',{'id':id}))['playlist'])):rows(obj((await n.get('getAlbum',{'id':id}))['album'])['song']);
      result.addAll(songs.where((e)=>seen.add(val(e,'id'))));
    }
    return result;
  }
  Future<void> playSelected(List<Json> selection,String kind,{String mode='all'}) async {
    if(mutating||switching||selection.isEmpty)return;
    setState(()=>mutating=true);
    try{
      final songs=await collectSongs(selection,kind);
      if(!mounted||songs.isEmpty)return;
      setState((){shuffle=mode=='random';repeat=mode=='continuous';});
      if(shuffle)songs.shuffle();
      await startQueue(songs,0);
    }catch(e){notice(safeError(e));}
    finally{if(mounted)setState(()=>mutating=false);}
  }
  Future<void> playSingleTrack(Json song) async {
    if(mutating||switching||val(song,'id').isEmpty)return;
    // A copy deliberately has a different identity even if the same song is queued.
    // The existing queue, its order, selection and repeat/shuffle settings are untouched.
    await playSong(copyTrack(song),queueIndex:-1);
  }
  Future<void> startQueue(List<Json> list,int index) async {
    if(switching||index<0||index>=list.length)return;
    final next=list.map(copyTrack).toList();
    if(shuffle){final first=next.removeAt(index);next.shuffle();next.insert(0,first);index=0;}
    setState((){queue=next;queueSelected.clear();queueAnchor=null;});
    await playAt(index);
  }
  Future<void> playAt(int index,{bool autoplay=true,bool claim=true}) async {
    if(switching||index<0||index>=queue.length)return;
    await playSong(queue[index],queueIndex:index,autoplay:autoplay,claim:claim);
  }
  Future<void> playSong(Json song,{required int queueIndex,bool autoplay=true,bool claim=true}) async {
    if(switching||val(song,'id').isEmpty)return;
    switching=true;
    mediaStopped=false;replacementPending=false;detachedNext=null;
    setState((){dragPosition=null;currentIndex=queueIndex;current=song;historyMs=0;lastPositionMs=0;historySent=false;historyStartedAt=0;nowPlayingAnnounced=false;pendingPosition=Duration.zero;pendingCompleted=false;webStreamFormat=null;streamOffset=Duration.zero;});
    if(claim&&queueIndex>=0)sharedClaim=true;
    unawaited(updateCoverTint(song));
    await preparePendingTrack(autoplay:autoplay);
  }
  String? webStreamFormat;
  Future<void> preparePendingTrack({required bool autoplay,int startAttempt=0,String? preferredFormat}) async {
    final song=current;
    if(song==null||pendingPosition==null){switching=false;return;}
    final requested=pendingCompleted?Duration.zero:webSeekTarget(pendingPosition!,shownDuration);
    if(pendingCompleted){historyMs=0;historySent=false;historyStartedAt=0;nowPlayingAnnounced=false;}
    try{
      final failures=<String>[];
      var loaded=false;
      final formats=webStreamFormats(song).skip(startAttempt).toList();
      if(preferredFormat!=null&&formats.remove(preferredFormat))formats.insert(0,preferredFormat);
      for(final format in formats){
        if(!mounted||!identical(current,song))return;
        try{
          await player.stop();
          final offset=transcodeOffset&&webStreamUsesOffset(song,format)?requested.inSeconds:0;
          final uri=n.url('stream',webStreamParameters(val(song,'id'),format,offsetSeconds:offset));
          await player.setUrl(uri.toString()).timeout(const Duration(seconds:18));
          if(!mounted||!identical(current,song))return;
          if(offset==0&&requested>Duration.zero&&!(transcodeOffset&&webStreamUsesOffset(song,format))){
            await player.seek(requested).timeout(const Duration(seconds:10));
          }
          streamOffset=Duration(seconds:offset);
          webStreamFormat=format;
          loaded=true;break;
        }catch(e){
          failures.add('${format.toUpperCase()}: ${webPlaybackError(e)}');
        }
      }
      if(!loaded){
        try{await player.stop();}catch(_){}
        if(mounted)notice('Streaming non riuscito: ${failures.join(' · ')}. Verifica transcodifica Navidrome.');
        return;
      }
      if(!mounted)return;
      pendingPosition=null;pendingCompleted=false;
      lastPositionMs=shownPosition.inMilliseconds;
      mediaStopped=false;
      if(autoplay){
        final formats=webStreamFormats(song);
        final nextAttempt=formats.indexOf(webStreamFormat!)+1;
        unawaited(player.play().catchError((Object e) async {
          if(!mounted||!identical(current,song)||switching)return;
          if(e is PlayerException&&(e.code==3||e.code==4)&&nextAttempt<formats.length){
            setState((){
              pendingPosition=shownPosition;
              pendingCompleted=false;switching=true;
            });
            await preparePendingTrack(autoplay:true,startAttempt:nextAttempt);
          }else{
            notice('Riproduzione non riuscita: ${webPlaybackError(e)}. Premi Play per riprovare.');
          }
        }));
      }
      unawaited(refreshPlayCount(val(song,'id')));
    }catch(e){
      if(mounted)notice('Riproduzione non riuscita: ${webPlaybackError(e)}');
    }finally{
      switching=false;
      if(mounted){announceNowPlaying();setState((){});unawaited(saveListeningSession());unawaited(syncNativeMedia());}
    }
  }
  Future<void> updateCoverTint(Json song) async {
    final key=val(song,'coverArt');
    if(key==tintKey)return;
    tintKey=key;
    if(mounted)setState(()=>coverTint=coverTints[key]??const Color(0xff292424));
    if(key.isEmpty||coverTints.containsKey(key))return;
    try{
      final r=await http.get(n.url('getCoverArt',{'id':key,'size':'64'})).timeout(const Duration(seconds:5));
      if(r.statusCode!=200||r.bodyBytes.length>2*1024*1024)return;
      final codec=await ui.instantiateImageCodec(r.bodyBytes,targetWidth:8,targetHeight:8);
      try{
        final frame=await codec.getNextFrame();
        try{
          final data=await frame.image.toByteData(format:ui.ImageByteFormat.rawRgba);
          if(data==null)return;
          var rr=0,gg=0,bb=0,count=0;
          for(var i=0;i+3<data.lengthInBytes;i+=4){
            if(data.getUint8(i+3)<128)continue;
            rr+=data.getUint8(i);gg+=data.getUint8(i+1);bb+=data.getUint8(i+2);count++;
          }
          if(count==0)return;
          final color=Color.lerp(const Color(0xff1a1b20),Color.fromARGB(255,rr~/count,gg~/count,bb~/count),.23)!;
          if(coverTints.length>100)coverTints.clear();
          coverTints[key]=color;
          if(mounted&&tintKey==key)setState(()=>coverTint=color);
        }finally{frame.image.dispose();}
      }finally{codec.dispose();}
    }catch(_){/* Keep the neutral background when artwork is unavailable. */}
  }
  void toggleShuffle(){
    if(switching)return;
    setState((){
      shuffle=!shuffle;
      final start=currentFromQueue?currentIndex+1:detachedNext!=null?max(0,queue.indexOf(detachedNext!)):0;
      if(shuffle&&start<queue.length){
        final tail=queue.sublist(start)..shuffle();
        queue=[...queue.take(start),...tail];
        if(detachedNext!=null)detachedNext=queue[start];
      }
    });
    unawaited(saveListeningSession(claim:true));
    if(!shuffle&&current!=null)notice('Casuale disattivata; la coda attuale resta invariata.');
  }
  Future<void> createPlaylist() async {
    final controller=TextEditingController();
    final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Nuova playlist'),content:TextField(controller:controller,autofocus:true,decoration:const InputDecoration(labelText:'Nome')),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Annulla')),FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text.trim()),child:const Text('Crea'))]));
    controller.dispose();
    if(name==null||name.isEmpty||!mounted)return;
    try{await n.get('createPlaylist',{'name':name});invalidateHistory(4);notice('Playlist creata');if(mounted)navigate(4);}catch(e){notice('Creazione non riuscita: ${safeError(e)}');}
  }
  Future<({String? id,String? name})?> pickPlaylist() async {
    final lists=rows(obj((await n.get('getPlaylists'))['playlists'])['playlist']).where((p)=>!hiddenLayoutPlaylist(p,val(p,'owner'))).toList().where((x)=>val(x,'readonly')!='true'&&val(x,'id').isNotEmpty).toList();
    if(!mounted)return null;
    final choice=await showDialog<({String? id,String? name})>(context:context,builder:(ctx)=>SimpleDialog(title:const Text('Aggiungi alla playlist'),children:[
      SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,(id:null,name:'')),child:const Row(children:[Icon(Icons.playlist_add,color:amber),SizedBox(width:12),Text('Nuova playlist…',style:TextStyle(color:amber,fontWeight:FontWeight.w600))])),
      if(lists.isNotEmpty)const Divider(),
      ...lists.map((x)=>SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,(id:val(x,'id'),name:null)),child:Text(val(x,'name'))))
    ]));
    if(choice==null||!mounted)return null;
    if(choice.id!=null)return choice;
    var name='';
    final result=await showDialog<String>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
      title:const Text('Nuova playlist'),
      content:TextField(autofocus:true,decoration:const InputDecoration(labelText:'Nome'),onChanged:(v)=>update(()=>name=v.trim()),onSubmitted:(_){if(name.isNotEmpty)Navigator.pop(ctx,name);}),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Annulla')),FilledButton(onPressed:name.isEmpty?null:()=>Navigator.pop(ctx,name),child:const Text('Crea e aggiungi'))]
    )));
    return result==null||result.isEmpty?null:(id:null,name:result);
  }
  Future<List<Json>> artistSongs(String id) async {
    final albums=rows(obj((await n.get('getArtist',{'id':id}))['artist'])['album']);
    int year(Json a)=>int.tryParse(val(a,'year'))??9999;
    albums.sort((a,b){final y=year(a).compareTo(year(b));return y!=0?y:val(a,'name').toLowerCase().compareTo(val(b,'name').toLowerCase());});
    final result=<Json>[];
    final seen=<String>{};
    final unique=albums.where((a)=>val(a,'id').isNotEmpty&&seen.add(val(a,'id'))).toList();
    for(var i=0;i<unique.length;i+=4){
      if(!mounted)return [];
      final batch=unique.skip(i).take(4);
      final replies=await Future.wait(batch.map((a)=>n.get('getAlbum',{'id':val(a,'id')})));
      for(final r in replies){
        final songs=rows(obj(r['album'])['song']);
        int number(Json s,String key)=>int.tryParse(val(s,key))??0;
        songs.sort((a,b){final disc=number(a,'discNumber').compareTo(number(b,'discNumber'));return disc!=0?disc:number(a,'track').compareTo(number(b,'track'));});
        result.addAll(songs);
      }
    }
    return result;
  }
  Future<void> playCollection(String id,{required bool artist,required String mode}) async {
    if(mutating||switching||id.isEmpty)return;
    setState(()=>mutating=true);
    try {
      final songs=artist?await artistSongs(id):rows(obj((await n.get('getAlbum',{'id':id}))['album'])['song']);
      if(!mounted)return;
      if(songs.isEmpty){notice('Nessun brano disponibile.');return;}
      if(mode=='random'){songs.shuffle();}
      setState((){shuffle=mode=='random';repeat=mode=='continuous';});
      await startQueue(songs,0);
      if(mounted)notice('${songs.length} brani in coda');
    }catch(e){notice('Discografia non disponibile: ${safeError(e)}');}
    finally{if(mounted)setState(()=>mutating=false);}
  }
  // Server artwork is authoritative; old local pictures are retained on disk.
  int artworkRevision=0;
  void refreshArtworkCache(){
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    if(mounted)setState((){artworkRevision++;});
  }
  Future<void> refreshLibrary() async {
    refreshArtworkCache();
    await load();
  }
  Future<void> changeArtwork(Json x,String kind,{bool remove=false}) async {
    if(mutating||kIsWeb)return;
    final id=val(x,'id');
    if(id.isEmpty||(kind=='playlist'&&!ownsPlaylist(x)))return;
    setState(()=>mutating=true);
    var success=false;
    try{
      Uint8List? bytes;
      var extension='jpg';
      if(!remove){
        const types=XTypeGroup(label:'Immagini',extensions:['jpg','jpeg','png','webp','gif'],uniformTypeIdentifiers:['public.image']);
        final file=await openFile(acceptedTypeGroups:[types]);
        if(file==null||!mounted)return;
        if(await file.length()>10*1024*1024){notice('Scegli una foto di massimo 10 MB.');return;}
        bytes=await file.readAsBytes();
        if(bytes.length>10*1024*1024){notice('Scegli una foto di massimo 10 MB.');return;}
        extension=file.name.split('.').last.toLowerCase();
        if(!['jpg','jpeg','png','webp','gif'].contains(extension)){
          notice('Usa JPG, PNG, WebP o GIF.');return;
        }
        final codec=await ui.instantiateImageCodec(bytes,targetWidth:640,allowUpscaling:false);
        try{final frame=await codec.getNextFrame();frame.image.dispose();}finally{codec.dispose();}
      }
      if(!mounted)return;
      await n.updateArtwork(kind,id,bytes:bytes,extension:extension);
      success=true;
    }on ArtworkError catch(e){notice(e.message);}
    catch(_){notice('Impossibile elaborare l’immagine o verificare la risposta del server. Aggiorna prima di riprovare.');}
    finally{if(mounted)setState(()=>mutating=false);}
    if(mounted&&success)await refreshLibrary();
  }
  Future<void> addToPlaylist(List<Json> songs,{String? wholeArtist,String? wholeAlbum,String? collectionKind,bool clearLibrarySelection=true}) async {
    if(mutating)return;
    setState(()=>mutating=true);
    var added=0;
    try{
      final target=await pickPlaylist();
      if(target==null||!mounted)return;
      if(collectionKind!=null){songs=await collectSongs(songs,collectionKind);}
      if(wholeArtist!=null){songs=await artistSongs(wholeArtist);}
      if(wholeAlbum!=null){songs=rows(obj((await n.get('getAlbum',{'id':wholeAlbum}))['album'])['song']);}
      final ids=songs.map((x)=>val(x,'id')).where((x)=>x.isNotEmpty).toList();
      if(ids.isEmpty){notice('Nessun brano da aggiungere.');return;}
      if(!mounted)return;
      final name=target.name;
      if(name!=null){
        // Submit in one POST: create the new playlist with the selected songs, never an empty placeholder.
        final unique=ids.toSet().toList();
        await n.post('createPlaylist',{'name':name,'songId':unique});invalidateHistory(4);
        added=unique.length;
        notice('Playlist «$name» creata · $added brani aggiunti.');
        if(mounted&&clearLibrarySelection)endSelection();
        return;
      }
      final id=target.id!;
      Future<Set<String>> existing() async {
        final data=obj((await n.get('getPlaylist',{'id':id}))['playlist']);
        if(val(data,'id')!=id)throw StateError('Playlist non disponibile');
        return rows(data['entry']).map((x)=>val(x,'id')).toSet();
      }
      final seen=await existing();
      final candidates=ids.where(seen.add).toList();
      var skipped=ids.length-candidates.length;
      if(candidates.isEmpty){notice('Nessun nuovo brano. $skipped già presenti o ripetuti.');return;}
      if(!mounted)return;
      final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Aggiungi alla playlist'),content:Text('Nuovi brani: ${candidates.length}\nGià presenti o ripetuti da saltare: $skipped'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Annulla')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Aggiungi'))]));
      if(ok!=true)return;
      for(var i=0;i<candidates.length;i+=25){
        final part=candidates.skip(i).take(25).toList();
        final fresh=await existing();
        final missing=part.where(fresh.add).toList();
        skipped+=part.length-missing.length;
        if(missing.isEmpty)continue;
        await n.get('updatePlaylist',{'playlistId':id,'songIdToAdd':missing});invalidateHistory(4);
        added+=missing.length;
      }
      notice('$added brani aggiunti · $skipped saltati.');
      if(mounted&&clearLibrarySelection)endSelection();
    }catch(e){notice('Aggiunta interrotta. $added brani confermati; aggiorna la playlist prima di riprovare.');}
    finally{if(mounted){setState(()=>mutating=false);if(playlistId!=null||playlistRoot)unawaited(load());}}
  }
  Future<void> removeSongs(List<Json> songs) async {
    if(!playlistWritable||mutating)return;
    final id=playlistId!;
    final indices=songs.map(indexOfItem).where((i)=>i>=0).toSet().toList()..sort((a,b)=>b.compareTo(a));
    if(indices.isEmpty)return;
    setState(()=>mutating=true);
    var removed=0;
    try{
      final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Rimuovi dalla playlist'),content:Text('Rimuovere ${indices.length} brani? I file audio sul NAS non verranno modificati.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Annulla')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Rimuovi'))]));
      if(ok!=true)return;
      // Refetch to ensure index positions have not changed on another client.
      final fresh=rows(obj((await n.get('getPlaylist',{'id':id}))['playlist'])['entry']);
      if(fresh.length!=items.length||List.generate(items.length,(i)=>val(items[i],'id')==val(fresh[i],'id')).contains(false)){
        notice('La playlist è cambiata. Aggiornata: seleziona nuovamente i brani.');return;
      }
      // Descending indices remain valid even if the server removes one at a time.
      for(final i in indices){await n.get('updatePlaylist',{'playlistId':id,'songIndexToRemove':'$i'});invalidateHistory(4);removed++;}
      notice('$removed brani rimossi.');
    }catch(e){notice('Rimozione interrotta: $removed brani confermati.');}
    finally{if(mounted){setState(()=>mutating=false);unawaited(load());}}
  }
  Map<String,Set<String>> playlistRemovalTargets(List<Json> songs){
    final result=<String,Set<String>>{};
    for(final song in songs){
      final origin=playlistOrigins[song],id=val(song,'id');
      if(origin!=null&&id.isNotEmpty){result.putIfAbsent(origin.id,()=> <String>{}).add(id);}
    }
    return result;
  }
  Future<void> removeFromPlaylists(List<Json> songs) async {
    if(mutating)return;
    final targets=songs.map((x)=>val(x,'id')).where((id)=>id.isNotEmpty).toSet();
    if(targets.isEmpty)return;
    final origins=playlistRemovalTargets(songs);
    setState(()=>mutating=true);
    var removed=0;
    final affected=<String>{};
    try{
      notice('Ricerca nelle tue playlist…');
      final listings=rows(obj((await n.get('getPlaylists'))['playlists'])['playlist']).where((p)=>!hiddenLayoutPlaylist(p,val(p,'owner'))).toList();
      final candidates=listings.where(ownsPlaylist).map((x)=>val(x,'id')).where((id)=>id.isNotEmpty).toSet();
      // No modifications until membership and permissions have been verified.
      final playlistIds=candidates.toList();
      final snapshots=<String,List<String>>{};
      final names=<String,String>{};
      final counts=<String,int>{};
      final defaults=<String>{};
      for(var start=0;start<playlistIds.length;start+=4){
        if(!mounted)return;
        final batch=playlistIds.skip(start).take(4).toList();
        final replies=await Future.wait(batch.map((id)=>n.get('getPlaylist',{'id':id})));
        for(var i=0;i<batch.length;i++){
          final id=batch[i],data=obj(replies[i]['playlist']);
          if(val(data,'id')!=id||!ownsPlaylist(data)){
            notice('Una playlist non è più disponibile o modificabile. Riprova.');return;
          }
          final ids=rows(data['entry']).map((x)=>val(x,'id')).toList();
          final matches=ids.where(targets.contains).toList();
          if(matches.isEmpty)continue;
          snapshots[id]=ids;names[id]=val(data,'name','Playlist');counts[id]=matches.length;
          // For multiple tracks, never preselect unrelated memberships.
          if(matches.every((songId)=>origins[id]?.contains(songId)==true))defaults.add(id);
        }
      }
      if(!mounted)return;
      if(snapshots.isEmpty){notice('Nessuna tua playlist modificabile contiene i brani selezionati.');return;}
      final ordered=snapshots.keys.toList()..sort((a,b){
        final originOrder=(origins.containsKey(b)?1:0).compareTo(origins.containsKey(a)?1:0);
        return originOrder!=0?originOrder:names[a]!.toLowerCase().compareTo(names[b]!.toLowerCase());
      });
      final selectedIds=<String>{...defaults};
      final chosen=await showDialog<Set<String>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(dialogContext,update)=>AlertDialog(
        title:const Text('Rimuovi dalle playlist'),
        scrollable:true,
        content:SizedBox(width:460,child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(targets.length==1?val(songs.first,'title','Brano'):'${targets.length} brani selezionati',style:const TextStyle(fontWeight:FontWeight.w600)),
          Text('Presenti in ${ordered.length} playlist modificabili'),
          const SizedBox(height:8),
          Wrap(spacing:8,children:[
            TextButton(onPressed:()=>update(()=>selectedIds.addAll(ordered)),child:const Text('Seleziona tutte')),
            TextButton(onPressed:()=>update(selectedIds.clear),child:const Text('Deseleziona tutto')),
          ]),
          const Divider(height:1),
          SizedBox(height:min(min(320.0,MediaQuery.sizeOf(dialogContext).height*.35),ordered.length*76.0),child:ListView.builder(itemCount:ordered.length,itemBuilder:(context,index){
            final id=ordered[index];
            final count=counts[id]!;
            return CheckboxListTile(
              value:selectedIds.contains(id),controlAffinity:ListTileControlAffinity.leading,
              title:Text(names[id]!),subtitle:Text('$count ${count==1?'occorrenza':'occorrenze'}${origins.containsKey(id)?' · Playlist di origine':''}'),
              onChanged:(value)=>update((){if(value==true){selectedIds.add(id);}else{selectedIds.remove(id);}}));
          })),
          const Divider(height:1),
          const SizedBox(height:12),
          const Text('Verranno rimosse tutte le occorrenze dei brani selezionati nelle playlist spuntate. Coda, riproduzione e file sul NAS restano invariati.'),
        ])),
        actions:[TextButton(onPressed:()=>Navigator.pop(dialogContext),child:const Text('Annulla')),
          FilledButton(onPressed:selectedIds.isEmpty?null:()=>Navigator.pop(dialogContext,Set<String>.of(selectedIds)),child:Text('Rimuovi (${selectedIds.length})'))]
      )));
      if(chosen==null||chosen.isEmpty||!mounted)return;
      // Only selected playlists are read again or written.
      // Check every selected snapshot before any mutation.
      for(final id in chosen){
        final fresh=obj((await n.get('getPlaylist',{'id':id}))['playlist']);
        if(val(fresh,'id')!=id||!ownsPlaylist(fresh)||val(fresh,'name','Playlist')!=names[id]||
          !samePlaylistIds(snapshots[id]!,rows(fresh['entry']).map((x)=>val(x,'id')).toList())){
          notice('Una playlist è cambiata. Nessuna modifica eseguita; riprova.');return;
        }
      }
      for(final id in chosen){
        if(!mounted)return;
        final original=snapshots[id]!;
        final fresh=obj((await n.get('getPlaylist',{'id':id}))['playlist']);
        if(val(fresh,'id')!=id||!ownsPlaylist(fresh)||val(fresh,'name','Playlist')!=names[id]||
          !samePlaylistIds(original,rows(fresh['entry']).map((x)=>val(x,'id')).toList())){
          notice('Playlist modificata durante l’operazione. $removed rimozioni confermate.');return;
        }
        final indices=playlistRemovalIndices(original,targets);
        final expected=original.where((id)=>!targets.contains(id)).toList();
        affected.add(id);invalidateHistory(4);
        await n.post('updatePlaylist',{'playlistId':id,'songIndexToRemove':indices});
        final check=obj((await n.get('getPlaylist',{'id':id}))['playlist']);
        if(val(check,'id')!=id||!samePlaylistIds(expected,rows(check['entry']).map((x)=>val(x,'id')).toList())){
          notice('Rimozione non confermata: verifica la playlist.');return;
        }
        removed+=indices.length;
        // Never change the audio queue; clear only affected provenance.
        for(final song in [...queue,...items,...songs,if(current!=null)current!]){
          if(playlistOrigins[song]?.id==id&&targets.contains(val(song,'id')))playlistOrigins[song]=null;
        }
      }
      notice('$removed occorrenze rimosse da ${chosen.length} playlist. Coda invariata.');
    }catch(_){notice('Operazione interrotta: $removed rimozioni confermate. Controlla le playlist prima di riprovare.');}
    finally{if(mounted){unawaited(saveListeningSession());setState(()=>mutating=false);if(affected.isNotEmpty&&(playlistRoot||affected.contains(playlistId)))unawaited(load());}}
  }
  bool starred(Json x)=>stars[val(x,'id')]??val(x,'starred').isNotEmpty;
  bool isFavorite(Json x,String kind)=>kind=='song'?starred(x):collectionStars['$kind:${val(x,'id')}']??val(x,'starred').isNotEmpty;
  Future<void> toggleStar(Json x,{String kind='song'}) async {
    if(mutating)return;
    final id=val(x,'id'), k='$kind:$id',was=isFavorite(x,kind);
    if(id.isEmpty||starBusy.contains(k))return;
    setState(()=>starBusy.add(k));
    try{
      final param=kind=='artist'?'artistId':kind=='album'?'albumId':'id';
      await n.get(was?'unstar':'star',{param:id});
      if(mounted){invalidateHistory(5);setState((){if(kind=='song'){stars[id]=!was;}else{collectionStars[k]=!was;}});if(kind=='song')unawaited(saveListeningSession());if(favoriteRoot&&favoriteKind==kind)unawaited(load());}
    }catch(e){notice(safeError(e));}
    finally{if(mounted)setState(()=>starBusy.remove(k));}
  }
  Widget heart(Json x,String kind,{bool compact=false})=>IconButton(
    tooltip:isFavorite(x,kind)?'Rimuovi dai preferiti':'Aggiungi ai preferiti',
    visualDensity:compact?VisualDensity.compact:VisualDensity.standard,
    onPressed:mutating||starBusy.contains('$kind:${val(x,'id')}')?null:()=>toggleStar(x,kind:kind),
    icon:Icon(isFavorite(x,kind)?Icons.favorite:Icons.favorite_border,color:isFavorite(x,kind)?amber:Colors.grey,size:19));
  String selectionLabel(int count,String kind){
    final names= switch(kind){'artist'=>['artista','artisti'],'album'=>['album','album'],'playlist'=>['playlist','playlist'],'genre'=>['genere','generi'],_=>['brano','brani']};
    return '$count ${names[count==1?0:1]}';
  }
  void selectVisible(){rowsFocus.requestFocus();setState((){selected.addAll(visible.map(indexOfItem));selecting=selected.isNotEmpty;});syncPreviewSelection();}
  Future<void> bulkStar(List<Json> targets,String kind,bool add) async {
    if(mutating)return;
    setState(()=>mutating=true);
    var done=0;
    try{
      for(final x in targets){
        final id=val(x,'id');if(id.isEmpty||isFavorite(x,kind)==add)continue;
        final param=kind=='artist'?'artistId':kind=='album'?'albumId':'id';
        await n.get(add?'star':'unstar',{param:id});
        if(!mounted)return;
        setState((){if(kind=='song'){stars[id]=add;}else{collectionStars['$kind:$id']=add;}});done++;
      }
      notice('$done preferiti aggiornati.');
    }catch(e){notice('$done preferiti aggiornati. ${safeError(e)}');}
    finally{if(mounted){setState(()=>mutating=false);if(done>0){invalidateHistory(5);if(kind=='song')unawaited(saveListeningSession());}if(favoriteRoot&&favoriteKind==kind)unawaited(load());}}
  }
  bool ownsPlaylist(Json x)=>val(x,'owner')==n.user&&val(x,'readonly')!='true';
  Future<void> deletePlaylists(List<Json> selection) async {
    if(mutating||!playlistRoot||selection.isEmpty||!selection.every(ownsPlaylist))return;
    final targets=<String,Json>{for(final x in selection)if(val(x,'id').isNotEmpty)val(x,'id'):x};
    if(targets.isEmpty||targets.length!=selection.length)return;
    setState(()=>mutating=true);
    var deleted=0;
    var confirmed=false;
    try{
      final count=targets.length;
      final names=targets.values.take(16).map((x)=>'• ${itemName(x)}').join('\n');
      final remainder=count>16?'\n… e altre ${count-16} playlist':'';
      final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(scrollable:true,
        title:Text(count==1?'Elimina playlist':'Elimina $count playlist'),
        content:Text('Eliminare definitivamente?\n\n$names$remainder\n\nI file musicali sul NAS non verranno eliminati.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Annulla')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Elimina'))]));
      if(ok!=true||!mounted)return;
      confirmed=true;
      final fresh=rows(obj((await n.get('getPlaylists'))['playlists'])['playlist']).where((p)=>!hiddenLayoutPlaylist(p,val(p,'owner'))).toList();
      final byId={for(final x in fresh)val(x,'id'):x};
      if(!mounted)return;
      for(final entry in targets.entries){
        final latest=byId[entry.key];
        if(latest==null||!ownsPlaylist(latest)||itemName(latest)!=itemName(entry.value)){
          notice('Una playlist è cambiata o non è scrivibile. Nessuna eliminazione eseguita.');return;
        }
      }
      for(final id in targets.keys){
        if(!mounted)return;
        await n.get('deletePlaylist',{'id':id});
        deleted++;
      }
      notice(deleted==1?'Playlist eliminata.':'$deleted playlist eliminate.');
    }catch(e){notice('Eliminazione interrotta: $deleted playlist confermate. Aggiorna prima di riprovare.');}
    finally{if(mounted){setState(()=>mutating=false);if(confirmed){invalidateHistory(4);unawaited(load());}}}
  }
  Future<void> editPlaylist(Json x,{required bool remove}) async {
    if(mutating||!ownsPlaylist(x))return;
    final id=val(x,'id');if(id.isEmpty)return;
    setState(()=>mutating=true);
    try{
      String? name;
      if(remove){
        final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Elimina playlist'),content:Text('Eliminare la playlist “${itemName(x)}”? I file musicali sul NAS non verranno eliminati.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Annulla')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Elimina playlist'))]));
        if(ok!=true)return;
      }else{
        final controller=TextEditingController(text:itemName(x));
        name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Rinomina playlist'),content:TextField(controller:controller,autofocus:true),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Annulla')),FilledButton(onPressed:()=>Navigator.pop(ctx,controller.text.trim()),child:const Text('Salva'))]));
        controller.dispose();
        if(name==null||name.isEmpty||name==itemName(x))return;
      }
      if(!mounted)return;
      final fresh=obj((await n.get('getPlaylist',{'id':id}))['playlist']);
      if(val(fresh,'id')!=id||!ownsPlaylist(fresh)||itemName(fresh)!=itemName(x)){notice('Playlist modificata o non scrivibile. Aggiorno l’elenco.');return;}
      if(remove){await n.get('deletePlaylist',{'id':id});notice('Playlist eliminata.');}
      else{await n.get('updatePlaylist',{'playlistId':id,'name':name!});invalidateHistory(4);notice('Playlist rinominata.');}
    }catch(e){notice(safeError(e));}
    finally{if(mounted){setState(()=>mutating=false);unawaited(load());}}
  }
  Future<void> rateItem(Json x,String kind) async {
    final id=val(x,'id');if(id.isEmpty||mutating||ratingBusy.contains(id))return;
    if(!['song','artist','album'].contains(kind))return;
    setState(()=>ratingBusy.add(id));
    try{
      final endpoint=kind=='song'?'getSong':kind=='artist'?'getArtist':'getAlbum';
      final fresh=obj((await n.get(endpoint,{'id':id}))[kind]);
      if(!mounted)return;
      if(val(fresh,'id')!=id){notice('Elemento non disponibile.');return;}
      final initial=(int.tryParse(val(fresh,'userRating'))??0).clamp(0,5).toInt();
      var score=initial;
      final result=await showDialog<int>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
        title:Text('Valuta · ${itemName(x)}'),
        content:Row(mainAxisSize:MainAxisSize.min,children:[
          for(var i=1;i<=5;i++)IconButton(tooltip:'$i stelle',onPressed:()=>refresh(()=>score=i),icon:Icon(i<=score?Icons.star:Icons.star_border,color:amber))
        ]),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Annulla')),TextButton(onPressed:()=>Navigator.pop(ctx,0),child:const Text('Rimuovi voto')),FilledButton(onPressed:()=>Navigator.pop(ctx,score),child:const Text('Salva'))]
      )));
      if(result==null||!mounted)return;
      await n.get('setRating',{'id':id,'rating':'$result'});
      if(mounted){setState(()=>ratings[id]=result);notice(result==0?'Valutazione rimossa.':'Valutazione salvata su Navidrome.');}
    }catch(e){notice(safeError(e));}
    finally{if(mounted){setState(()=>ratingBusy.remove(id));}}
  }
  int itemRating(Json x)=>ratings[val(x,'id')]??int.tryParse(val(x,'userRating'))??0;
  String ratingLabel(Json x){
    final rating=itemRating(x);
    return rating>0?'Valuta ($rating/5)':'Valuta…';
  }
  Future<void> addToQueue(List<Json> targets,String kind,{bool replace=false}) async {
    if(mutating||switching||targets.isEmpty)return;
    setState(()=>mutating=true);
    try{
      final songs=await collectSongs(targets,kind);
      if(!mounted||songs.isEmpty)return;
      // Separate map identity for every entry, including repeated tracks.
      final entries=songs.map(copyTrack).toList();
      setState((){
        if(replace){
          queue=entries;queueSelected.clear();queueAnchor=null;currentIndex=-1;
          replacementPending=current!=null;detachedNext=null;
        }else{queue=[...queue,...entries];}
      });
      unawaited(saveListeningSession(claim:true));unawaited(syncNativeMedia());notice(replace?'Coda sostituita · ${entries.length} brani.':'${entries.length} brani aggiunti alla coda.');
    }catch(e){notice(safeError(e));}
    finally{if(mounted){setState(()=>mutating=false);}}
  }
  Future<void> menu(Json x,Offset p,{String? collectionKind,bool preview=false,bool fromQueue=false}) async {
    if(mutating)return;
    // The album cover is a shortcut for selecting every track in the album.
    // Clear the local filter so the selection and menu cover the same rows.
    if(collectionKind=='album'&&albumId!=null){
      if(loading||items.isEmpty||album==null||val(x,'id')!=albumId)return;
      rowsFocus.requestFocus();
      setState((){
        debounce?.cancel();
        search.clear();
        selected..clear()..addAll(items.map(indexOfItem));
        selecting=true;
        anchor=indexOfItem(visible.first);
      });
      await menu(visible.first,p);
      return;
    }
    final fromHeader=collectionKind!=null;
    final kind=preview||fromQueue?'song':collectionKind??itemKind;
    final track=kind=='song',starable=['artist','album','song'].contains(kind);
    final artworkEditable=!kIsWeb&&(kind=='artist'||kind=='playlist'&&ownsPlaylist(x));
    // Artist headers still represent the complete discography.
    if(preview){if(!previewSongs.contains(x))return;if(!previewSelected.contains(x))previewSelect(x,previewVisible,force:true);}
    else if(fromQueue){
      if(!queue.contains(x))return;
      queueFocus.requestFocus();
      if(!queueSelected.contains(x))setState((){queueSelected.add(x);queueAnchor=x;});
    }else if(!fromHeader&&!selected.contains(indexOfItem(x)))selectRow(x,visible,forceSingle:true);
    final targets=preview?previewVisible.where(previewSelected.contains).toList():fromQueue?queue.where(queueSelected.contains).toList():fromHeader?<Json>[x]:List<Json>.of(chosen);
    if(targets.isEmpty)return;
    final multiple=targets.length>1;
    final label=fromHeader?(kind=='artist'?'intera discografia':'intero album'):selectionLabel(targets.length,kind);
    final overlay=Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice=await showMenu<String>(context:context,position:RelativeRect.fromRect(Rect.fromLTWH(p.dx,p.dy,1,1),Offset.zero&overlay.size),items:[
      PopupMenuItem(enabled:false,child:Text(label,style:const TextStyle(color:amber,fontWeight:FontWeight.w600))),
      PopupMenuItem(value:'all',child:Text('Riproduci ($label)')),
      PopupMenuItem(value:'random',child:Text('Casuale ($label)')),
      PopupMenuItem(value:'continuous',child:Text('Ripeti ($label)')),
      if(!multiple&&artworkEditable)const PopupMenuDivider(),
      if(!multiple&&artworkEditable)PopupMenuItem(value:'picture',child:Text(kind=='artist'?'Cambia foto artista…':'Cambia copertina playlist…')),
      if(!multiple&&artworkEditable)const PopupMenuItem(value:'resetPicture',child:Text('Ripristina immagine Navidrome')),
      if(!fromQueue)PopupMenuItem(value:'queue',child:Text('Aggiungi alla coda ($label)')),
      if(!fromQueue)PopupMenuItem(value:'replaceQueue',child:Text('Sostituisci coda ($label)')),
      PopupMenuItem(value:'add',child:Text('Aggiungi alla playlist ($label)')),
      if(desktop&&(track||kind=='album'))PopupMenuItem(value:'download',enabled:!downloading,child:Text('Scarica… ($label)')),
      if(starable&&!multiple)PopupMenuItem(value:'rating',child:Text(ratingLabel(x))),
      if(starable&&targets.any((e)=>!isFavorite(e,kind)))PopupMenuItem(value:'star',child:Text('Aggiungi ai preferiti ($label)')),
      if(starable&&targets.any((e)=>isFavorite(e,kind)))PopupMenuItem(value:'unstar',child:Text('Rimuovi dai preferiti ($label)')),
      if(track&&!preview&&!fromQueue&&playlistWritable)PopupMenuItem(value:'remove',child:Text('Rimuovi dalla playlist ($label)')),
      if(track)const PopupMenuItem(value:'removeMemberships',child:Text('Rimuovi dalle playlist…')),
      if(fromQueue)PopupMenuItem(value:'removeQueue',child:Text('Rimuovi dalla coda ($label)')),
      if(!fromHeader&&!track&&!multiple)const PopupMenuItem(value:'open',child:Text('Apri')),
      if(track&&!multiple)const PopupMenuItem(value:'album',child:Text('Vai all’album')),
      if(track&&!multiple)const PopupMenuItem(value:'artist',child:Text('Vai all’artista')),
      if(kind=='playlist'&&!multiple&&ownsPlaylist(x))const PopupMenuItem(value:'renamePlaylist',child:Text('Rinomina playlist…')),
      if(kind=='playlist'&&targets.every(ownsPlaylist))PopupMenuItem(value:'deletePlaylist',child:Text(multiple?'Elimina ${targets.length} playlist…':'Elimina playlist…')),
      if(!fromHeader)const PopupMenuDivider(),
      if(!fromHeader)const PopupMenuItem(value:'selectAll',child:Text('Seleziona tutti visibili')),
      if(!fromHeader)const PopupMenuItem(value:'clear',child:Text('Deseleziona tutto'))
    ]);
    if(!mounted||choice==null)return;
    switch(choice){
      case 'all':case 'random':case 'continuous':
        if(fromQueue&&choice=='all'&&!multiple){final i=queue.indexOf(targets.first);if(i>=0)await playAt(i);}else if(!fromQueue&&track&&choice=='all'&&!multiple){await playSingleTrack(targets.first);}else{await playSelected(targets,kind,mode:choice);}break;
      case 'picture':await changeArtwork(x,kind);break;
      case 'resetPicture':await changeArtwork(x,kind,remove:true);break;
      case 'add':await addToPlaylist(targets,collectionKind:kind,clearLibrarySelection:!preview&&!fromQueue);break;
      case 'download':unawaited(downloadSelected(targets,kind));break;
      case 'queue':await addToQueue(targets,kind);break;
      case 'replaceQueue':await addToQueue(targets,kind,replace:true);break;
      case 'rating':await rateItem(x,kind);break;
      case 'star':await bulkStar(targets,kind,true);break;
      case 'unstar':await bulkStar(targets,kind,false);break;
      case 'remove':await removeSongs(targets);break;
      case 'removeQueue':await removeQueueItems(Set<Json>.identity()..addAll(targets));break;
      case 'removeMemberships':await removeFromPlaylists(targets);break;
      case 'open':openItem(x);break;
      case 'album':await openAlbumLink(x);break;
      case 'artist':await openArtistLink(x,kind:'song');break;
      case 'renamePlaylist':await editPlaylist(x,remove:false);break;
      case 'deletePlaylist':await deletePlaylists(targets);break;
      case 'selectAll':if(preview){previewSelectAll(previewVisible,true);}else if(fromQueue){setState(()=>queueSelected.addAll(queue));}else{selectVisible();}break;
      case 'clear':if(preview){clearPreviewSelection();}else if(fromQueue){clearQueueSelection();}else{endSelection();}break;
    }
  }
  Widget moreButton(Json x,{String? collectionKind,bool preview=false,bool fromQueue=false})=>Builder(builder:(context)=>IconButton(tooltip:'Altre azioni',icon:const Icon(Icons.more_horiz),onPressed:mutating?null:(){final box=context.findRenderObject() as RenderBox;menu(x,box.localToGlobal(Offset(0,box.size.height)),collectionKind:collectionKind,preview:preview,fromQueue:fromQueue);}));
  Widget art(Json x,{double? size}){
    final id=val(x,'coverArt');
    final fallback=Container(color:panel,alignment:Alignment.center,child:Icon(Icons.album_outlined,size:size==null?48:24,color:Colors.grey));
    final Widget child=id.isEmpty?fallback:Image.network(n.url('getCoverArt',{'id':id,'size':size==null||size>=160?'500':'120'}).toString(),key:ValueKey(artworkRevision),cacheWidth:size==null||size>=160?500:120,headers:kIsWeb?null:const {'Cache-Control':'no-cache'},fit:BoxFit.cover,errorBuilder:(_,_,_)=>fallback);
    return ClipRRect(borderRadius:BorderRadius.circular(9),child:SizedBox(width:size,height:size,child:child));
  }
  Widget link(String label,VoidCallback action,{TextStyle? style})=>_HoverLink(label:label,action:action,style:style);
  String artistCount(Json x)=>val(x,'albumCount').isEmpty?'':'${val(x,'albumCount')} album';
  String countText(Json x,String key)=>val(x,key).isEmpty?'–':val(x,key);
  String durationText(Json x)=>int.tryParse(val(x,'duration'))==null?'–':clock(Duration(seconds:int.parse(val(x,'duration'))));
  String dateText(Json x,String key){final d=DateTime.tryParse(val(x,key));return d==null?'–':'${d.day.toString().padLeft(2,'0')}/${d.month.toString().padLeft(2,'0')}/${d.year}';}
  Widget collectionArt(Json x,{double? size}){
    if(!genreRoot&&(!playlistRoot||val(x,'coverArt').isNotEmpty))return art(x,size:size);
    const colors=[Color(0xff46342c),Color(0xff293c42),Color(0xff343347),Color(0xff374236),Color(0xff48343c)];
    final color=colors[itemName(x).codeUnits.fold<int>(0,(a,b)=>a+b)%colors.length];
    final name=itemName(x).toLowerCase();
    final icon=playlistRoot?Icons.queue_music: name.contains('rock')||name.contains('metal')||name.contains('guitar')?Icons.electric_bolt:name.contains('classic')?Icons.piano: name.contains('electro')||name.contains('dance')?Icons.graphic_eq:Icons.music_note;
    return Container(width:size,height:size,decoration:BoxDecoration(borderRadius:BorderRadius.circular(9),gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[color,const Color(0xff202328)])),alignment:Alignment.center,child:Icon(icon,color:amber,size:size==null?48:24));
  }
  Widget rowCheck(Json x)=>Checkbox(value:selected.contains(indexOfItem(x)),semanticLabel:'Seleziona ${itemName(x)}',onChanged:mutating?null:(_){if(HardwareKeyboard.instance.isShiftPressed){selectRow(x,visible);}else{toggleSelection(x);}});
  List<Json> coverPlaybackSelection(Json clicked)=>itemKind=='album'?clickedFirst(clicked,chosen):[clicked];
  Widget coverGrid(List<Json> list)=>LayoutBuilder(builder:(_,constraints){
    final width=max(1.0,constraints.maxWidth-40);
    final tile=min(width,coverTile);
    gridColumns=max(1,((width+16)/(tile+16)).floor());
    final extra=max(0.0,width-tile*gridColumns-16*(gridColumns-1));
    final height=tile+(artistRoot?64:78);
    gridRowHeight=height+20;
    return GridView.builder(controller:gridScroll,padding:EdgeInsets.fromLTRB(20,8,20+extra,20),
      gridDelegate:SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount:gridColumns,crossAxisSpacing:16,mainAxisSpacing:20,mainAxisExtent:height),
      itemCount:list.length,itemBuilder:(_,i){
      final x=list[i], active=selected.contains(indexOfItem(list[i]));
      return GestureDetector(onSecondaryTapDown:(d)=>menu(x,d.globalPosition),child:InkWell(onTap:mutating?null:()=>tapCover(x,list),onDoubleTap:(itemKind=='album'||itemKind=='artist'||itemKind=='genre'||itemKind=='playlist')?null:()=>activateRow(x,list),onLongPress:()=>selectRow(x,list,forceSingle:true),borderRadius:BorderRadius.circular(10),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        SizedBox(height:tile,width:tile,child:CoverFocus(key:ObjectKey(x),selected:active,play:mutating||switching?null:()=>playSelected(coverPlaybackSelection(x),itemKind),random:mutating||switching?null:()=>playSelected(coverPlaybackSelection(x),itemKind,mode:'random'),child:Stack(fit:StackFit.expand,children:[
          collectionArt(x),
          if(itemKind=='album'||itemKind=='artist'||itemKind=='genre'||itemKind=='playlist'||selecting||active)Positioned(left:4,top:4,child:Material(color:const Color(0xdd15171b),borderRadius:BorderRadius.circular(6),child:rowCheck(x))),
          if(canStar)Positioned(right:4,top:4,child:Material(color:const Color(0xcc15171b),shape:const CircleBorder(),child:heart(x,itemKind,compact:true))),

        ]))),
        const SizedBox(height:8),Text(itemName(x),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontWeight:FontWeight.w600,fontSize:15,color:active?amber:null)),
        if(artistRoot)Text(artistCount(x),style:const TextStyle(color:Colors.grey,fontSize:13)),
        if(genreRoot)Text('${countText(x,'albumCount')} album · ${countText(x,'songCount')} brani',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.grey,fontSize:12)),
        if(playlistRoot)Text('${countText(x,'songCount')} brani · ${durationText(x)}',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.grey,fontSize:12)),
        if(!artistRoot&&!genreRoot&&!playlistRoot)link(val(x,'artist'),()=>openArtistLink(x,kind:tracks?'song':'album'),style:const TextStyle(color:Colors.grey,fontSize:13)),
        if(!artistRoot&&!genreRoot&&!playlistRoot&&yearText(x).isNotEmpty)Text(yearText(x),style:const TextStyle(color:Colors.grey,fontSize:12))
      ])));
    });
  });
  Widget selectAllCheck(List<Json> list)=>Checkbox(semanticLabel:'Seleziona tutti visibili',value:list.isNotEmpty&&selected.length>=list.length&&list.every((x)=>selected.contains(indexOfItem(x))),onChanged:mutating?null:(v){rowsFocus.requestFocus();setState((){if(v==true){selected.addAll(list.map(indexOfItem));}else{selected.removeAll(list.map(indexOfItem));}selecting=selected.isNotEmpty;});syncPreviewSelection();});
  String get orderSummary{
    final r=activeRules;if(r.isEmpty)return 'Ordina';
    final extra=r.length>1?' +${r.length-1}':'';
    return '${fields[r.first.key]??r.first.key} ${r.first.ascending?'↑':'↓'}$extra';
  }
  double minColumn(String key)=>switch(key){
    'track'=>140,'duration'=>88,'playCount'=>130,'format'=>92,'year'=>70,
    'albumCount'||'songCount'=>85,'created'||'played'=>116,_=>110
  };
  String columnValue(Json x,String key)=>switch(key){
    'name'=>itemName(x),'year'=>yearText(x).isEmpty?'–':yearText(x),'genre'=>genreText(x).isEmpty?'–':genreText(x),'duration'=>durationText(x),
    'format'=>quality(x),'playCount'=>'${playCount(x)}',
    'created'||'played'=>dateText(x,key),'track'=>discTrackLabel(x),
    'albumCount'||'songCount'=>countText(x,key),_=>val(x,key)
  };
  Widget resizeDivider({required bool horizontal,required void Function(double) onDelta}){
    return MouseRegion(cursor:horizontal?SystemMouseCursors.resizeColumn:SystemMouseCursors.resizeRow,
      child:GestureDetector(behavior:HitTestBehavior.opaque,
        onHorizontalDragUpdate:horizontal?(d)=>onDelta(d.delta.dx):null,
        onVerticalDragUpdate:horizontal?null:(d)=>onDelta(d.delta.dy),
        onHorizontalDragEnd:horizontal?(_)=>unawaited(savePreferences()):null,
        onVerticalDragEnd:horizontal?null:(_)=>unawaited(savePreferences()),
        child:horizontal?const SizedBox(width:8,child:Center(child:VerticalDivider(width:1,color:Color(0xff43464c)))):const SizedBox(height:12,child:Center(child:Icon(Icons.drag_handle,size:16,color:Colors.grey)))));
  }
  Widget tableFrame(BoxConstraints c,String table,Map<String,int> weights,double fixed,Widget Function(Map<String,double>,double,Widget Function(List<Widget>)) builder){
    final available=max(0.0,c.maxWidth-fixed);
    final weight=weights.values.fold<int>(0,(a,b)=>a+b);
    final saved=columnSizes[table]??const <String,double>{};
    final preferred=<String,double>{
      for(final entry in weights.entries)entry.key:
        (saved[entry.key]??max(minColumn(entry.key),available*entry.value/weight)).clamp(minColumn(entry.key),1200.0).toDouble()
    };
    final floors=<String,double>{for(final key in weights.keys)key: switch(key){
      'title'||'name'=>110.0,'artist'||'album'||'genre'=>75.0,'track'=>92.0,'playCount'=>78.0,_=>56.0
    }};
    final widths=responsiveWidths(preferred,floors,available);
    final used=widths.values.fold<double>(0,(a,b)=>a+b);
    final extent=max(0.0,used-available);
    final offset=(tableOffsets[table]??0).clamp(0.0,extent).toDouble();
    Widget columns(List<Widget> cells)=>Expanded(child:ClipRect(child:OverflowBox(
      alignment:Alignment.centerLeft,minWidth:max(available,used),maxWidth:max(available,used),
      child:Transform.translate(offset:Offset(-offset,0),child:Row(children:cells)))));
    return Column(children:[
      Expanded(child:builder(widths,max(0.0,available-used),columns)),
      if(extent>.1)SizedBox(height:24,child:Slider(value:offset,max:extent,
        semanticFormatterCallback:(v)=>'Scorrimento orizzontale ${(100*v/extent).round()}%',
        onChanged:(v)=>setState(()=>tableOffsets[table]=v)))
    ]);
  }
  void setColumnWidth(String table,Map<String,double> widths,String key,double width){
    setState((){
      final next=columnSizes.putIfAbsent(table,()=> <String,double>{});
      next[key]=width.clamp(minColumn(key),1200.0).toDouble();
    });
  }
  void fitColumn(String table,Map<String,double> widths,String key,String label,List<Json> list,ScrollController scroll,double rowHeight,double height){
    final style=Theme.of(context).textTheme.bodyMedium??const TextStyle(fontSize:14);
    final painter=TextPainter(textDirection:TextDirection.ltr,maxLines:1);
    double measure(String text,{bool bold=false}){
      painter.text=TextSpan(text:text,style:bold?style.copyWith(fontWeight:FontWeight.w600):style);painter.layout();return painter.width;
    }
    var w=measure(label+' ↑ 1',bold:true);
    final start=(scroll.hasClients?scroll.offset~/rowHeight:0).clamp(0,list.length).toInt();
    final count=max(1,(height/rowHeight).ceil());
    for(final x in list.skip(start).take(count)){w=max(w,measure(columnValue(x,key)));}
    painter.dispose();
    setColumnWidth(table,widths,key,w+30);unawaited(savePreferences());
  }
  Widget sizedHeader(String label,String key,Map<String,double> widths,String table,List<Json> list,ScrollController scroll,double extent,double height,{bool preview=false}){
    final rules=preview?previewRules:activeRules;
    final i=rules.indexWhere((r)=>r.key==key);
    final indicator=i<0?'':' ${rules[i].ascending?'↑':'↓'}${rules.length>1?' ${i+1}':''}';
    return SizedBox(width:widths[key]!,child:Stack(children:[
      Positioned.fill(child:InkWell(onTap:()=>orderTracks(key,preview:preview),child:Padding(padding:const EdgeInsets.fromLTRB(8,10,12,10),child:Align(alignment:Alignment.centerLeft,child:Tooltip(message:label,child:Text('$label$indicator',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontWeight:FontWeight.w600))))))),
      Positioned(right:0,top:0,bottom:0,child:MouseRegion(cursor:SystemMouseCursors.resizeColumn,child:GestureDetector(behavior:HitTestBehavior.opaque,
        onHorizontalDragUpdate:(d)=>setColumnWidth(table,widths,key,(columnSizes[table]?[key]??widths[key]!)+d.delta.dx),
        onHorizontalDragEnd:(_)=>unawaited(savePreferences()),
        onDoubleTap:()=>fitColumn(table,widths,key,label,list,scroll,extent,height),
        child:const SizedBox(width:10,child:Center(child:VerticalDivider(width:1,color:Color(0xff52555b)))))))
    ]));
  }
  Widget sizedCell(String label,String key,Map<String,double> widths,{VoidCallback? action,Color? color})=>SizedBox(width:widths[key]!,child:Padding(padding:const EdgeInsets.symmetric(horizontal:8),child:action==null?Text(label,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color)):link(label,action,style:TextStyle(color:color))));
  Widget listView(List<Json> list)=>LayoutBuilder(builder:(_,c){
    final albumList=!artistRoot&&!genreRoot&&!playlistRoot;
    final weights=<String,int>{'name':5,
      if(albumList)'artist':3,if(albumList)'year':1,
      if(artistRoot||genreRoot)'albumCount':2,
      if(genreRoot||playlistRoot||albumList)'songCount':2,
      if(playlistRoot||albumList)'duration':2,
      if(albumList&&(section==7||section==8))(section==7?'created':'played'):2
    };
    final table='collection:$scope';
    final fixed=92.0+(canStar?42:0);
    return tableFrame(c,table,weights,fixed,(widths,gap,columns){
      Widget cell(Json x,String key,{VoidCallback? action,Color? color})=>sizedCell(columnValue(x,key),key,widths,action:action,color:color);
      return Column(children:[
        Container(height:44,color:const Color(0xff24262b),child:Row(children:[
          SizedBox(width:44,child:selectAllCheck(list)),const SizedBox(width:48),
          columns([for(final key in weights.keys)sizedHeader(key=='name'?(fields[key]??'Nome'):key=='created'?'Aggiunto':key=='played'?'Riprodotto':fields[key]??key,key,widths,table,list,listScroll,56,c.maxHeight),SizedBox(width:gap)]),
          if(canStar)const SizedBox(width:42)
        ])),
        Expanded(child:ListView.builder(controller:listScroll,itemExtent:56,itemCount:list.length,itemBuilder:(_,i){
          final x=list[i],active=selected.contains(indexOfItem(x));
          return GestureDetector(onSecondaryTapDown:(d)=>menu(x,d.globalPosition),child:Material(color:active?const Color(0xff382d27):i.isEven?Colors.transparent:const Color(0xff23252a),child:InkWell(onTap:mutating?null:()=>tapCover(x,list),onDoubleTap:(itemKind=='album'||itemKind=='artist'||itemKind=='genre'||itemKind=='playlist')?null:()=>activateRow(x,list),onLongPress:()=>selectRow(x,list,forceSingle:true),child:Row(children:[
            SizedBox(width:44,child:rowCheck(x)),SizedBox(width:48,child:Center(child:collectionArt(x,size:40))),
            columns([for(final key in weights.keys)cell(x,key,action:key=='artist'?()=>openArtistLink(x,kind:'album'):null,color:key=='name'?(active?amber:null):key=='artist'?null:Colors.grey),SizedBox(width:gap)]),
            if(canStar)SizedBox(width:42,child:heart(x,itemKind,compact:true))
          ]))));
        }))
      ]);
    });
  });
  Widget alphabet(List<Json> list,bool grid){
    final indices=<String,int>{};
    String? last;
    for(var i=0;i<list.length;i++){
      final letter=initial(list[i]);
      if(letter!=last){indices.putIfAbsent(letter,()=>i);last=letter;}
    }
    return SizedBox(width:30,child:ListView(padding:const EdgeInsets.symmetric(vertical:6),children:[
      for(final letter in '#ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split(''))
        InkWell(onTap:!indices.containsKey(letter)?null:(){
          final c=grid?gridScroll:listScroll;
          if(!c.hasClients)return;
          final i=indices[letter]!;
          final pos=grid?(i~/gridColumns)*gridRowHeight:56.0*i;
          c.jumpTo(pos.clamp(0.0,c.position.maxScrollExtent).toDouble());
        },child:Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Text(letter,textAlign:TextAlign.center,style:TextStyle(color:indices.containsKey(letter)?amber:Colors.white24,fontSize:11,fontWeight:FontWeight.w600))))
    ]));
  }
  void orderTracks(String key,{bool preview=false}){
    if(mutating||!(preview?orderFields:fields).containsKey(key))return;
    final old=preview?previewRules:activeRules;
    setState(()=>savedOrders[preview?'albumDetail':scope]=[OrderRule(key,old.isEmpty||old.first.key!=key||!old.first.ascending)]);
    unawaited(savePreferences());if(!preview&&more&&!loadingMore&&!loading)unawaited(completeTrackSort());
  }
  Future<void> completeTrackSort() async {
    if(loadingMore||loading||!more)return;
    final g=generation,q=search.text.trim(),s=section;
    final seen=items.map((x)=>val(x,'id')).toSet();
    setState(()=>loadingMore=true);
    try{
      var off=offset;
      while(mounted&&g==generation&&more){
        final chunk=s==3?rows(obj((await n.get('search3',{'query':q,'artistCount':'0','albumCount':'0','songCount':'$pageSize','songOffset':'$off'}))['searchResult3'])['song']):
          s==7||s==8?rows(obj((await n.get('getAlbumList2',{'type':s==7?'newest':'recent','size':'$pageSize','offset':'$off'}))['albumList2'])['album']):
          rows(obj((await n.get('search3',{'query':q,'artistCount':'0','albumCount':'$pageSize','albumOffset':'$off','songCount':'0'}))['searchResult3'])['album']);
        if(!mounted||g!=generation)return;
        final fresh=chunk.where((x)=>seen.add(val(x,'id'))).toList();
        off+=chunk.length;
        setState((){
          items=[...items,...fresh];offset=off;more=chunk.length==pageSize&&fresh.isNotEmpty;
          for(final x in fresh){if(s==3){stars[val(x,'id')]=val(x,'starred').isNotEmpty;}else{collectionStars['album:${val(x,'id')}']=val(x,'starred').isNotEmpty;}}
        });
      }
    }catch(e){if(mounted&&g==generation)notice('Ordinamento parziale: ${safeError(e)}');}
    finally{if(mounted&&g==generation)setState(()=>loadingMore=false);}
  }
  String quality(Json x){
    final format=val(x,'suffix').toUpperCase(), codec=val(x,'codec').toLowerCase(),content=val(x,'contentType').toLowerCase();
    if(['FLAC','ALAC','APE','WV'].contains(format)||codec=='alac'||content.contains('alac')||content.contains('flac'))return 'Lossless';
    return format.isEmpty?'–':format;
  }
  Widget trackTableLayout(List<Json> list,{bool preview=false})=>LayoutBuilder(builder:(_,c){
    final albumMode=preview||albumId!=null;
    final scroll=preview?previewScroll:listScroll;
    final multiPreview=preview&&previewAlbums.length>1;
    final table=multiPreview?'tracks:multi-album':albumMode?'tracks:album':'tracks:$scope';
    final weights=<String,int>{'track':1,'title':5,if(!albumMode)'artist':3,if(!albumMode||multiPreview)'album':4,if(!albumMode)'year':1,if(!albumMode)'genre':2,if(albumMode)'format':2,'duration':2,'playCount':2};
    const labels={'track':'Disco / traccia','title':'Titolo','artist':'Artista','album':'Album','year':'Anno','genre':'Genere','format':'Formato','duration':'Durata','playCount':'Riproduzioni'};
    bool checked(Json x)=>preview?previewSelected.contains(x):selected.contains(indexOfItem(x));
    return tableFrame(c,table,weights,albumMode?86.0:132.0,(widths,gap,columns){
      return Column(children:[
        Container(height:44,color:const Color(0xff24262b),child:Row(children:[
          SizedBox(width:44,child:Checkbox(semanticLabel:'Seleziona tutti i brani visibili',value:list.isNotEmpty&&(preview?previewSelected.length:selected.length)>=list.length&&list.every(checked),onChanged:mutating?null:(v){
            if(preview){previewSelectAll(list,v==true);return;}
            rowsFocus.requestFocus();setState((){if(v==true){selected.addAll(list.map(indexOfItem));}else{selected.removeAll(list.map(indexOfItem));}selecting=selected.isNotEmpty;});
          })),
          if(!albumMode)const SizedBox(width:46),
          columns([for(final key in weights.keys)sizedHeader(labels[key]!,key,widths,table,list,scroll,44,c.maxHeight,preview:preview),SizedBox(width:gap)]),
          const SizedBox(width:42)
        ])),
        Expanded(child:ListView.builder(controller:scroll,itemExtent:44,itemCount:list.length,itemBuilder:(_,i){
          final x=list[i];final active=val(current??{},'id')==val(x,'id');
          return GestureDetector(onSecondaryTapDown:(d)=>menu(x,d.globalPosition,preview:preview),child:Material(color:checked(x)?const Color(0xff382d27):i.isEven?Colors.transparent:const Color(0xff23252a),child:InkWell(
            onTap:mutating||switching?null:(){(preview?previewFocus:rowsFocus).requestFocus();unawaited(playSingleTrack(x));},
            onLongPress:(){if(preview){previewSelect(x,list,force:true);}else{selectRow(x,list,forceSingle:true);}},
            child:Row(children:[
              SizedBox(width:44,child:preview?Checkbox(value:checked(x),semanticLabel:'Seleziona ${itemName(x)}',onChanged:mutating?null:(_)=>previewSelect(x,list)):rowCheck(x)),
              if(!albumMode)SizedBox(width:46,child:Center(child:art(x,size:34))),
              columns([for(final key in weights.keys)sizedCell(columnValue(x,key),key,widths,color:key=='title'?(active?amber:null):key=='artist'||key=='album'?null:Colors.grey),SizedBox(width:gap)]),
              SizedBox(width:42,child:heart(x,'song',compact:true))
            ]))));
        }))
      ]);
    });
  });
  Widget libraryRows(List<Json> list,bool grid)=>LayoutBuilder(builder:(_,c){
    final main=Row(children:[
      Expanded(child:tracks?trackTableLayout(list):grid?coverGrid(list):listView(list)),
      if(alphaView)alphabet(list,grid)
    ]);
    final show=previewAvailable&&previewAlbums.isNotEmpty&&c.maxHeight>=230;
    final space=max(0.0,c.maxHeight-12);
    final bottom=(space*previewFraction).clamp(min(112.0,space*.6),max(min(112.0,space*.6),space-60)).toDouble();
    return Column(children:[
      Expanded(child:main),
      if(show)resizeDivider(horizontal:false,onDelta:(d)=>setState(()=>previewFraction=(previewFraction-d/space).clamp(.25,.75).toDouble())),
      if(show)SizedBox(height:bottom,child:albumPreviewPanel())
    ]);
  });
  Widget albumPreviewPanel(){
    final record=previewAlbums.values.first;
    final multiple=previewAlbums.length>1;
    final list=previewVisible;
    final ready=!previewLoading&&previewFailures.isEmpty;
    final status=previewLoading?' · Caricamento…':previewFailures.isNotEmpty?' · ${previewFailures.length} album non caricati':'';
    return Focus(focusNode:previewFocus,onKeyEvent:handlePreviewKeys,child:ColoredBox(color:const Color(0xff202328),child:Column(children:[
      SizedBox(height:44,child:Row(children:[
        const SizedBox(width:10),if(multiple)const Icon(Icons.album_outlined,size:32,color:amber) else art(record,size:32),const SizedBox(width:8),
        Expanded(child:Text('${multiple?'${previewAlbums.length} album':itemName(record)} · ${list.length} brani$status',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontWeight:FontWeight.w600,color:amber))),
        if(previewSelected.isNotEmpty)TextButton(onPressed:clearPreviewSelection,child:Text('${previewSelected.length} ${previewSelected.length==1?'selezione':'selezioni'} ×',style:const TextStyle(fontSize:11))),
        IconButton(constraints:const BoxConstraints.tightFor(width:36,height:38),padding:EdgeInsets.zero,tooltip:'Ordina brani',onPressed:mutating?null:()=>customSortDialog(preview:true),icon:const Icon(Icons.sort,size:19)),
        IconButton(constraints:const BoxConstraints.tightFor(width:36,height:38),padding:EdgeInsets.zero,tooltip:'Riproduci album selezionati',onPressed:mutating||switching||!ready||list.isEmpty?null:()=>playSelected(list,'song'),icon:const Icon(Icons.play_arrow,size:20)),
        IconButton(constraints:const BoxConstraints.tightFor(width:36,height:38),padding:EdgeInsets.zero,tooltip:'Casuale album selezionati',onPressed:mutating||switching||!ready||list.isEmpty?null:()=>playSelected(list,'song',mode:'random'),icon:const Icon(Icons.shuffle,size:19)),
        if(!multiple)IconButton(constraints:const BoxConstraints.tightFor(width:36,height:38),padding:EdgeInsets.zero,tooltip:'Apri album',onPressed:mutating?null:()=>openItem(record),icon:const Icon(Icons.open_in_new,size:18)),
        IconButton(constraints:const BoxConstraints.tightFor(width:36,height:38),padding:EdgeInsets.zero,tooltip:'Chiudi anteprima',onPressed:closePreview,icon:const Icon(Icons.close))
      ])),
      if(list.isNotEmpty)Expanded(child:trackTableLayout(list,preview:true))
      else if(previewLoading)const Expanded(child:Center(child:CircularProgressIndicator()))
      else if(previewFailures.isNotEmpty)Expanded(child:Center(child:Text('Impossibile caricare: ${previewFailures.values.first}',maxLines:2,overflow:TextOverflow.ellipsis)))
      else const Expanded(child:Center(child:Text('Nessun brano')))
    ])));
  }
  Future<void> playAll(String mode) async {
    if(mutating||switching)return;
    setState(()=>mutating=true);
    try{
      final result=List<Json>.of(visible);
      if(section==3&&!detailOpen&&more){
        final q=search.text.trim();final seen=items.map((x)=>val(x,'id')).toSet();
        for(var off=offset;;off+=pageSize){
          if(!mounted)return;
          final chunk=rows(obj((await n.get('search3',{'query':q,'artistCount':'0','albumCount':'0','songCount':'$pageSize','songOffset':'$off'}))['searchResult3'])['song']);
          final fresh=chunk.where((x)=>seen.add(val(x,'id'))).toList();result.addAll(fresh);
          if(chunk.length<pageSize||fresh.isEmpty)break;
        }
      }
      if(!mounted||result.isEmpty)return;
      sortTracks(result);
      if(mode=='random')result.shuffle();
      setState(()=>shuffle=mode=='random');
      await startQueue(result,0);notice('${result.length} brani in coda');
    }catch(e){notice(safeError(e));}
    finally{if(mounted)setState(()=>mutating=false);}
  }
  void toggleSearch(){
    if(mutating)return;
    setState(()=>searchOpen=!searchOpen);
    if(searchOpen){WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)focus.requestFocus();});}
    else{search.clear();endSelection();if(serverSearch)load();else setState((){});}
  }
  void resetTrackOrder(){setState(()=>savedOrders[scope]=[]);unawaited(savePreferences());}
  Future<void> customSortDialog({bool preview=false}) async {
    if(mutating)return;
    final allowed=preview?orderFields:fields;
    final targetScope=preview?'albumDetail':scope;
    final draft=(preview?previewRules:activeRules).where((r)=>allowed.containsKey(r.key)).toList();
    final keys=<String?>[for(var i=0;i<4;i++)i<draft.length?draft[i].key:null];
    final asc=<bool>[for(var i=0;i<4;i++)i<draft.length?draft[i].ascending:true];
    final result=await showDialog<List<OrderRule>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
      title:const Text('Ordinamento'),
      content:SizedBox(width:460,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        for(var i=0;i<4;i++)Padding(padding:const EdgeInsets.only(bottom:10),child:Row(children:[
          SizedBox(width:25,child:Text('${i+1}.',style:const TextStyle(color:Colors.grey))),
          Expanded(child:DropdownButtonFormField<String>(key:ValueKey('sort-$i-${keys[i]}'),initialValue:keys[i]??'',decoration:const InputDecoration(isDense:true),
            items:[const DropdownMenuItem(value:'',child:Text('Nessuno')),for(final e in allowed.entries)if(keys[i]==e.key||!keys.contains(e.key))DropdownMenuItem(value:e.key,child:Text(e.value))],
            onChanged:(v)=>refresh(()=>keys[i]=v==null||v.isEmpty?null:v))),
          const SizedBox(width:10),
          IconButton(tooltip:asc[i]?'Crescente':'Decrescente',onPressed:keys[i]==null?null:()=>refresh(()=>asc[i]=!asc[i]),icon:Icon(asc[i]?Icons.arrow_upward:Icons.arrow_downward,color:amber))
        ])),
        const Text('I criteri vengono applicati dall’alto verso il basso. I dati sul NAS non cambiano.',style:TextStyle(color:Colors.grey,fontSize:12))
      ]))),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Annulla')),TextButton(onPressed:()=>Navigator.pop(ctx,<OrderRule>[]),child:const Text('Ordine originale')),FilledButton(onPressed:()=>Navigator.pop(ctx,[for(var i=0;i<4;i++)if(keys[i]!=null)OrderRule(keys[i]!,asc[i])]),child:const Text('Applica'))]
    )));
    if(result==null||!mounted)return;
    setState(()=>savedOrders[targetScope]=result);unawaited(savePreferences());
    if(!preview&&more&&!loadingMore&&!loading&&result.isNotEmpty)unawaited(completeTrackSort());
  }
  Future<void> savePlaylistOrder() async {
    if(!playlistWritable||mutating||search.text.trim().isNotEmpty||activeRules.isEmpty||items.isEmpty)return;
    final id=playlistId!;
    final original=items.map((x)=>val(x,'id')).toList();
    final ordered=visible.map((x)=>val(x,'id')).toList();
    bool same(List<String> a,List<String> b)=>a.length==b.length&&List.generate(a.length,(i)=>a[i]==b[i]).every((v)=>v);
    if(ordered.length!=original.length||ordered.any((x)=>x.isEmpty)||!same(List<String>.of(original)..sort(),List<String>.of(ordered)..sort()))return;
    if(same(original,ordered)){notice('La playlist è già in questo ordine.');return;}
    setState(()=>mutating=true);
    try{
      final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Salva ordine playlist'),content:Text('Salvare sul server il nuovo ordine di tutti i ${ordered.length} brani? Nessun brano verrà aggiunto o eliminato.'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Annulla')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Salva ordine'))]));
      if(ok!=true)return;
      final fresh=obj((await n.get('getPlaylist',{'id':id}))['playlist']);
      if(val(fresh,'id')!=id||val(fresh,'readonly')=='true'||!same(original,rows(fresh['entry']).map((x)=>val(x,'id')).toList())){notice('La playlist è cambiata o è di sola lettura. Ricarico senza modificare.');return;}
      await n.post('createPlaylist',{'playlistId':id,'songId':ordered});invalidateHistory(4);
      final check=obj((await n.get('getPlaylist',{'id':id}))['playlist']);
      if(same(ordered,rows(check['entry']).map((x)=>val(x,'id')).toList())){notice('Ordine della playlist salvato.');setState(()=>savedOrders[scope]=[]);unawaited(savePreferences());}
      else{notice('Il server non ha confermato il nuovo ordine. Controlla la playlist.');}
    }catch(e){notice('Salvataggio non confermato. Controlla la playlist prima di riprovare.');}
    finally{if(mounted){setState(()=>mutating=false);unawaited(load());}}
  }
  Widget detailHeader(){
    final record=album??artistInfo;
    if(record==null)return const SizedBox.shrink();
    final isArtist=album==null,kind=isArtist?'artist':'album';
    final duration=int.tryParse(val(record,'duration'))??items.fold<int>(0,(sum,x)=>sum+(int.tryParse(val(x,'duration'))??0));
    final facts=isArtist?[artistCount(record).isEmpty?'${items.length} album':artistCount(record)]:[
      if(yearText(record).isNotEmpty)yearText(record),
      if(val(record,'genre').isNotEmpty)val(record,'genre'),
      if(val(record,'recordLabel').isNotEmpty&&record['recordLabel'] is String)val(record,'recordLabel'),
      '${items.length} brani',if(duration>0)'${duration~/60} min'
    ];
    return LayoutBuilder(builder:(_,constraints){
      final side=min(220.0,min(max(88.0,MediaQuery.sizeOf(context).height*.29),max(88.0,constraints.maxWidth*.32)));
      return GestureDetector(behavior:HitTestBehavior.opaque,onSecondaryTapDown:mutating?null:(d)=>menu(record,d.globalPosition,collectionKind:kind),child:Container(margin:const EdgeInsets.fromLTRB(20,0,20,12),padding:const EdgeInsets.all(14),decoration:BoxDecoration(
        borderRadius:BorderRadius.circular(14),gradient:const LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[Color(0xff38271f),Color(0xff202328),Color(0xff191b20)])),
        child:Row(crossAxisAlignment:CrossAxisAlignment.center,children:[
          art(record,size:side),const SizedBox(width:18),
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
            Text(itemName(record).isEmpty?heading:itemName(record),maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(fontWeight:FontWeight.bold,fontSize:side>=170?28:20)),
            if(!isArtist)link(val(record,'artist'),()=>openArtistLink(record,kind:'album'),style:const TextStyle(fontSize:16,color:Colors.grey,fontWeight:FontWeight.w600)),
            const SizedBox(height:8),Text(facts.join('  ·  '),maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.grey)),
            const SizedBox(height:12),Wrap(spacing:8,runSpacing:6,crossAxisAlignment:WrapCrossAlignment.center,children:[
              FilledButton.icon(onPressed:mutating||items.isEmpty?null:()=>isArtist?playSelected(visible,'album'):playSelected(visible,'song'),icon:const Icon(Icons.play_arrow,size:18),label:const Text('Riproduci')),
              OutlinedButton.icon(onPressed:mutating||items.isEmpty?null:()=>isArtist?playSelected(visible,'album',mode:'random'):playSelected(visible,'song',mode:'random'),icon:const Icon(Icons.shuffle,size:18),label:const Text('Casuale')),
              heart(record,kind),IconButton(tooltip:ratingLabel(record),onPressed:mutating?null:()=>rateItem(record,kind),icon:Icon(itemRating(record)>0?Icons.star:Icons.star_border,color:amber)),IconButton(tooltip:'Aggiungi alla playlist',onPressed:mutating?null:()=>addToPlaylist([record],collectionKind:kind),icon:const Icon(Icons.playlist_add)),
              if(isArtist&&!kIsWeb)IconButton(tooltip:'Cambia foto artista',onPressed:mutating?null:()=>changeArtwork(record,'artist'),icon:const Icon(Icons.image_outlined)),moreButton(record,collectionKind:kind)
            ])
          ]))
        ])));
    });
  }
  Widget coverSizeMenu()=>PopupMenuButton<double>(
    tooltip:'Dimensione copertine',
    icon:const Icon(Icons.photo_size_select_large),
    initialValue:coverTile,
    onSelected:(value){
      setState(()=>coverTile=value);
      unawaited(savePreferences());
    },
    itemBuilder:(_)=>[
      for(final entry in const <int,String>{150:'Piccole',205:'Medie',260:'Grandi',320:'Molto grandi'}.entries)
        CheckedPopupMenuItem<double>(value:entry.key.toDouble(),checked:entry.key==coverTile,child:Text(entry.value)),
    ],
  );
  Widget libraryContent(){
    final list=visible;
    final grid=gridMode;
    final hasHeader=(album!=null||artistInfo!=null)&&detailOpen;
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Padding(padding:const EdgeInsets.fromLTRB(18,16,18,8),child:Row(children:[Expanded(child:Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:4,runSpacing:4,children:[
        if(navigationHistory.isNotEmpty)IconButton(onPressed:mutating?null:()=>unawaited(back()),tooltip:'Indietro',icon:const Icon(Icons.arrow_back,color:amber)),
        if(!hasHeader)ConstrainedBox(constraints:const BoxConstraints(maxWidth:380),child:Text(heading,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:24,fontWeight:FontWeight.bold))),
        if(mutating)const SizedBox.square(dimension:20,child:CircularProgressIndicator(strokeWidth:2)),
        if(playlistRoot)IconButton(onPressed:mutating?null:createPlaylist,tooltip:'Nuova playlist',icon:const Icon(Icons.add,color:amber)),
        if(!kIsWeb&&playlistInfo!=null&&ownsPlaylist(playlistInfo!))IconButton(onPressed:mutating?null:()=>changeArtwork(playlistInfo!,'playlist'),tooltip:'Cambia copertina playlist',icon:const Icon(Icons.image_outlined)),
        if(favoriteRoot)for(final k in ['artist','album','song'])ChoiceChip(label:Text(k=='artist'?'Artisti':k=='album'?'Album':'Brani'),selected:favoriteKind==k,onSelected:mutating?null:(_){if(favoriteKind==k)return;rememberScreen();setState(()=>favoriteKind=k);unawaited(savePreferences());load();}),
        TextButton.icon(onPressed:mutating?null:customSortDialog,icon:const Icon(Icons.sort,size:18),label:Text(orderSummary)),
        if(playlistWritable&&activeRules.isNotEmpty&&search.text.trim().isEmpty)TextButton.icon(onPressed:mutating?null:savePlaylistOrder,icon:const Icon(Icons.save_outlined,size:18),label:const Text('Salva ordine')),
        if(!tracks)IconButton(tooltip:grid?'Vista tabella':'Vista griglia',onPressed:(){setState((){savedGrid[scope]=!grid;resetPreview();});syncPreviewSelection();unawaited(savePreferences());},icon:Icon(grid?Icons.table_rows_outlined:Icons.grid_view_rounded)),
        if(grid&&!tracks&&!mutating)coverSizeMenu(),
        IconButton(onPressed:mutating?null:refreshLibrary,tooltip:'Aggiorna (anche copertine)',icon:const Icon(Icons.refresh))
      ])),SizedBox(width:146,child:Align(alignment:Alignment.centerRight,child:selecting?TextButton(onPressed:endSelection,child:Text('${selected.length} ${selected.length==1?'selezione':'selezioni'} ×',style:const TextStyle(color:amber,fontSize:12))):const SizedBox.shrink()))])),
      if(hasHeader)detailHeader(),
      if(section==0&&!detailOpen&&search.text.trim().isEmpty)Padding(padding:const EdgeInsets.fromLTRB(20,0,20,8),child:Wrap(spacing:8,runSpacing:6,crossAxisAlignment:WrapCrossAlignment.center,children:[
        for(final e in const {'random':'Album casuali','newest':'Ultimi aggiunti','recent':'Riprodotti di recente'}.entries)
          ChoiceChip(label:Text(e.value),selected:homeType==e.key,onSelected:mutating||!preferencesReady?null:(_){if(homeType==e.key)return;rememberScreen();setState(()=>homeType=e.key);unawaited(savePreferences());load();}),
        if(homeType=='random')IconButton(tooltip:'Altri album casuali',onPressed:mutating||loading?null:()=>load(),icon:const Icon(Icons.shuffle,color:amber)),
        if(homeType!='random')TextButton(onPressed:()=>navigate(homeType=='newest'?7:8),child:const Text('Vedi tutti'))
      ])),
      if(tracks&&!hasHeader)Padding(padding:const EdgeInsets.fromLTRB(20,0,20,8),child:Wrap(spacing:8,runSpacing:6,crossAxisAlignment:WrapCrossAlignment.center,children:[
        FilledButton.icon(onPressed:list.isEmpty||mutating?null:()=>playAll('all'),icon:const Icon(Icons.play_arrow,size:18),label:const Text('Riproduci tutto')),
        OutlinedButton.icon(onPressed:list.isEmpty||mutating?null:()=>playAll('random'),icon:const Icon(Icons.shuffle,size:18),label:const Text('Casuale')),
        if(more&&activeRules.isNotEmpty)Text(loadingMore?'Caricamento per ordinamento…':'Ordinamento dei brani caricati',style:const TextStyle(color:Colors.grey,fontSize:11))
      ])),
      if(searchOpen)Padding(padding:const EdgeInsets.fromLTRB(20,0,20,12),child:TextField(controller:search,focusNode:focus,enabled:!mutating,onChanged:(_){
        clearSelections();if(serverSearch){generation++;debounce?.cancel();debounce=Timer(const Duration(milliseconds:350),()=>load());}else{setState((){});}
      },decoration:const InputDecoration(isDense:true,prefixIcon:Icon(Icons.search),hintText:'Filtra…'))),
      if(playlistRoot&&!loading)Padding(padding:const EdgeInsets.only(left:20,bottom:8),child:Text('${items.length} playlist disponibili',style:const TextStyle(color:Colors.grey,fontSize:12))),
      if(loading)const Expanded(child:Center(child:CircularProgressIndicator()))
      else if(error!=null)Expanded(child:Center(child:Padding(padding:const EdgeInsets.all(20),child:Text(error!,textAlign:TextAlign.center))))
      else if(list.isEmpty)const Expanded(child:Center(child:Text('Nessun elemento')))
      else Expanded(child:libraryRows(list,grid)),
      if(more&&!loading&&activeRules.isNotEmpty)Padding(padding:const EdgeInsets.all(4),child:Text(loadingMore?'Completamento ordinamento…':'Ordinamento dei soli elementi caricati',textAlign:TextAlign.center,style:const TextStyle(color:Colors.grey,fontSize:11))),
      if(more&&!loading)Center(child:TextButton(onPressed:loadingMore||mutating?null:()=>load(append:true),child:Text(loadingMore?'Caricamento…':'Carica altri elementi')))
    ]);
  }
  String clock(Duration d)=>'${d.inMinutes}:${(d.inSeconds%60).toString().padLeft(2,'0')}';
  bool get playbackAvailable=>!switching&&!mutating&&(current!=null||queue.isNotEmpty);
  Future<void> togglePlayback() async {
    if(!playbackAvailable)return;
    try{
      if(!player.playing&&!sharedOwner&&currentFromQueue){
        final running=sharedJob;
        if(running!=null)await running;
        if(!mounted||switching||mutating)return;
        sharedHandoff=true;
        await saveListeningSession(claim:true);
        if(!mounted||switching||!sharedOwner){
          if(mounted)notice('Sessione condivisa non disponibile: riprova.');
          return;
        }
      }
      if(!playbackAvailable)return;
      if(current==null){await playAt(0);return;}
      if(pendingPosition!=null){
        setState(()=>switching=true);
        await preparePendingTrack(autoplay:true);return;
      }
      if(player.processingState==ProcessingState.completed){
        if(currentFromQueue){await playAt(currentIndex);}else if(replacementPending&&queue.isNotEmpty){await playAt(0);}else{await playSingleTrack(current!);}
        return;
      }
      if(player.playing){await player.pause();}
      else{mediaStopped=false;unawaited(player.play().catchError((Object e){notice(safeError(e));}));unawaited(saveListeningSession(claim:true));}
    }catch(e){notice(safeError(e));}
  }
  KeyEventResult handlePlaybackKey(FocusNode node,KeyEvent event){
    final key=event.logicalKey;
    if(key==LogicalKeyboardKey.space){
      if(focus.hasFocus)return KeyEventResult.ignored;
      final keyboard=HardwareKeyboard.instance;
      if(keyboard.isMetaPressed||keyboard.isControlPressed||keyboard.isAltPressed||keyboard.isShiftPressed)return KeyEventResult.ignored;
      if(event is KeyDownEvent&&playbackAvailable)unawaited(togglePlayback());
      if(event is KeyDownEvent||event is KeyRepeatEvent)return KeyEventResult.handled;
      return KeyEventResult.ignored;
    }
    // macOS owns hardware media keys through MPRemoteCommandCenter. Do
    // not also consume them locally, which could toggle twice.
    if(nativeMedia&&current!=null)return KeyEventResult.ignored;
    final action=switch(key){
      LogicalKeyboardKey.mediaPlayPause=>'toggle',
      LogicalKeyboardKey.play=>'play',
      LogicalKeyboardKey.pause=>'pause',
      LogicalKeyboardKey.mediaStop=>'stop',
      LogicalKeyboardKey.mediaTrackNext=>'next',
      LogicalKeyboardKey.mediaTrackPrevious=>'previous',
      LogicalKeyboardKey.mediaFastForward=>'forward',
      LogicalKeyboardKey.mediaRewind=>'rewind',
      _=>null
    };
    if(action==null||focus.hasFocus||(kIsWeb&&hasBrowserMediaHandler(action)))return KeyEventResult.ignored;
    if(event is KeyDownEvent||(event is KeyRepeatEvent&&(action=='forward'||action=='rewind')))unawaited(dispatchMedia(action));
    return KeyEventResult.handled;
  }
  Widget controls()=>Row(mainAxisSize:MainAxisSize.min,children:[
    IconButton(onPressed:toggleShuffle,tooltip:'Casuale',icon:Icon(Icons.shuffle,color:shuffle?amber:Colors.grey)),
    IconButton(onPressed:playbackAvailable&&canPrevious?()=>playAt(currentIndex-1):null,icon:const Icon(Icons.skip_previous)),
    StreamBuilder<PlayerState>(stream:player.playerStateStream,builder:(_,s){
      final playing=s.data?.playing==true&&s.data?.processingState!=ProcessingState.completed;
      return IconButton.filled(tooltip:playing?'Pausa (Spazio)':'Riproduci (Spazio)',onPressed:playbackAvailable?togglePlayback:null,icon:Icon(playing?Icons.pause:Icons.play_arrow));
    }),
    IconButton(onPressed:playbackAvailable&&canNext?()=>playAt(nextQueueIndex):null,icon:const Icon(Icons.skip_next)),
    IconButton(onPressed:switching?null:(){setState(()=>repeat=!repeat);},tooltip:'Ripeti coda',icon:Icon(Icons.repeat,color:repeat?amber:Colors.grey)),
  ]);
  Future<void> openAlbumLink(Json song) async {
    if(mutating)return;
    var id=val(song,'albumId'),title=val(song,'album');
    final g=generation;
    try{
      if(id.isEmpty){final full=obj((await n.get('getSong',{'id':val(song,'id')}))['song']);id=val(full,'albumId');title=val(full,'album',title);}
      if(!mounted||g!=generation)return;
      if(id.isEmpty){notice('Album non disponibile.');return;}
      if(albumId==id)return;
      rememberScreen();
      setState((){if(MediaQuery.sizeOf(context).width<1000){queueOpen=false;}clearSearch();section=2;artistId=null;artistName='';playlistId=null;genre=null;albumId=id;detail=title.isEmpty?'Album':title;album=null;artistInfo=null;});
      await load();
    }catch(e){notice(safeError(e));}
  }
  Future<void> openArtistLink(Json x,{required String kind}) async {
    if(mutating)return;
    var id=val(x,'artistId'),name=val(x,'artist');final g=generation;
    try{
      if(id.isEmpty){
        final full=obj((await n.get(kind=='song'?'getSong':'getAlbum',{'id':val(x,'id')}))[kind=='song'?'song':'album']);
        id=val(full,'artistId');name=val(full,'artist',name);
      }
      if(!mounted||g!=generation)return;
      if(id.isEmpty){notice('Artista non disponibile.');return;}
      if(artistId==id&&albumId==null)return;
      rememberScreen();
      setState((){if(MediaQuery.sizeOf(context).width<1000){queueOpen=false;}clearSearch();section=1;genre=null;playlistId=null;albumId=null;artistId=id;artistName=name;detail=name;album=null;artistInfo=null;});
      await load();
    }catch(e){notice(safeError(e));}
  }
  Future<void> openCurrentAlbum() async {if(current!=null)await openAlbumLink(current!);}
  Future<void> openCurrentArtist() async {if(current!=null)await openArtistLink(current!,kind:'song');}
  String audioInfo(Json x){
    final format=val(x,'suffix').toUpperCase(),kb=val(x,'bitRate'),hz=val(x,'samplingRate'),bits=val(x,'bitDepth');
    return [if(format.isNotEmpty)format,if(kb.isNotEmpty&&kb!='0')'$kb kbps',if(double.tryParse(hz)!=null&&double.parse(hz)>0)'${(double.parse(hz)/1000).toStringAsFixed(1)} kHz',if(bits.isNotEmpty&&bits!='0')'$bits bit'].join(' · ');
  }
  void setVolumeValue(double value){
    if(!sessionReady)return;
    final v=(value.clamp(0.0,1.0)*100).round()/100;
    setState(()=>volume=v);unawaited(player.setVolume(v));
  }
  Widget preciseVolume({double? width,VoidCallback? refresh}){
    void change(double v){setVolumeValue(v);refresh?.call();}
    return Row(mainAxisSize:MainAxisSize.min,children:[
      IconButton(tooltip:'Volume −1%',visualDensity:VisualDensity.compact,onPressed:volume<=0?null:()=>change(volume-.01),icon:const Icon(Icons.remove,size:16)),
      if(width==null)Expanded(child:Slider(value:volume,divisions:100,label:'${(volume*100).round()}%',onChanged:change))
      else SizedBox(width:width,child:Slider(value:volume,divisions:100,label:'${(volume*100).round()}%',onChanged:change)),
      IconButton(tooltip:'Volume +1%',visualDensity:VisualDensity.compact,onPressed:volume>=1?null:()=>change(volume+.01),icon:const Icon(Icons.add,size:16)),
      SizedBox(width:45,child:Text('${(volume*100).round()}%',textAlign:TextAlign.right))
    ]);
  }
  void showVolume()=>showDialog<void>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(title:const Text('Volume'),content:SizedBox(width:340,child:preciseVolume(refresh:()=>refresh((){}))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Chiudi'))])));
  void showQueue(){
    setState((){queueOpen=!queueOpen;preferredQueueOpen=queueOpen;queueSelected.clear();queueAnchor=null;});unawaited(savePreferences());
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(mounted)(queueOpen?queueFocus:rowsFocus).requestFocus();
    });
  }
  void selectQueueItem(Json song){
    if(mutating||!queue.contains(song))return;
    queueFocus.requestFocus();
    final shift=HardwareKeyboard.instance.isShiftPressed;
    setState((){
      final from=queueAnchor==null?-1:queue.indexOf(queueAnchor!);
      final to=queue.indexOf(song);
      if(shift&&from>=0){
        // Keep the anchor as an entry identity even if the queue is reordered.
        queueSelected.addAll(queue.getRange(min(from,to),max(from,to)+1));
      }else{
        if(!queueSelected.add(song))queueSelected.remove(song);
        queueAnchor=song;
      }
    });
  }
  void clearQueueSelection(){
    if(queueSelected.isEmpty&&queueAnchor==null)return;
    setState((){queueSelected.clear();queueAnchor=null;});
  }
  Widget queueSelectionControl(Widget child,{bool watch=false})=>TapRegion(
    groupId:queueSelectionRegion,
    onTapOutside:watch?(event){
      if((event.buttons&kPrimaryButton)!=0&&!mutating)clearQueueSelection();
    }:null,
    child:child,
  );
  KeyEventResult handleQueueKeys(FocusNode node,KeyEvent event){
    if(event is! KeyDownEvent||focus.hasFocus||mutating||!queueOpen)return KeyEventResult.ignored;
    final key=event.logicalKey;
    if(key==LogicalKeyboardKey.keyA&&(HardwareKeyboard.instance.isMetaPressed||HardwareKeyboard.instance.isControlPressed)){
      setState((){
        queueSelected.addAll(queue);
        if(queueAnchor==null&&queue.isNotEmpty)queueAnchor=queue.first;
      });
      return KeyEventResult.handled;
    }
    if(key==LogicalKeyboardKey.escape&&queueSelected.isNotEmpty){
      clearQueueSelection();return KeyEventResult.handled;
    }
    if(key==LogicalKeyboardKey.delete&&queueSelected.isNotEmpty){
      if(!switching){
        final targets=Set<Json>.identity()..addAll(queueSelected);
        if(targets.isNotEmpty)unawaited(removeQueueItems(targets));
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
  void reorderQueue(int from,int to){
    if(switching||mutating||from<0||from>=queue.length)return;
    final playing=currentFromQueue?current:null;
    setState((){
      if(to>from){to--;}
      final song=queue.removeAt(from);queue.insert(to.clamp(0,queue.length).toInt(),song);
      currentIndex=playing==null?-1:queue.indexOf(playing);
    });
    unawaited(saveListeningSession(claim:true));unawaited(syncNativeMedia());
  }
  Future<void> removeQueueItems(Set<Json> tracksToRemove,{bool clearAll=false}) async {
    if(switching||mutating)return;
    final targets=Set<Json>.identity()..addAll(tracksToRemove);
    if(!queue.any(targets.contains))return;
    final playing=currentFromQueue?current:null;
    final removingCurrent=playing!=null&&targets.contains(playing);
    var next=detachedNext;
    if(clearAll){next=null;}
    else if(removingCurrent){
      next=queueSuccessor(queue,currentIndex+1,targets,repeat:repeat);
    }else if(next!=null&&targets.contains(next)){
      next=queueSuccessor(queue,queue.indexOf(next)+1,targets,repeat:repeat);
    }
    setState((){
      queue.removeWhere(targets.contains);
      queueSelected.removeAll(targets);
      if(queueAnchor!=null&&!queue.contains(queueAnchor))queueAnchor=null;
      if(clearAll){queueSelected.clear();queueAnchor=null;repeat=false;}
      if(queue.isEmpty){replacementPending=false;next=null;}
      detachedNext=next;
      currentIndex=removingCurrent||playing==null?-1:queue.indexOf(playing);
    });
    // Removal affects only the queue. Do not pause, stop, seek, reset history,
    // change the current song, or start a new one. The completion listener
    // will continue at detachedNext when applicable.
    unawaited(saveListeningSession(claim:true));unawaited(syncNativeMedia());
  }
  Future<void> clearUpcoming()=>removeQueueItems(Set<Json>.identity()..addAll(queue),clearAll:true);
  Widget queuePanel(){
    final removable=Set<Json>.identity()..addAll(queueSelected);
    final origin=current==null?null:playlistOrigins[current!];
    return Focus(focusNode:queueFocus,onKeyEvent:handleQueueKeys,child:ColoredBox(color:const Color(0xff202328),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Padding(padding:const EdgeInsets.fromLTRB(12,10,4,0),child:Row(children:[
        Expanded(child:Text('Coda · ${queue.length}',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontWeight:FontWeight.bold,fontSize:17))),
        IconButton(tooltip:'Aggiorna sessione condivisa',onPressed:switching||mutating?null:()=>unawaited(saveListeningSession()),icon:const Icon(Icons.sync,size:19)),
        IconButton(tooltip:'Chiudi coda',onPressed:showQueue,icon:const Icon(Icons.close))
      ])),
      Padding(padding:const EdgeInsets.fromLTRB(12,0,12,4),child:Text(sharedStatus,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.grey,fontSize:11))),
      if(origin!=null)Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:Text(origin.name,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.grey,fontSize:12))),
      Padding(padding:const EdgeInsets.symmetric(horizontal:8),child:Wrap(spacing:4,crossAxisAlignment:WrapCrossAlignment.center,children:[
        if(removable.isNotEmpty)queueSelectionControl(TextButton.icon(onPressed:switching||mutating?null:()=>unawaited(removeQueueItems(removable)),icon:const Icon(Icons.remove_circle_outline,size:16),label:Text('Rimuovi ${removable.length}'))),
        queueSelectionControl(TextButton(onPressed:switching||mutating||queue.isEmpty?null:()=>unawaited(clearUpcoming()),child:const Text('Svuota coda')),watch:true),
        if(queueSelected.isNotEmpty)queueSelectionControl(TextButton(onPressed:clearQueueSelection,child:const Text('Deseleziona')))
      ])),
      const Divider(height:1),
      Expanded(child:queue.isEmpty?const Center(child:Text('Coda vuota')):ReorderableListView.builder(
        buildDefaultDragHandles:false,itemCount:queue.length,onReorder:reorderQueue,
        itemBuilder:(_,i){
          final song=queue[i],playing=identical(song,current),checked=queueSelected.contains(song);
          return Material(key:ObjectKey(song),color:playing?const Color(0xff443024):checked?const Color(0xff343037):Colors.transparent,
            child:GestureDetector(onSecondaryTapDown:(d)=>menu(song,d.globalPosition,fromQueue:true),child:InkWell(onTap:switching||mutating?null:(){clearQueueSelection();queueFocus.requestFocus();unawaited(playAt(i));},child:Padding(padding:const EdgeInsets.symmetric(vertical:6,horizontal:4),child:Row(children:[
              queueSelectionControl(SizedBox(width:28,child:Checkbox(value:checked,onChanged:mutating?null:(_)=>selectQueueItem(song)))),
              const SizedBox(width:6),
              art(song,size:36),
              const SizedBox(width:8),
              Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Row(children:[if(playing)const Padding(padding:EdgeInsets.only(right:5),child:Icon(Icons.equalizer,color:amber,size:15)),Expanded(child:Text(val(song,'title'),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontWeight:FontWeight.w600,color:playing?amber:null)))]),
                Text(val(song,'artist'),maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.grey,fontSize:12)),
                Text('${durationText(song)} · ${playCount(song)} ascolti',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.grey,fontSize:11))
              ])),
              SizedBox(width:30,child:heart(song,'song',compact:true)),
              IconButton(tooltip:'Rimuovi dalla coda',visualDensity:VisualDensity.compact,onPressed:switching||mutating?null:()=>unawaited(removeQueueItems(Set<Json>.identity()..add(song))),icon:const Icon(Icons.close,size:17)),
              ReorderableDragStartListener(index:i,enabled:!switching&&!mutating,child:const Padding(padding:EdgeInsets.all(7),child:Icon(Icons.drag_handle,size:18,color:Colors.grey)))
            ])))));
        }
      ))
    ])));
  }
  Future<void> playerMenu(Json song,Offset p) async {
    if(mutating)return;
    final queued=queue.contains(song);
    final overlay=Overlay.of(context).context.findRenderObject() as RenderBox;
    final choice=await showMenu<String>(context:context,position:RelativeRect.fromRect(Rect.fromLTWH(p.dx,p.dy,1,1),Offset.zero&overlay.size),items:[
      PopupMenuItem(enabled:false,child:Text(val(song,'title'),style:const TextStyle(color:amber,fontWeight:FontWeight.w600))),
      const PopupMenuItem(value:'add',child:Text('Aggiungi alla playlist…')),
      const PopupMenuItem(value:'removeMemberships',child:Text('Rimuovi dalle playlist…')),
      if(desktop)PopupMenuItem(value:'download',enabled:!downloading,child:const Text('Scarica…')),
      const PopupMenuDivider(),
      if(!queued)const PopupMenuItem(value:'queue',child:Text('Aggiungi alla coda')),
      if(queued)const PopupMenuItem(value:'removeQueue',child:Text('Rimuovi dalla coda')),
      const PopupMenuDivider(),
      PopupMenuItem(value:'star',child:Text(starred(song)?'Rimuovi dai preferiti':'Aggiungi ai preferiti')),
      const PopupMenuItem(value:'album',child:Text('Vai all’album')),
      const PopupMenuItem(value:'artist',child:Text('Vai all’artista')),
    ]);
    if(!mounted||choice==null)return;
    switch(choice){
      case 'add':await addToPlaylist([song],clearLibrarySelection:false);break;
      case 'download':unawaited(downloadSelected([song],'song'));break;
      case 'removeMemberships':await removeFromPlaylists([song]);break;
      case 'queue':if(!queue.contains(song))await addToQueue([song],'song');break;
      case 'removeQueue':await removeQueueItems(Set<Json>.identity()..add(song));break;
      case 'star':await toggleStar(song);break;
      case 'album':await openAlbumLink(song);break;
      case 'artist':await openArtistLink(song,kind:'song');break;
    }
  }
  Widget playerMore()=>Builder(builder:(context)=>IconButton(
    tooltip:'Azioni brano in riproduzione',icon:const Icon(Icons.more_horiz),
    onPressed:current==null||mutating?null:(){
      final song=current;if(song==null)return;
      final box=context.findRenderObject() as RenderBox;
      unawaited(playerMenu(song,box.localToGlobal(Offset(0,box.size.height))));
    }));
  Widget nowPlaying()=>Row(children:[
    if(current!=null)Tooltip(message:'Apri album in riproduzione',child:GestureDetector(onTap:mutating?null:openCurrentAlbum,child:art(current!,size:48))) else const Icon(Icons.album_outlined,size:40,color:Colors.grey),
    const SizedBox(width:10),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      if(current==null)const Text('Nessun brano',style:TextStyle(fontWeight:FontWeight.w600)) else Text(val(current!,'title'),maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontWeight:FontWeight.w600)),
      if(current!=null)Row(children:[
        Flexible(child:link(val(current!,'artist'),openCurrentArtist,style:const TextStyle(color:Colors.grey,fontSize:12))),
        const Text(' · ',style:TextStyle(color:Colors.grey,fontSize:12)),
        Flexible(child:link(val(current!,'album'),openCurrentAlbum,style:const TextStyle(color:Colors.grey,fontSize:12)))
      ]),
      if(current!=null&&audioInfo(current!).isNotEmpty)Text('${audioInfo(current!)}${webStreamFormat==null||webStreamFormat=='raw'?'':' → ${webStreamFormat!.toUpperCase()} (richiesto)'} · ${playCount(current!)} ascolti',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:amber,fontSize:11))
    ])),
    if(current!=null)playerMore(),
  ]);
  Widget playerBar(bool wide)=>GestureDetector(
    behavior:HitTestBehavior.translucent,
    onSecondaryTapDown:(d){final song=current;if(song!=null)unawaited(playerMenu(song,d.globalPosition));},
    child:Container(decoration:BoxDecoration(gradient:LinearGradient(colors:[coverTint,const Color(0xff1a1b20),const Color(0xff202328)]),border:const Border(top:BorderSide(color:Color(0xff35383e)))),padding:const EdgeInsets.fromLTRB(18,10,18,0),child:Column(mainAxisSize:MainAxisSize.min,children:[
    if(wide&&MediaQuery.sizeOf(context).width>=1000)Row(children:[controls(),const SizedBox(width:12),Expanded(child:nowPlaying()),
      IconButton(tooltip:current==null?'Valuta':ratingLabel(current!),onPressed:current==null?null:()=>rateItem(current!,'song'),icon:Icon(current!=null&&itemRating(current!)>0?Icons.star:Icons.star_border,color:amber)),
      IconButton(tooltip:'Preferito',onPressed:current==null?null:()=>toggleStar(current!),icon:Icon(current!=null&&starred(current!)?Icons.favorite:Icons.favorite_border,color:current!=null&&starred(current!)?amber:Colors.grey)),
      IconButton(tooltip:queueOpen?'Chiudi coda':'Apri coda',onPressed:showQueue,icon:Icon(Icons.queue_music,color:queueOpen?amber:null)),
      
      IconButton(tooltip:'Silenzioso',onPressed:()=>setVolumeValue(volume==0?1:0),icon:Icon(volume==0?Icons.volume_off:Icons.volume_up,size:20)),
      preciseVolume(width:(140.0+(MediaQuery.sizeOf(context).width-1000)*.35).clamp(140.0,300.0).toDouble())
    ]) else ...[nowPlaying(),Wrap(alignment:WrapAlignment.center,crossAxisAlignment:WrapCrossAlignment.center,children:[controls(),IconButton(tooltip:queueOpen?'Chiudi coda':'Apri coda',onPressed:showQueue,icon:Icon(Icons.queue_music,color:queueOpen?amber:null)),IconButton(tooltip:'Volume',onPressed:showVolume,icon:const Icon(Icons.volume_up)),Text('${(volume*100).round()}%')])],
    StreamBuilder<Duration>(stream:uiPosition,builder:(_,s){
      final d=shownDuration;final p=shownPosition;final max=d.inMilliseconds.toDouble();
      final value=max>0?(dragPosition??p.inMilliseconds.toDouble()).clamp(0.0,max).toDouble():0.0;
      final slider=Slider(value:value,min:0,max:max>0?max:1,
        onChanged:current!=null&&max>0&&!switching?(v)=>setState(()=>dragPosition=v):null,
        onChangeEnd:current!=null&&max>0&&!switching?(v){
          setState(()=>dragPosition=null);unawaited(seekTo(Duration(milliseconds:v.round())));
        }:null);
      return Row(children:[Text(clock(Duration(milliseconds:value.round())),style:const TextStyle(fontSize:11)),
        Expanded(child:slider),Text(clock(d),style:const TextStyle(fontSize:11))]);
    })
  ])));
  Future<void> openSoundSettings() async {
    try{
      final opened=await SavedLogin.channel.invokeMethod<bool>('openSoundSettings');
      if(opened!=true)notice('Apri Impostazioni di Sistema → Suono → Uscita.');
    }catch(_){notice('Apri Impostazioni di Sistema → Suono → Uscita.');}
  }
  void settings()=>showDialog<void>(context:context,builder:(ctx)=>AlertDialog(scrollable:true,title:const Text('Impostazioni'),content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[Text('Utente: ${n.user}'),const SizedBox(height:8),Text('Server: ${n.base.host}:${n.base.port}'),const SizedBox(height:10),const Text('Foxtrot $foxtrotVersion · AntorsLAB'),const Divider(),
      const Text('Impostazioni condivise',style:TextStyle(fontWeight:FontWeight.w600)),
      Text(layoutStatus),
      TextButton.icon(onPressed:preferencesReady?(){Navigator.pop(ctx);unawaited(savePreferences(pull:true));}:null,icon:const Icon(Icons.sync),label:const Text('Sincronizza impostazioni')),const Divider(),
      const Text('Uscita audio',style:TextStyle(fontWeight:FontWeight.w600)),
      const Text('Uscita audio del browser / sistema'),
      if(!kIsWeb&&defaultTargetPlatform==TargetPlatform.macOS)TextButton.icon(onPressed:openSoundSettings,icon:const Icon(Icons.speaker_outlined),label:const Text('Scegli nelle impostazioni macOS')),
      const Divider(),const Text('Aggiornamenti',style:TextStyle(fontWeight:FontWeight.w600)),
      Text(availableVersion==null?'Versione $foxtrotVersion':'Versione $availableVersion disponibile'),
      TextButton.icon(onPressed:(){Navigator.pop(ctx);unawaited(checkUpdates(manual:true));},icon:const Icon(Icons.system_update_alt),label:const Text('Controlla aggiornamenti')),
      const Text('Gli aggiornamenti Web vengono installati sul NAS.'),
      if(availableRelease!=null)TextButton.icon(onPressed:()=>unawaited(openExternal(availableRelease!)),icon:const Icon(Icons.open_in_new),label:const Text('Apri nuova versione')),
      const Divider(),const Text('Sostieni Foxtrot',style:TextStyle(fontWeight:FontWeight.w600)),
      const Text('Gratuito e senza pubblicità. Sostieni lo sviluppo se ti va.'),
      if(donationEmail.isNotEmpty)TextButton.icon(onPressed:()=>unawaited(openExternal(donateUrl)),icon:const Icon(Icons.favorite_border,color:amber),label:const Text('Dona con PayPal')),
    ]),actions:[TextButton(onPressed:() async {Navigator.pop(ctx);if(sharedOwner){try{await player.pause();await saveListeningSession().timeout(const Duration(seconds:3));if(sharedOwner)await saveListeningSession().timeout(const Duration(seconds:3));}catch(_){}}if(mounted)Navigator.of(context).pushReplacement(MaterialPageRoute(builder:(_)=>const Login(autoConnect:false)));},child:const Text('Disconnetti')),if(SavedLogin.supported)TextButton(onPressed:() async {Navigator.pop(ctx);try{await SavedLogin.forget();if(mounted)Navigator.of(context).pushReplacement(MaterialPageRoute(builder:(_)=>const Login(autoConnect:false)));}catch(_){notice('Impossibile rimuovere le credenziali dal Portachiavi.');}},child:const Text('Dimentica e disconnetti')),TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Chiudi'))]));
  Widget sidebar()=>Container(padding:const EdgeInsets.fromLTRB(12,18,12,12),child:ListView(children:[
    for(final i in sidebarOrder)Padding(padding:const EdgeInsets.only(bottom:5),child:Material(
      color:section==i?const Color(0xff402b20):Colors.transparent,borderRadius:BorderRadius.circular(9),
      child:InkWell(onTap:mutating?null:(){if(MediaQuery.sizeOf(context).width<750)Navigator.of(context).pop();navigate(i);},borderRadius:BorderRadius.circular(9),
        child:Padding(padding:const EdgeInsets.symmetric(horizontal:10,vertical:12),child:Row(children:[
          Icon(icons[i],size:20,color:section==i?amber:Colors.grey),
          const SizedBox(width:10),Expanded(child:Text(titles[i],maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:14,color:section==i?amber:const Color(0xffdadbdd))))
        ]))
      )
    ))
  ]));
  @override Widget build(BuildContext context){
    final wide=MediaQuery.sizeOf(context).width>=750;
    return Focus(onKeyEvent:handlePlaybackKey,child:Scaffold(
      appBar:AppBar(backgroundColor:const Color(0xff15171b),title:Row(children:[const FoxMark(size:38),const SizedBox(width:10),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[const Text('Foxtrot',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontWeight:FontWeight.bold,fontSize:21)),Text('Simple Navidrome Player  ·  $platformLabel  ·  AntorsLAB',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.grey,fontSize:11))]))]),actions:[if(downloading)Tooltip(message:'Annulla download',child:TextButton.icon(onPressed:()=>downloadSession?.cancel(),icon:const Icon(Icons.close,size:18),label:Text(downloadProgress))),const Padding(padding:EdgeInsets.symmetric(horizontal:8),child:Center(child:Text(foxtrotVersion,style:TextStyle(color:amber,fontSize:11)))),if(!wide)IconButton(tooltip:'Utente: ${n.user}',onPressed:mutating?null:settings,icon:const Icon(Icons.account_circle_outlined)) else TextButton.icon(onPressed:mutating?null:settings,icon:const Icon(Icons.account_circle_outlined,size:19),label:ConstrainedBox(constraints:const BoxConstraints(maxWidth:100),child:Text(n.user,maxLines:1,overflow:TextOverflow.ellipsis))),IconButton(tooltip:'Cerca',onPressed:toggleSearch,icon:const Icon(Icons.search)),IconButton(tooltip:'Impostazioni',onPressed:mutating?null:settings,icon:const Icon(Icons.settings_outlined))]),
      body:GestureDetector(behavior:HitTestBehavior.translucent,onTap:(selecting||previewSelected.isNotEmpty)&&!mutating?clearSelections:null,child:Container(decoration:const BoxDecoration(gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[Color(0xff191b20),Color(0xff15171b),Color(0xff1a1b1e)])),child:Column(children:[
        const Divider(height:1,color:Color(0xff303238)),
        Expanded(child:LayoutBuilder(builder:(_,c){
          final split=queueOpen&&c.maxWidth>=1000;
          final leftMax=min(360.0,max(150.0,c.maxWidth-(split?328:0)-438));
          final left=wide?sidebarWidth.clamp(150.0,leftMax).toDouble():0.0;
          final rightMax=min(620.0,max(320.0,c.maxWidth-left-446));
          final right=queueWidth.clamp(320.0,rightMax).toDouble();
          return Row(children:[
            if(wide)SizedBox(width:left,child:sidebar()),
            if(wide)resizeDivider(horizontal:true,onDelta:(d)=>setState(()=>sidebarWidth=(sidebarWidth.clamp(150.0,leftMax)+d).clamp(150.0,leftMax).toDouble())),
            Expanded(child:queueOpen&&!split?queuePanel():Focus(autofocus:true,focusNode:rowsFocus,onKeyEvent:handleKeys,child:libraryContent())),
            if(split)resizeDivider(horizontal:true,onDelta:(d)=>setState(()=>queueWidth=(queueWidth.clamp(320.0,rightMax)-d).clamp(320.0,rightMax).toDouble())),
            if(split)SizedBox(width:right,child:queuePanel())
          ]);
        })),
        playerBar(wide)
      ]))),
      drawer:wide?null:Drawer(child:SafeArea(child:sidebar()))
    ));
  }
}
