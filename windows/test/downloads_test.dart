import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:foxtrot/downloads_io.dart';

void main(){
  test('Filename sanitizing keeps paths local and the original suffix', (){
    expect(downloadName('a/b:c?'), 'a_b_c_');
    expect(downloadName('..'), 'Sconosciuto');
    expect(downloadName('CON'), '_CON');
    expect(downloadName('${List.filled(120,'x').join()}.flac',preserveExtension:true),endsWith('.flac'));
  });
  test('Original bytes saved once; mismatch leaves no destination', () async {
    final root=await Directory.systemTemp.createTemp('foxtrot-test-');
    final server=await HttpServer.bind(InternetAddress.loopbackIPv4,0);
    final bytes=List<int>.generate(100,(i)=>i);
    server.listen((request) async {
      request.response.headers.contentType=ContentType.binary;
      request.response.contentLength=bytes.length;
      request.response.add(bytes);
      await request.response.close();
    });
    try {
      final url=Uri.parse('http://127.0.0.1:${server.port}/test');
      final session=DownloadSession();
      final parts=['Test Artist','(2000) Test Album','1-01 - Test.bin'];
      expect(await session.save(url,root.path,parts,bytes.length),isTrue);
      final file=File([root.path,...parts].join(Platform.pathSeparator));
      expect(await file.readAsBytes(),bytes);
      expect(await session.save(url,root.path,parts,bytes.length),isFalse);
      final other=['Test Artist','(2000) Test Album','1-02 - Other.bin'];
      await expectLater(session.save(url,root.path,other,bytes.length+1),throwsA(isA<DownloadFailure>()));
      expect(await File([root.path,...other].join(Platform.pathSeparator)).exists(),isFalse);
      expect(await file.readAsBytes(),bytes);
      session.cancel();
      await expectLater(session.save(url,root.path,other,bytes.length),throwsA(isA<DownloadFailure>()));
    }finally{
      await server.close(force:true);
      await root.delete(recursive:true);
    }
  });
}
