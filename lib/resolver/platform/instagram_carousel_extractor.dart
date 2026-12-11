import 'dart:convert';
import 'dart:io';

import 'package:extractor/extractor.dart';
import 'package:path/path.dart' as p;

import '../../core/logging/vortex_logger.dart';
import '../../core/utils/file_name_utils.dart';
import '../analyzed_resource.dart';
import '../resolve_result.dart';
import 'extractor_service.dart';
import 'ytdlp_format_pick.dart';
import 'ytdlp_locator.dart';

/// Un élément de carrousel : photo (pleine résolution) ou vidéo muxée.
class CarouselItem {
  const CarouselItem({
    required this.url,
    required this.isVideo,
    this.ext,
    this.title,
    this.thumbnailUrl,
  });

  final String url;
  final bool isVideo;
  final String? ext;
  final String? title;
  final String? thumbnailUrl;
}

/// Source des éléments d’un post (yt-dlp Android ou binaire desktop).
typedef CarouselItemsLoader =
    Future<List<CarouselItem>> Function(String pageUrl);

/// Posts Instagram photo / carrousel : yt-dlp échoue (« No video formats
/// found ») sur les images. Relancé avec `--ignore-no-formats-error`, il
/// expose quand même chaque élément, dont l’image pleine résolution en
/// miniature.
class InstagramCarouselExtractor {
  InstagramCarouselExtractor(
    YtdlpLocator locator, {
    CarouselItemsLoader? loader,
  }) : _loader = loader ?? _defaultLoader(locator);

  final CarouselItemsLoader _loader;

  static const _ttl = Duration(minutes: 4);
  static const maxItems = 20; // limite Instagram d’un carrousel
  static final _cache = <String, (DateTime, ResolveResult)>{};
  static final _inflight = <String, Future<ResolveResult>>{};

  static void clearCache() {
    _cache.clear();
    _inflight.clear();
  }

  static bool matchesHost(String host) {
    final h = host.toLowerCase();
    return h == 'instagram.com' || h.endsWith('.instagram.com');
  }

  Future<ResolveResult> resolve(String pageUrl) {
    final key = pageUrl.trim();
    final hit = _cache[key];
    if (hit != null && DateTime.now().difference(hit.$1) < _ttl) {
      return Future.value(hit.$2);
    }
    return _inflight[key] ??= _resolve(key)
        .then((r) {
          if (r is ResolveSuccess) _cache[key] = (DateTime.now(), r);
          return r;
        })
        .whenComplete(() {
          _inflight.remove(key);
        });
  }

  Future<ResolveResult> _resolve(String pageUrl) async {
    VortexLog.ytdlp.info('Carrousel Instagram (photos) : $pageUrl');
    final List<CarouselItem> items;
    try {
      items = await _loader(pageUrl);
    } catch (e) {
      VortexLog.ytdlp.fine('Carrousel Instagram indisponible : $e');
      return ResolveFailure('Carrousel Instagram : $e');
    }
    if (items.isEmpty) {
      return const ResolveFailure('Aucune photo trouvée dans ce post.');
    }
    final base = _baseTitle(items);
    final resources = <AnalyzedResource>[
      for (final (i, item) in items.indexed)
        _toResource(item, items.length == 1 ? base : '$base (${i + 1})'),
    ];
    VortexLog.ytdlp.info(
      'Carrousel Instagram → ${resources.length} élément(s) '
      '(${items.where((e) => !e.isVideo).length} photo(s))',
    );
    return ResolveSuccess(
      resources.first,
      bundle: resources.length > 1 ? resources : const [],
    );
  }

  static String _baseTitle(List<CarouselItem> items) {
    for (final item in items) {
      final t = item.title?.trim();
      if (t != null && t.isNotEmpty && t != 'null') return t;
    }
    return 'instagram';
  }

  static AnalyzedResource _toResource(CarouselItem item, String title) {
    final ext = (item.ext ?? (item.isVideo ? 'mp4' : _extFromUrl(item.url)))
        .replaceAll('.', '')
        .toLowerCase();
    final mime = item.isVideo
        ? 'video/mp4'
        : switch (ext) {
            'png' => 'image/png',
            'webp' => 'image/webp',
            'heic' => 'image/heic',
            _ => 'image/jpeg',
          };
    return AnalyzedResource(
      finalUrl: item.url,
      fileName: FileNameUtils.sanitize('$title.$ext'),
      mimeType: mime,
      resolverName: 'yt-dlp',
      contentKind: item.isVideo ? ContentKind.video : ContentKind.image,
      thumbnailUrl: normalizeThumbnailUrl(item.thumbnailUrl ?? item.url),
    );
  }

