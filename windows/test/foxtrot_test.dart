import 'package:flutter_test/flutter_test.dart';
import 'package:foxtrot/main.dart';
import 'package:foxtrot/windows_media.dart';

void main() {
  test('Home preference accepts only the three supported modes', () {
    for(final value in ['random','newest','recent']){expect(savedHomeType(value),value);}
    for(final value in [null,'','invalid',17]){expect(savedHomeType(value),'random');}
  });

  test('Shared queue keeps duplicate indices and position', () {
    final q=SharedListeningQueue.parse({'playQueueByIndex':{
      'entry':[{'id':'a'},{'id':'a'},{'id':'c'}],
      'currentIndex':1,'position':74000,'changed':'time','changedBy':'Mac'
    }},indexed:true);
    expect(q.index,1);
    expect(q.positionMs,74000);
    expect(q.parameters(indexed:true),{'id':['a','a','c'],'currentIndex':'1','position':'74000'});
    expect(q.changedBy,'Mac');
    final other=SharedListeningQueue(q.entries,q.index,q.positionMs,'time','PC');
    expect(q.content,other.content);
    expect(q.revision,isNot(other.revision));
  });
  test('Legacy and empty shared queues; invalid responses rejected', () {
    final q=SharedListeningQueue.parse({'playQueue':{
      'entry':[{'id':'a'},{'id':'b'}],'current':'b','position':123
    }},indexed:false);
    expect(q.index,1);
    expect(q.parameters(indexed:false),{'id':['a','b'],'current':'b','position':'123'});
    final empty=SharedListeningQueue.parse({'playQueue':{}},indexed:false);
    expect(empty.index,-1);
    expect(empty.parameters(indexed:false),isEmpty);
    expect(()=>SharedListeningQueue.parse({},indexed:true),throwsFormatException);
    expect(()=>SharedListeningQueue.parse({'playQueueByIndex':{'entry':[{'id':'a'}],'currentIndex':2}},indexed:true),throwsFormatException);
    expect(()=>SharedListeningQueue.parse({'playQueue':{'entry':[42]}},indexed:false),throwsFormatException);
  });

  test('Selected album starts first, only selected albums enter queue', () {
    for(final count in [1,2,3,5,10]){
      final albums=List.generate(count,(i)=>'album-$i');
      final clicked=albums.last;
      expect(clickedFirst(clicked,albums),[clicked,...albums.take(count-1)]);
      expect(clickedFirst('other',albums),['other']);
    }
  });
  test('Responsive table retains preferred sizes and respects compact floors', () {
    final preferred={'title':300.0,'album':200.0,'year':80.0};
    final floors={'title':110.0,'album':75.0,'year':56.0};
    final narrow=responsiveWidths(preferred,floors,350);
    expect(narrow.values.reduce((a,b)=>a+b),closeTo(350,.01));
    expect(responsiveWidths(preferred,floors,100),floors);
    expect(responsiveWidths(preferred,floors,900),preferred);
    expect(preferred['title'],300);
  });

  test('Queue removal keeps the next surviving entry by identity', () {
    final a={'id':'same'}, b={'id':'same'}, c={'id':'c'}, d={'id':'d'};
    final queue=[a,b,c,d];
    final removed=Set<Map<String,String>>.identity()..addAll([a,c]);
    expect(identical(queueSuccessor(queue,1,removed,repeat:false),b),isTrue);
    expect(identical(queueSuccessor(queue,2,removed,repeat:false),d),isTrue);
    expect(queueSuccessor(queue,4,removed,repeat:false),isNull);
    expect(identical(queueSuccessor(queue,4,removed,repeat:true),b),isTrue);
    removed.addAll(queue);
    expect(queueSuccessor(queue,1,removed,repeat:true),isNull);
  });

  test('Playlist membership removal uses all matching indices, not track numbers', () {
    expect(playlistRemovalIndices(['a','b','a','c','d'], {'a','d'}), ['0','2','4']);
    expect(playlistRemovalIndices(['a','b'], {'z'}), isEmpty);
    expect(samePlaylistIds(['b','c'], ['b','c']), isTrue);
    expect(samePlaylistIds(['b','c'], ['c','b']), isFalse);
    expect(samePlaylistIds(['b'], ['b','c']), isFalse);
  });

  test('Cross-source skip duplicate is suppressed; independent presses work', () {
    final guard=WindowsSkipGuard();
    expect(guard.accept('next',source:'Tastiera',nowMs:100),isTrue);
    expect(guard.accept('next',source:'SMTC',nowMs:120),isFalse);
    expect(guard.accept('next',source:'Windows',nowMs:130),isFalse);
    expect(guard.accept('next',source:'SMTC',nowMs:400),isTrue);
    expect(guard.accept('next',source:'SMTC',nowMs:450),isTrue);
    expect(guard.accept('previous',source:'Tastiera',nowMs:460),isTrue);
    expect(guard.accept('previous',source:'SMTC',nowMs:900),isTrue);
    expect(guard.accept('play',source:'SMTC',nowMs:910),isTrue);
  });
  test('Release number matches stable desktop packages', () {
    expect(foxtrotVersion, '1.0.19');
    expect(newerRelease('v1.0.19'), isFalse);
    expect(newerRelease('1.0.8'), isFalse);
    expect(newerRelease('v1.0.20'), isTrue);
    expect(newerRelease('2.0.0-beta.1'), isFalse);
    expect(releaseVersion('v1.0.10'), [1, 0, 10]);
  });
  test('Windows media keys dispatch the same shared actions', () {
    expect(mediaButtonAction('play'), 'play');
    expect(mediaButtonAction('pause'), 'pause');
    expect(mediaButtonAction('stop'), 'stop');
    expect(mediaButtonAction('next'), 'next');
    expect(mediaButtonAction('previous'), 'previous');
    expect(mediaButtonAction('fastForward'), 'forward');
    expect(mediaButtonAction('rewind'), 'rewind');
    expect(mediaButtonAction('unknown'), isNull);
  });
  test('Navidrome URL keeps reverse proxy path and uses token authentication', () {
    final navi = Navi(Uri.parse('https://example.invalid:4533/music/'), 'test', 'not-a-real-password');
    final url = navi.url('stream', {'id': '123', 'format': 'raw', 'maxBitRate': '0'});
    expect(url.path, '/music/rest/stream.view');
    expect(url.queryParameters['c'], 'Foxtrot');
    expect(url.queryParameters['u'], 'test');
    expect(url.queryParameters['t'], hasLength(32));
    expect(url.queryParameters['id'], '123');
    expect(url.queryParameters['format'], 'raw');
    expect(url.toString(), isNot(contains('not-a-real-password')));
  });
  test('Connection errors never echo raw credential-bearing URLs', () {
    final error = Exception('connection refused https://example.invalid/?p=secret');
    expect(safeError(error), isNot(contains('secret')));
  });
}
