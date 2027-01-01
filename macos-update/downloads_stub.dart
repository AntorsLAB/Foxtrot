class DownloadSession {
  bool cancelled=false;
  void cancel(){cancelled=true;}
  void check(){if(cancelled)throw const DownloadFailure('Download annullato.');}
  Future<bool> save(Uri uri,String root,List<String> parts,int? expectedSize) async {
    throw const DownloadFailure('Download disponibile solo nell’app desktop.');
  }
}
class DownloadFailure implements Exception {
  const DownloadFailure(this.message);
  final String message;
}
