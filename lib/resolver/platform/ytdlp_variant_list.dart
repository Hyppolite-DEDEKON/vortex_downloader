import 'package:extractor/extractor.dart';

import '../../downloads/extractor_download_headers.dart';
import '../../core/logging/vortex_logger.dart';
import '../../core/utils/file_name_utils.dart';
import '../../core/utils/format_utils.dart';
import '../analyzed_resource.dart';
import '../media_variant.dart';
import 'extractor_service.dart' show ExtractorService, YtdlpMime;
import 'ytdlp_format_pick.dart';
import 'ytdlp_json_cache.dart';
import 'ytdlp_locator.dart';

/// Un format yt-dlp, quelle que soit sa source (plugin Android ou JSON desktop).
class YtdlpFormatEntry {
  const YtdlpFormatEntry({
    required this.url,
    this.formatId,
    this.formatNote,
    this.ext,
    this.vcodec,
    this.acodec,
    this.height,
    this.tbr,
    this.filesize,
  });

  factory YtdlpFormatEntry.fromVideoFormat(VideoFormat f) => YtdlpFormatEntry(
    url: f.url?.trim() ?? '',
    formatId: f.formatId,
    formatNote: f.formatNote,
    ext: f.ext,
    vcodec: f.vcodec,
    acodec: f.acodec,
    height: f.height,
    tbr: f.tbr,
    filesize: f.filesize,
  );

  factory YtdlpFormatEntry.fromJson(Map<String, dynamic> raw) =>
      YtdlpFormatEntry(
        url: (raw['url'] as String?)?.trim() ?? '',
        formatId: raw['format_id']?.toString(),
        formatNote: raw['format_note'] as String?,
        ext: raw['ext'] as String?,
        vcodec: raw['vcodec'] as String?,
        acodec: raw['acodec'] as String?,
        height: (raw['height'] as num?)?.toInt(),
        tbr: (raw['tbr'] as num?)?.round(),
        filesize:
            (raw['filesize'] as num?)?.toInt() ??
            (raw['filesize_approx'] as num?)?.toInt(),
      );

  final String url;
  final String? formatId;
  final String? formatNote;
  final String? ext;

  /// `null` = codec inconnu (≠ `'none'`, qui signifie piste absente).
  final String? vcodec;
  final String? acodec;
  final int? height;
  final int? tbr;
  final int? filesize;
}

abstract final class YtdlpVariantList {
  static Future<List<MediaVariant>> list(
    String pageUrl,
    YtdlpLocator locator,
  ) async {
    if (ExtractorService.isPlatform) {
      return _fromExtractor(pageUrl);
    }
    final bin = await locator.binary();
    if (bin == null) return const [];
    return _fromProcess(locator, pageUrl);
  }

  static Future<List<MediaVariant>> _fromExtractor(String pageUrl) async {
    try {
      if (!await ExtractorService.ensureReady()) return const [];
      final info = await ExtractorService.fetchVideoInfo(pageUrl);
      return build(
        pageUrl: pageUrl,
        title: (info.title ?? 'video').trim(),
        thumbnail: info.thumbnail,
        defaultExt: info.ext,
        formats: [
          for (final f in info.formats ?? const <VideoFormat?>[])
            if (f != null) YtdlpFormatEntry.fromVideoFormat(f),
        ],
        fallback: YtdlpFormatPick.bestMuxed(info),
        canMerge: true,
      );
    } catch (e, st) {
      VortexLog.ytdlp.fine('Variantes extractor indisponibles : $e', e, st);
      return const [];
    }
  }