  static String _extFromUrl(String url) {
    final path = Uri.tryParse(url)?.path ?? '';
    final ext = p.extension(path).replaceAll('.', '').toLowerCase();
    return const {'jpg', 'jpeg', 'png', 'webp', 'heic'}.contains(ext)
        ? ext
        : 'jpg';
  }

  static CarouselItemsLoader _defaultLoader(YtdlpLocator locator) {
    if (ExtractorService.isPlatform) return _loadAndroid;
    return (url) => _loadDesktop(url, locator);
  }

  /// Le plugin Android ne renvoie que le premier élément d’une playlist :
  /// un appel par élément (`--playlist-items i`) jusqu’à épuisement.
  static Future<List<CarouselItem>> _loadAndroid(String pageUrl) async {
    if (!await ExtractorService.ensureReady()) {
      throw StateError('extractor indisponible');
    }
    final items = <CarouselItem>[];
    final seenIds = <String>{};
    for (var i = 1; i <= maxItems; i++) {
      final VideoInfo info;
      try {
        info = await YoutubeDLFlutter.instance.getVideoInfoWithOptions(
          pageUrl,
          {
            '--playlist-items': '$i',
            // Le plugin n’accepte que des paires clé/valeur : la « valeur »
            // est ici un second drapeau sans argument.
            '--ignore-no-formats-error': '--no-warnings',
          },
        );
      } catch (e) {
        if (items.isEmpty) rethrow;
        break; // au-delà du dernier élément : sortie vide → exception
      }
      final id = info.id;
      if (id != null && !seenIds.add(id)) break; // post simple : même élément
      final item = _fromVideoInfo(info);
      if (item != null) items.add(item);
      if (id == null) break;
    }
    return items;
  }

  static CarouselItem? _fromVideoInfo(VideoInfo info) {
    final video = YtdlpFormatPick.bestMuxed(info);
    if (video?.url != null && video!.url!.startsWith('http')) {
      return CarouselItem(
        url: video.url!,
        isVideo: true,
        ext: video.ext ?? info.ext,
        title: info.title,
        thumbnailUrl: info.thumbnail,
      );
    }
    final image = normalizeThumbnailUrl(info.thumbnail);
    if (image == null) return null;
    return CarouselItem(url: image, isVideo: false, title: info.title);
  }

  static Future<List<CarouselItem>> _loadDesktop(
    String pageUrl,
    YtdlpLocator locator,
  ) async {
    final bin = await locator.binary();
    if (bin == null) throw StateError('yt-dlp absent');
    final result = await Process.run(
      bin,
      ['-J', '--ignore-no-formats-error', '--no-warnings', pageUrl],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (result.exitCode != 0) {
      throw StateError((result.stderr as String).trim());
    }
    final json = jsonDecode(result.stdout as String) as Map<String, dynamic>;
    return itemsFromJson(json);
  }

  /// JSON `-J` (post simple ou playlist avec `entries`).
  static List<CarouselItem> itemsFromJson(Map<String, dynamic> json) {
    final entries = json['entries'];
    final nodes = entries is List
        ? entries.whereType<Map<String, dynamic>>()
        : [json];
    final parentTitle = json['title'] as String?;
    final out = <CarouselItem>[];
    for (final e in nodes.take(maxItems)) {
      final title = (e['title'] as String?) ?? parentTitle;
      final video = YtdlpFormatPick.bestMuxedFromJson(e);
      if (video?.url != null && video!.url!.startsWith('http')) {
        out.add(
          CarouselItem(
            url: video.url!,
            isVideo: true,
            ext: video.ext ?? e['ext'] as String?,
            title: title,
            thumbnailUrl: e['thumbnail'] as String?,
          ),
        );
        continue;
      }
      final image = normalizeThumbnailUrl(_bestThumbnail(e));
      if (image != null) {
        out.add(CarouselItem(url: image, isVideo: false, title: title));
      }
    }
    return out;
  }

  static String? _bestThumbnail(Map<String, dynamic> e) {
    final thumbs = e['thumbnails'];
    if (thumbs is List) {
      String? best;
      var bestArea = -1;
      for (final t in thumbs.whereType<Map<String, dynamic>>()) {
        final url = t['url'] as String?;
        if (url == null) continue;
        final w = (t['width'] as num?)?.toInt() ?? 0;
        final h = (t['height'] as num?)?.toInt() ?? 0;
        // yt-dlp trie par préférence croissante : à aire égale, le dernier.
        if (w * h >= bestArea) {
          bestArea = w * h;
          best = url;
        }
      }
      if (best != null) return best;
    }
    return e['thumbnail'] as String?;
  }
}
