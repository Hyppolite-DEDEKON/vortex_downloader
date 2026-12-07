import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../core/utils/url_security.dart';

/// Extrait une URL http(s) d’un partage système (texte, lien, message).
abstract final class SharedUrlExtract {
  static String? fromText(String raw) {
    final direct = UrlSecurity.parseAndValidate(raw);
    if (direct != null) {
      return UrlSecurity.normalize(direct).toString();
    }
    final match = RegExp(
      r'https?://[^\s<>\[\]()\"]+',
      caseSensitive: false,
    ).firstMatch(raw);
    if (match == null) return null;
    var candidate = match.group(0)!;
    while (candidate.isNotEmpty &&
        RegExp(r'[.,;:!?)}\]]$').hasMatch(candidate)) {
      candidate = candidate.substring(0, candidate.length - 1);
    }
    final uri = UrlSecurity.parseAndValidate(candidate);
    if (uri == null) return null;
    return UrlSecurity.normalize(uri).toString();
  }

  static String? fromSharedMedia(List<SharedMediaFile> files) {
    for (final f in files) {
      if (f.type == SharedMediaType.text ||
          f.type == SharedMediaType.url ||
          (f.mimeType?.startsWith('text/') ?? false)) {
        final url = fromText(f.path);
        if (url != null) return url;
      }
      if (f.message != null && f.message!.trim().isNotEmpty) {
        final url = fromText(f.message!);
        if (url != null) return url;
      }
      if (f.path.startsWith('http://') || f.path.startsWith('https://')) {
        final url = fromText(f.path);
        if (url != null) return url;
      }
    }
    return null;
  }

  static bool hasLocalMediaOnly(List<SharedMediaFile> files) {
    if (files.isEmpty) return false;
    return files.every(
      (f) =>
          f.type == SharedMediaType.image ||
          f.type == SharedMediaType.video ||
          f.type == SharedMediaType.file,
    );
  }
}