  static Future<List<MediaVariant>> _fromProcess(
    YtdlpLocator locator,
    String pageUrl,
  ) async {
    Map<String, dynamic> json;
    try {
      json = await YtdlpJsonCache.fetch(pageUrl, locator);
    } catch (_) {
      return const [];
    }
    final formats = json['formats'] as List<dynamic>? ?? [];
    return build(
      pageUrl: pageUrl,
      title: (json['title'] as String? ?? 'video').trim(),
      thumbnail: json['thumbnail'] as String?,
      defaultExt: json['ext'] as String?,
      formats: [
        for (final raw in formats)
          if (raw is Map<String, dynamic>) YtdlpFormatEntry.fromJson(raw),
      ],
      fallback: YtdlpFormatPick.bestMuxedFromJson(json),
      canMerge: false,
    );
  }

  /// Construit les choix proposés : vidéos complètes (dont la fusion
  /// yt-dlp + FFmpeg si [canMerge]) puis audio seul en option.
  /// Jamais de piste vidéo sans son.
  static List<MediaVariant> build({
    required String pageUrl,
    required String title,
    required List<YtdlpFormatEntry> formats,
    String? thumbnail,
    String? defaultExt,
    VideoFormat? fallback,
    required bool canMerge,
  }) {
    final safeTitle = FileNameUtils.sanitize(title);
    final thumb = normalizeThumbnailUrl(thumbnail);

    final muxed = <MediaVariant>[];
    final audioOnly = <MediaVariant>[];
    var hasVideoOnlyTrack = false;

    for (final f in formats) {
      if (!f.url.startsWith('http')) continue;
      final ext = (f.ext ?? defaultExt ?? 'mp4').replaceAll('.', '');
      final kind = YtdlpFormatPick.classify(
        vcodec: f.vcodec,
        acodec: f.acodec,
        ext: ext,
      );
      switch (kind) {
        case YtdlpTrackKind.none:
          continue;
        case YtdlpTrackKind.videoOnly:
          // Pas proposé seul (fichier sans son), mais rend la fusion possible.
          hasVideoOnlyTrack = true;
          continue;
        case YtdlpTrackKind.muxed:
          muxed.add(_variant(f, ext, kind, safeTitle, thumb));
        case YtdlpTrackKind.audioOnly:
          audioOnly.add(_variant(f, ext, kind, safeTitle, thumb));
      }
    }

    final fallbackVariant = _variantFromVideoFormat(
      fallback,
      title: safeTitle,
      thumb: thumb,
      defaultExt: defaultExt,
    );
    if (fallbackVariant != null) muxed.add(fallbackVariant);

    // Fusion DASH : indispensable quand aucun fichier complet n’existe, et
    // toujours proposée pour Facebook (les fichiers `sd`/`hd` sont en basse
    // qualité, les meilleures pistes sont en DASH séparé).
    final wantsMerge =
        muxed.isEmpty || YtdlpFormatPick.prefersMergedDownload(pageUrl);
    final out = <MediaVariant>[
      if (canMerge && hasVideoOnlyTrack && wantsMerge)
        _mergedVariant(pageUrl, safeTitle, thumb),
      ...muxed,
    ];

    final hasVideo = out.isNotEmpty;
    // Sans vidéo complète possible : on ne liste l’audio que si la source
    // n’a vraiment aucune image (sinon on laisserait choisir l’audio par erreur).
    if (hasVideo || !hasVideoOnlyTrack) {
      for (final a in audioOnly) {
        out.add(
          hasVideo
              ? MediaVariant(
                  id: a.id,
                  label: '${a.label} · audio seul',
                  resource: a.resource,
                  sortKey: a.sortKey,
                )
              : a,
        );
      }
    }

    out.sort((a, b) => b.sortKey.compareTo(a.sortKey));
    return _dedupeByUrl(out);
  }

