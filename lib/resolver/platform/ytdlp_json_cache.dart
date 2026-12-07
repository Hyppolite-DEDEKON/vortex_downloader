import 'dart:convert';
import 'dart:io';

import '../../core/logging/vortex_logger.dart';
import 'ytdlp_locator.dart';

/// Cache JSON yt-dlp (-J) pour éviter plusieurs processus sur un même lien.
abstract final class YtdlpJsonCache {
  static const ttl = Duration(minutes: 4);

  static final _cache = <String, _JsonEntry>{};
  static final _inflight = <String, Future<Map<String, dynamic>>>{};

  static String _key(String url) => url.trim();

  static void invalidate([String? url]) {
    if (url == null) {
      _cache.clear();
      _inflight.clear();
      return;
    }
    final k = _key(url);
    _cache.remove(k);
    _inflight.remove(k);
  }

  static Future<Map<String, dynamic>> fetch(
    String pageUrl,
    YtdlpLocator locator,
  ) async {
    final key = _key(pageUrl);
    final hit = _cache[key];
    if (hit != null && DateTime.now().difference(hit.at) < ttl) {
      VortexLog.ytdlp.fine('yt-dlp JSON cache hit ($pageUrl)');
      return hit.json;
    }

    final pending = _inflight[key];
    if (pending != null) return pending;

    final future = _load(pageUrl, locator).then((json) {
      _cache[key] = _JsonEntry(json, DateTime.now());
      _inflight.remove(key);
      return json;
    }).catchError((Object e) {
      _inflight.remove(key);
      throw e;
    });
    _inflight[key] = future;
    return future;
  }

  static Future<Map<String, dynamic>> _load(
    String pageUrl,
    YtdlpLocator locator,
  ) async {
    final bin = await locator.binary();
    if (bin == null) {
      throw StateError('yt-dlp indisponible');
    }
    VortexLog.ytdlp.fine('yt-dlp JSON extraction : $pageUrl');
    final result = await Process.run(
      bin,
      ['--no-playlist', '--no-warnings', '-J', pageUrl],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (result.exitCode != 0) {
      throw StateError((result.stderr as String).trim());
    }
    return jsonDecode(result.stdout as String) as Map<String, dynamic>;
  }
}

class _JsonEntry {
  _JsonEntry(this.json, this.at);
  final Map<String, dynamic> json;
  final DateTime at;
}