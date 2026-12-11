import 'package:extractor/extractor.dart';

/// Contenu d’un format yt-dlp, déduit de ses codecs.
enum YtdlpTrackKind { muxed, videoOnly, audioOnly, none }

/// Sélection des formats yt-dlp (vidéo + audio dans le même fichier).
abstract final class YtdlpFormatPick {
  /// Fusion DASH — pas de repli sur `best` vidéo seule (sinon fichier sans son).
  static const mergedFormatSelector = 'bv*+ba/b[acodec!=none][vcodec!=none]';

  static const mergedFormatSelectorCompat =
      'bestvideo+bestaudio/b[acodec!=none][vcodec!=none]';

  /// Meta/Facebook : flux DASH séparés (sans filtre `ext=` trop strict).
  static const facebookMergedFormatSelector =
      'bestvideo*+bestaudio/bestvideo+bestaudio';

  static bool prefersMergedDownload(String pageUrl) {
    final host = Uri.tryParse(pageUrl)?.host.toLowerCase() ?? '';
    return host.contains('facebook') ||
        host.contains('fb.watch') ||
        host == 'fb.me';
  }

  static String mergeSelectorForPageUrl(String pageUrl) {
    if (prefersMergedDownload(pageUrl)) {
      return facebookMergedFormatSelector;
    }
    return mergedFormatSelector;
  }

  /// Options yt-dlp pour forcer le mux en MP4 (via FFmpeg embarqué).
  static Map<String?, String?> get mergeDownloadOptions => {
    '--merge-output-format': 'mp4',
  };

  /// Fusion DASH plafonnée à [maxHeight] (YouTube HD, etc.).
  static String formatMergeMaxHeight(int maxHeight) =>
      'bv*[height<=$maxHeight]+ba/b[height<=$maxHeight]';

  static VideoFormat? bestMuxed(VideoInfo info) {
    final direct = info.url?.trim();
    if (direct != null && direct.startsWith('http')) {
      final v = info.vcodec ?? '';
      final a = info.acodec ?? '';
      if (_hasTrack(v) && _hasTrack(a)) {
        return VideoFormat(
          url: direct,
          ext: info.ext,
          filesize: null,
          vcodec: v,
          acodec: a,
          width: info.width,
          height: info.height,
          formatId: 'default',
        );
      }
    }

    final formats = info.formats;
    if (formats == null || formats.isEmpty) return null;

    VideoFormat? best;
    for (final f in formats) {
      if (f == null) continue;
      final url = f.url?.trim();
      if (url == null || !url.startsWith('http')) continue;
      if (!_hasTrack(f.vcodec) || !_hasTrack(f.acodec)) continue;
      final h = f.height ?? 0;
      final bestH = best?.height ?? 0;
      if (best == null || h > bestH) best = f;
    }
    return best;
  }

  static VideoFormat? bestMuxedFromJson(Map<String, dynamic> json) {
    final direct = (json['url'] as String?)?.trim();
    if (direct != null && direct.startsWith('http')) {
      final v = json['vcodec'] as String? ?? 'none';
      final a = json['acodec'] as String? ?? 'none';
      if (_hasTrack(v) && _hasTrack(a)) {
        return VideoFormat(
          url: direct,
          ext: json['ext'] as String?,
          filesize: json['filesize'] as int?,
          vcodec: v,
          acodec: a,
          height: json['height'] as int?,
          formatId: 'default',
        );
      }
    }

    final formats = json['formats'] as List<dynamic>? ?? [];
    VideoFormat? best;
    for (final raw in formats) {
      if (raw is! Map<String, dynamic>) continue;
      final url = (raw['url'] as String?)?.trim();
      if (url == null || !url.startsWith('http')) continue;
      final vcodec = raw['vcodec'] as String? ?? 'none';
      final acodec = raw['acodec'] as String? ?? 'none';
      if (!_hasTrack(vcodec) || !_hasTrack(acodec)) continue;
      final height = raw['height'] as int?;
      final h = height ?? 0;
      final bestH = best?.height ?? 0;
      if (best == null || h > bestH) {
        best = VideoFormat(
          url: url,
          ext: raw['ext'] as String?,
          filesize: raw['filesize'] as int? ?? raw['filesize_approx'] as int?,
          vcodec: vcodec,
          acodec: acodec,
          height: height,
          formatNote: raw['format_note'] as String?,
          formatId: raw['format_id']?.toString(),
        );
      }
    }
    return best;
  }

