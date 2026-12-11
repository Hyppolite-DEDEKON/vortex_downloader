import '../../core/logging/vortex_logger.dart';
import '../resolver_contract.dart';
import '../../downloads/platform_download_headers.dart';
import '../resolve_result.dart';
import '../source_resolver.dart' show WebPageResolver;
import 'instagram_carousel_extractor.dart';
import 'streaming_hosts.dart';
import 'tiktok_platform_extractor.dart';
import 'youtube_platform_extractor.dart';
import 'ytdlp_platform_extractor.dart';
import 'ytdlp_locator.dart';

class PlatformResolver implements SourceResolver {
  PlatformResolver({
    required YtdlpLocator ytdlpLocator,
    YoutubePlatformExtractor? youtube,
    YtdlpPlatformExtractor? ytdlp,
    TiktokPlatformExtractor? tiktok,
    InstagramCarouselExtractor? instagramCarousel,
    SourceResolver? pageFallback,
    bool? ytdlpSupported,
  }) : _youtube = youtube ?? YoutubePlatformExtractor(),
       _ytdlp = ytdlp ?? YtdlpPlatformExtractor(ytdlpLocator),
       _tiktok = tiktok ?? TiktokPlatformExtractor(),
       _instagramCarousel =
           instagramCarousel ?? InstagramCarouselExtractor(ytdlpLocator),
       _pageFallbacks = pageFallback != null
           ? [pageFallback]
           : [
               WebPageResolver(headers: PlatformDownloadHeaders.browserPage()),
               // Instagram / Facebook : og:image réservé aux robots d’aperçu.
               WebPageResolver(headers: PlatformDownloadHeaders.crawlerPage()),
             ],
       _ytdlpSupported =
           ytdlpSupported ?? YtdlpPlatformExtractor.isSupportedOnThisDevice;

  final YoutubePlatformExtractor _youtube;
  final YtdlpPlatformExtractor _ytdlp;
  final TiktokPlatformExtractor _tiktok;
  final InstagramCarouselExtractor _instagramCarousel;
  final List<SourceResolver> _pageFallbacks;
  final bool _ytdlpSupported;

  @override
  String get name => 'Platform';

  @override
  Future<ResolveResult> resolve(Uri uri, ProbeContext ctx) async {
    final url = uri.toString();

    if (YoutubePlatformExtractor.matchesHost(uri.host)) {
      VortexLog.resolve.fine('Hôte YouTube détecté');
      final native = await _youtube.resolve(uri);
      if (native is ResolveSuccess) return native;
      VortexLog.resolve.fine('Repli YouTube via yt-dlp');
      final viaYtdlp = await _ytdlp.resolveOrUnsupported(
        url,
        quick: ctx.quickExtract,
      );
      if (viaYtdlp is ResolveSuccess) return viaYtdlp;
      if (viaYtdlp is ResolveFailure) return viaYtdlp;
      if (native is ResolveFailure) return native;
    }

    if (StreamingHosts.matches(uri.host)) {
      VortexLog.resolve.fine('Hôte streaming : ${uri.host}');
      if (TiktokPlatformExtractor.matchesHost(uri.host)) {
        final tiktok = await _tiktok.resolve(url);
        if (tiktok is ResolveSuccess) return tiktok;
        if (tiktok is ResolveFailure &&
            tiktok.message.contains('TikTok photo')) {
          VortexLog.resolve.fine(
            'Pas de repli yt-dlp pour carrousel TikTok photo',
          );
          return tiktok;
        }
        VortexLog.resolve.fine(
          'Repli TikTok via yt-dlp (${tiktok is ResolveFailure ? tiktok.message : 'échec scraper'})',
        );
      }
      return _viaYtdlpOrPage(uri, ctx);
    }

    return const ResolveUnsupported(
      'Pas d’extracteur plateforme pour cet hôte.',
    );
  }

  /// yt-dlp, puis repli sur le média déclaré par la page (og:image / og:video)
  /// quand il n’y a pas de vidéo (photo Instagram / Facebook…) ou pas de yt-dlp
  /// sur l’appareil (iOS).
  Future<ResolveResult> _viaYtdlpOrPage(Uri uri, ProbeContext ctx) async {
    ResolveResult? viaYtdlp;
    if (_ytdlpSupported) {
      viaYtdlp = await _ytdlp.resolve(uri.toString(), quick: ctx.quickExtract);
      if (viaYtdlp is ResolveSuccess) return viaYtdlp;
      final noVideo =
          viaYtdlp is ResolveFailure &&
          YtdlpPlatformExtractor.looksLikeNoVideo(viaYtdlp.message);
      if (!noVideo) return viaYtdlp;

      // Photo / carrousel Instagram : toutes les images en pleine résolution.
      if (InstagramCarouselExtractor.matchesHost(uri.host)) {
        final carousel = await _instagramCarousel.resolve(uri.toString());
        if (carousel is ResolveSuccess) return carousel;
      }
    }

    VortexLog.resolve.fine('Repli média de la page : ${uri.host}');
    for (final (i, fallback) in _pageFallbacks.indexed) {
      final page = await fallback.resolve(uri, ctx);
      if (page is ResolveSuccess) return page;
      VortexLog.resolve.fine(
        'Repli page ${i + 1}/${_pageFallbacks.length} sans média : '
        '${switch (page) {
          ResolveFailure(:final message) => message,
          ResolveUnsupported(:final message) => message,
          ResolveSuccess() => '',
        }}',
      );
    }

    if (!_ytdlpSupported) {
      return ResolveFailure(
        YtdlpPlatformExtractor.unsupportedOnDeviceMessage(uri.host),
      );
    }
    return viaYtdlp!;
  }
}

class YtdlpResolver implements SourceResolver {
  YtdlpResolver(YtdlpLocator locator)
    : _ytdlp = YtdlpPlatformExtractor(locator);

  final YtdlpPlatformExtractor _ytdlp;

  @override
  String get name => 'yt-dlp';

  @override
  Future<ResolveResult> resolve(Uri uri, ProbeContext ctx) async {
    return _ytdlp.resolveOrUnsupported(uri.toString(), quick: ctx.quickExtract);
  }
}
