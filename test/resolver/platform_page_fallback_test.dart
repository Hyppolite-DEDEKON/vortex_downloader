import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vortex/resolver/analyzed_resource.dart';
import 'package:vortex/resolver/platform/platform_resolver.dart';
import 'package:vortex/resolver/platform/ytdlp_locator.dart';
import 'package:vortex/resolver/platform/ytdlp_platform_extractor.dart';
import 'package:vortex/resolver/resolve_result.dart';
import 'package:vortex/resolver/resolver_contract.dart';

class _FakeYtdlp extends YtdlpPlatformExtractor {
  _FakeYtdlp(this.result) : super(YtdlpLocator());
  final ResolveResult result;
  int calls = 0;

  @override
  Future<ResolveResult> resolve(String pageUrl, {bool quick = false}) async {
    calls++;
    return result;
  }
}

class _FakePage implements SourceResolver {
  _FakePage(this.result);
  final ResolveResult result;
  int calls = 0;

  @override
  String get name => 'FakePage';

  @override
  Future<ResolveResult> resolve(Uri uri, ProbeContext ctx) async {
    calls++;
    return result;
  }
}

const _photo = ResolveSuccess(
  AnalyzedResource(
    finalUrl: 'https://cdn.example/photo.jpg',
    fileName: 'photo.jpg',
    mimeType: 'image/jpeg',
    resolverName: 'Direct',
    contentKind: ContentKind.image,
  ),
);

void main() {
  final uri = Uri.parse('https://www.instagram.com/p/ABC123/');
  final ctx = ProbeContext(Dio());

  test('photo Instagram : yt-dlp « no video » → média de la page', () async {
    final ytdlp = _FakeYtdlp(
      const ResolveFailure(
        'ERROR: [Instagram] ABC123: There is no video in this post',
      ),
    );
    final page = _FakePage(_photo);
    final r = PlatformResolver(
      ytdlpLocator: YtdlpLocator(),
      ytdlp: ytdlp,
      pageFallback: page,
      ytdlpSupported: true,
    );
    final out = await r.resolve(uri, ctx);
    expect(out, same(_photo));
    expect(page.calls, 1);
  });

  test(
    'vidéo inaccessible (connexion requise) : erreur yt-dlp conservée',
    () async {
      const failure = ResolveFailure('ERROR: login required');
      final page = _FakePage(_photo);
      final r = PlatformResolver(
        ytdlpLocator: YtdlpLocator(),
        ytdlp: _FakeYtdlp(failure),
        pageFallback: page,
        ytdlpSupported: true,
      );
      expect(await r.resolve(uri, ctx), same(failure));
      expect(page.calls, 0);
    },
  );

  test('sans yt-dlp (iOS) : page puis message clair', () async {
    final ytdlp = _FakeYtdlp(const ResolveFailure('ne doit pas être appelé'));
    final r = PlatformResolver(
      ytdlpLocator: YtdlpLocator(),
      ytdlp: ytdlp,
      pageFallback: _FakePage(const ResolveFailure('rien dans la page')),
      ytdlpSupported: false,
    );
    final out = await r.resolve(uri, ctx);
    expect(ytdlp.calls, 0);
    expect(out, isA<ResolveFailure>());
    expect((out as ResolveFailure).message, contains('instagram.com'));
    expect(out.message, contains('pas encore prises en charge'));
  });

  test('looksLikeNoVideo', () {
    expect(
      YtdlpPlatformExtractor.looksLikeNoVideo('Unsupported URL: https://x'),
      isTrue,
    );
    expect(
      YtdlpPlatformExtractor.looksLikeNoVideo('HTTP Error 403: Forbidden'),
      isFalse,
    );
  });
}