  /// Format déjà sélectionné par yt-dlp (`-f`) avec piste vidéo et audio.
  static VideoFormat? selectedMuxedFromInfo(VideoInfo info) {
    final url = info.url?.trim();
    if (url == null || !url.startsWith('http')) return null;
    final v = info.vcodec ?? 'none';
    final a = info.acodec ?? 'none';
    if (!_hasTrack(v) || !_hasTrack(a)) return null;
    return VideoFormat(
      url: url,
      ext: info.ext,
      filesize: null,
      vcodec: v,
      acodec: a,
      width: info.width,
      height: info.height,
      formatId: 'selected',
    );
  }

  /// Piste vidéo + piste audio explicites (IDs yt-dlp) — le plus fiable pour Facebook.
  static String? dashTracksMergeSelector(VideoInfo info) {
    VideoFormat? bestVideo;
    VideoFormat? bestAudio;
    for (final raw in info.formats ?? const <VideoFormat?>[]) {
      final f = raw;
      if (f == null) continue;
      final id = f.formatId?.trim();
      if (id == null || id.isEmpty) continue;
      final url = f.url?.trim();
      if (url == null || !url.startsWith('http')) continue;

      final v = f.vcodec ?? 'none';
      final a = f.acodec ?? 'none';
      final hasV = _hasTrack(v);
      final hasA = _hasTrack(a);
      if (hasV && !hasA) {
        final h = f.height ?? 0;
        final bestH = bestVideo?.height ?? 0;
        if (bestVideo == null || h > bestH) bestVideo = f;
      } else if (hasA && !hasV) {
        final score = f.tbr ?? f.filesize ?? 0;
        final bestScore = bestAudio?.tbr ?? bestAudio?.filesize ?? 0;
        if (bestAudio == null || score > bestScore) bestAudio = f;
      }
    }
    if (bestVideo == null || bestAudio == null) return null;
    return '${bestVideo.formatId}+${bestAudio.formatId}';
  }

  static const _videoExts = {'mp4', 'm4v', 'webm', 'mov', 'mkv', 'flv', '3gp'};
  static const _audioExts = {
    'm4a',
    'mp3',
    'aac',
    'opus',
    'ogg',
    'oga',
    'wav',
    'flac',
  };

  /// Classe un format selon la convention yt-dlp : `'none'` = piste absente,
  /// codec vide / null = inconnu (yt-dlp le suppose alors présent).
  ///
  /// Facebook renvoie ses fichiers progressifs `sd` / `hd` (vidéo + son) sans
  /// aucun codec : ils doivent être vus comme vidéo complète, pas ignorés.
  static YtdlpTrackKind classify({
    String? vcodec,
    String? acodec,
    String? ext,
  }) {
    final v = _codecState(vcodec);
    final a = _codecState(acodec);
    if (v == _Codec.absent && a == _Codec.absent) return YtdlpTrackKind.none;
    if (v == _Codec.absent) return YtdlpTrackKind.audioOnly;
    if (a == _Codec.absent) return YtdlpTrackKind.videoOnly;
    if (v == _Codec.present) return YtdlpTrackKind.muxed;
    // Vidéo inconnue : on s’appuie sur l’extension.
    final e = (ext ?? '').replaceAll('.', '').toLowerCase();
    if (_audioExts.contains(e)) return YtdlpTrackKind.audioOnly;
    if (a == _Codec.present && e.isEmpty) return YtdlpTrackKind.audioOnly;
    if (_videoExts.contains(e)) return YtdlpTrackKind.muxed;
    return YtdlpTrackKind.none;
  }

  static _Codec _codecState(String? codec) {
    final c = codec?.trim().toLowerCase();
    if (c == null || c.isEmpty || c == 'null') return _Codec.unknown;
    if (c == 'none') return _Codec.absent;
    return _Codec.present;
  }

  static bool _hasTrack(String? codec) =>
      codec != null && codec.isNotEmpty && codec != 'none';
}

enum _Codec { present, absent, unknown }