  static MediaVariant _variant(
    YtdlpFormatEntry f,
    String ext,
    YtdlpTrackKind kind,
    String title,
    String? thumb,
  ) {
    final fileName = title.endsWith('.$ext') ? title : '$title.$ext';
    final vcodec = f.vcodec ?? '';
    final acodec = f.acodec ?? '';
    final mime = kind == YtdlpTrackKind.audioOnly
        ? _audioMime(ext, vcodec: vcodec, acodec: acodec)
        : YtdlpMime.fromCodecs(ext, vcodec: vcodec, acodec: acodec);
    final contentKind = kind == YtdlpTrackKind.audioOnly
        ? ContentKind.audio
        : ContentKind.video;
    return MediaVariant(
      id: f.formatId ?? '${f.url.hashCode}',
      label: _label(
        formatNote: f.formatNote,
        formatId: f.formatId,
        height: f.height,
        ext: ext,
        filesize: f.filesize,
      ),
      sortKey: f.height ?? f.tbr ?? _qualityRank(f.formatId),
      resource: AnalyzedResource(
        finalUrl: f.url,
        fileName: fileName,
        mimeType: mime,
        totalBytes: f.filesize,
        supportsResume: false,
        resolverName: 'yt-dlp',
        contentKind: contentKind,
        thumbnailUrl: thumb,
      ),
    );
  }

  static String? _audioMime(
    String ext, {
    required String vcodec,
    required String acodec,
  }) {
    switch (ext.toLowerCase()) {
      case 'mp4':
        return 'audio/mp4';
      case 'webm':
        return 'audio/webm';
      default:
        return YtdlpMime.fromCodecs(ext, vcodec: 'none', acodec: acodec);
    }
  }

  static MediaVariant _mergedVariant(
    String pageUrl,
    String title,
    String? thumb,
  ) {
    final fileName = title.endsWith('.mp4') ? title : '$title.mp4';
    return MediaVariant(
      id: 'merged_best',
      label: 'Meilleure qualité · mp4',
      sortKey: 1_000_000,
      resource: AnalyzedResource(
        finalUrl: pageUrl,
        fileName: fileName,
        mimeType: 'video/mp4',
        supportsResume: false,
        resolverName: 'yt-dlp',
        contentKind: ContentKind.video,
        thumbnailUrl: thumb,
        downloadHeaders: ExtractorDownloadHeaders.mergedForPageUrl(pageUrl),
      ),
    );
  }

  static MediaVariant? _variantFromVideoFormat(
    VideoFormat? format, {
    required String title,
    required String? thumb,
    required String? defaultExt,
  }) {
    if (format == null) return null;
    final entry = YtdlpFormatEntry.fromVideoFormat(format);
    if (!entry.url.startsWith('http')) return null;
    final ext = (entry.ext ?? defaultExt ?? 'mp4').replaceAll('.', '');
    final kind = YtdlpFormatPick.classify(
      vcodec: entry.vcodec,
      acodec: entry.acodec,
      ext: ext,
    );
    if (kind != YtdlpTrackKind.muxed) return null;
    final v = _variant(entry, ext, kind, title, thumb);
    return MediaVariant(
      id: 'muxed_best_${v.id}',
      label: v.label,
      resource: v.resource,
      sortKey: v.sortKey,
    );
  }

  /// Formats Facebook sans résolution : `hd` > `sd`.
  static int _qualityRank(String? formatId) {
    switch (formatId?.toLowerCase()) {
      case 'hd':
        return 2;
      case 'sd':
        return 1;
      default:
        return 0;
    }
  }

  static String _label({
    String? formatNote,
    String? formatId,
    int? height,
    required String ext,
    int? filesize,
  }) {
    final parts = <String>[];
    if (height != null && height > 0) {
      parts.add('${height}p');
    } else if (formatNote != null && formatNote.isNotEmpty) {
      parts.add(formatNote);
    } else if (formatId == 'hd' || formatId == 'sd') {
      parts.add(formatId!.toUpperCase());
    }
    parts.add(ext);
    if (filesize != null) parts.add(FormatUtils.formatBytes(filesize));
    return parts.join(' · ');
  }

  static List<MediaVariant> _dedupeByUrl(List<MediaVariant> list) {
    final seen = <String>{};
    return list.where((v) => seen.add(v.resource.finalUrl)).toList();
  }
}
