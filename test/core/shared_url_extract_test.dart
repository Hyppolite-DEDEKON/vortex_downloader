import 'package:flutter_test/flutter_test.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:vortex/sharing/shared_url_extract.dart';

void main() {
  test('extrait une URL dans du texte partagé', () {
    const raw = 'Regarde ça https://www.tiktok.com/@x/video/123?utm=1 fin';
    final url = SharedUrlExtract.fromText(raw);
    expect(url, contains('tiktok.com'));
  });

  test('fromSharedMedia text', () {
    final url = SharedUrlExtract.fromSharedMedia([
      SharedMediaFile(
        path: 'https://youtu.be/abc123',
        type: SharedMediaType.text,
      ),
    ]);
    expect(url, 'https://youtu.be/abc123');
  });
}