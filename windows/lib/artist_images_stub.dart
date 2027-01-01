import 'dart:typed_data';
class ArtistImages {
  Future<Uint8List?> read(String key) async => null;
  Future<void> put(String key, Uint8List bytes) async => throw UnsupportedError('Immagini locali non disponibili sul web.');
  Future<void> remove(String key) async {}
}
