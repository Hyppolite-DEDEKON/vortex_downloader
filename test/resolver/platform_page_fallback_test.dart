import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vortex/resolver/analyzed_resource.dart';
import 'package:vortex/resolver/platform/instagram_carousel_extractor.dart';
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
  // Pas de vrai yt-dlp en test : carrousel vide → repli page.
  final noCarousel = InstagramCarouselExtractor(
    YtdlpLocator(),
    loader: (_) async => const [],
  );
  setUp(InstagramCarouselExtractor.clearCache);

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
      instagramCarousel: noCarousel,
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
        instagramCarousel: noCarousel,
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

  test('carrousel photo : toutes les images, avant le repli page', () async {
    final page = _FakePage(_photo);
    final r = PlatformResolver(
      ytdlpLocator: YtdlpLocator(),
      ytdlp: _FakeYtdlp(
        const ResolveFailure('ERROR: [Instagram] A1: No video formats found!'),
      ),
      instagramCarousel: InstagramCarouselExtractor(
        YtdlpLocator(),
        loader: (_) async => const [
          CarouselItem(
            url: 'https://cdn.example/a.jpg?x=1',
            isVideo: false,
            title: 'Post by someone',
          ),
          CarouselItem(url: 'https://cdn.example/b.webp', isVideo: false),
          CarouselItem(url: 'https://cdn.example/c.mp4', isVideo: true),
        ],
      ),
      pageFallback: page,
      ytdlpSupported: true,
    );
    final out = await r.resolve(uri, ctx) as ResolveSuccess;
    expect(page.calls, 0);
    expect(out.bundle.map((e) => e.fileName), [
      'Post by someone (1).jpg',
      'Post by someone (2).webp',
      'Post by someone (3).mp4',
    ]);
    expect(out.bundle.map((e) => e.contentKind), [
      ContentKind.image,
      ContentKind.image,
      ContentKind.video,
    ]);
    expect(out.resource, same(out.bundle.first));
  });

  test('photo unique : pas de lot, nom sans numéro', () async {
    final out =
        await InstagramCarouselExtractor(
              YtdlpLocator(),
              loader: (_) async => const [
                CarouselItem(url: 'https://cdn.example/a.jpg', isVideo: false),
              ],
            ).resolve('https://www.instagram.com/p/SINGLE/')
            as ResolveSuccess;
    expect(out.bundle, isEmpty);
    expect(out.resource.fileName, 'instagram.jpg');
  });

  test('JSON -J : meilleure miniature par entrée, vidéo muxée', () {
    final items = InstagramCarouselExtractor.itemsFromJson({
      'title': 'Post by x',
      'entries': [
        {
          'thumbnails': [
            {'url': 'https://cdn/s640.jpg', 'width': 640, 'height': 640},
            {'url': 'https://cdn/full.jpg', 'width': 1440, 'height': 1440},
            {'url': 'https://cdn/s320.jpg', 'width': 320, 'height': 320},
          ],
        },
        {
          'url': 'https://cdn/v.mp4',
          'ext': 'mp4',
          'vcodec': 'avc1',
          'acodec': 'mp4a',
        },
      ],
    });
    expect(items.map((e) => e.url), [
      'https://cdn/full.jpg',
      'https://cdn/v.mp4',
    ]);
    expect(items.map((e) => e.isVideo), [false, true]);
    expect(items.first.title, 'Post by x');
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
