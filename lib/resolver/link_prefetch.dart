import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../core/logging/vortex_logger.dart';
import '../core/utils/url_security.dart';
import 'platform/extractor_service.dart';
import 'platform/ytdlp_json_cache.dart';
import 'resolve_result.dart';

/// Cache de résolution + pré-chargement silencieux à l’accueil.
class LinkResolveState {
  const LinkResolveState({
    this.url,
    this.result,
    this.resolvedAt,
    this.resolving = false,
  });

  final String? url;
  final ResolveResult? result;
  final DateTime? resolvedAt;
  final bool resolving;

  LinkResolveState copyWith({
    String? url,
    ResolveResult? result,
    DateTime? resolvedAt,
    bool? resolving,
    bool clearResult = false,
  }) {
    return LinkResolveState(
      url: url ?? this.url,
      result: clearResult ? null : (result ?? this.result),
      resolvedAt: resolvedAt ?? this.resolvedAt,
      resolving: resolving ?? this.resolving,
    );
  }
}

class LinkResolveNotifier extends Notifier<LinkResolveState> {
  Timer? _debounce;
  Future<ResolveResult>? _inFlight;
  String? _inFlightUrl;

  /// Durée pendant laquelle un résultat réussi est réutilisé au tap Télécharger.
  static const prefetchTtl = Duration(minutes: 4);

  @override
  LinkResolveState build() => const LinkResolveState();

  void invalidate() {
    VortexLog.app.fine(
      'prefetch.invalidate (était url=${state.url} resolving=${state.resolving})',
    );
    _debounce?.cancel();
    _inFlight = null;
    _inFlightUrl = null;
    ExtractorService.invalidateInfoCache();
    YtdlpJsonCache.invalidate();
    state = const LinkResolveState();
  }

  /// Pré-charge en arrière-plan (debounce pour la saisie au clavier).
  void schedule(String raw) => _enqueue(raw, immediate: false);

  /// Pré-charge tout de suite (presse-papiers, collage, lien détecté).
  void scheduleNow(String raw) => _enqueue(raw, immediate: true, from: 'now');

  void _enqueue(
    String raw, {
    required bool immediate,
    String from = 'debounce',
  }) {
    final normalized = _normalize(raw);
    if (normalized == null) {
      VortexLog.app.fine('prefetch.$from : URL invalide raw=$raw');
      invalidate();
      return;
    }
    if (state.url == normalized &&
        _isPrefetchFresh(normalized) &&
        state.result is ResolveSuccess) {
      VortexLog.app.fine('prefetch.$from : cache frais pour $normalized');
      return;
    }
    if (_inFlightUrl == normalized && _inFlight != null) {
      VortexLog.app.fine('prefetch.$from : déjà en vol $normalized');
      return;
    }
    VortexLog.app.info(
      'prefetch.$from : planifié $normalized '
      '(précédent=${state.url} immediate=$immediate)',
    );
    _debounce?.cancel();
    state = state.copyWith(url: normalized, resolving: true, clearResult: true);
    if (immediate) {
      unawaited(_resolve(normalized, quick: true));
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 180), () {
      unawaited(_resolve(normalized, quick: true));
    });
  }

  /// Résultat pour le tap Télécharger : toujours une analyse complète (fusion Facebook, variantes).
  Future<ResolveResult> resolveForDownload(String raw) async {
    final normalized = _normalize(raw);
    if (normalized == null) {
      return const ResolveFailure('URL invalide (http/https uniquement).');
    }
    VortexLog.app.info('resolveForDownload : analyse complète $normalized');
    if (_inFlightUrl == normalized && _inFlight != null) {
      VortexLog.app.fine(
        'resolveForDownload : attente fin prefetch en cours $normalized',
      );
      try {
        await _inFlight;
      } catch (_) {
        // _resolve relancera une analyse complète.
      }
    }
    return _resolve(normalized, quick: false);
  }

  bool isResolvingUrl(String? raw) {
    final normalized = raw == null ? null : _normalize(raw);
    if (normalized == null) return false;
    return state.resolving &&
        state.url == normalized &&
        (_inFlight != null || state.result == null);
  }

  bool _isPrefetchFresh(String url) {
    if (state.url != url || state.result == null || state.resolvedAt == null) {
      return false;
    }
    return DateTime.now().difference(state.resolvedAt!) < prefetchTtl;
  }

  Future<ResolveResult> _resolve(String url, {required bool quick}) async {
    if (_inFlightUrl == url && _inFlight != null) {
      if (quick) {
        return _inFlight!;
      }
      VortexLog.app.fine(
        'prefetch : prefetch rapide en cours, attente avant analyse complète $url',
      );
      try {
        await _inFlight;
      } catch (_) {}
    }

    _debounce?.cancel();
    _inFlightUrl = url;
    state = state.copyWith(url: url, resolving: true);
    final future = _analyze(url, quick: quick);
    _inFlight = future;
    try {
      return await future;
    } finally {
      if (_inFlightUrl == url) {
        _inFlight = null;
        _inFlightUrl = null;
      }
      if (state.url == url) {
        state = state.copyWith(resolving: false);
      }
    }
  }

  Future<ResolveResult> _analyze(String url, {required bool quick}) async {
    try {
      final fetchVariants = ref.read(settingsProvider).promptQualityChoice;
      final result = await ref.read(linkAnalyzerProvider).analyze(
            url,
            fetchVariants: fetchVariants,
            quickExtract: quick,
          );
      if (state.url == url) {
        VortexLog.app.info('prefetch : terminé pour $url');
        state = LinkResolveState(
          url: url,
          result: result,
          resolvedAt: DateTime.now(),
          resolving: false,
        );
      } else {
        VortexLog.app.warning(
          'prefetch : résultat obsolète ignoré url=$url courant=${state.url}',
        );
      }
      return result;
    } catch (e) {
      final failure = ResolveFailure('$e');
      if (state.url == url) {
        VortexLog.app.warning('prefetch : échec $url → $e');
        state = LinkResolveState(
          url: url,
          result: failure,
          resolvedAt: DateTime.now(),
          resolving: false,
        );
      } else {
        VortexLog.app.warning(
          'prefetch : échec obsolète ignoré url=$url courant=${state.url}',
        );
      }
      return failure;
    }
  }

  String? _normalize(String raw) {
    final uri = UrlSecurity.parseAndValidate(raw.trim());
    if (uri == null) return null;
    return UrlSecurity.normalize(uri).toString();
  }
}

final linkPrefetchProvider =
    NotifierProvider<LinkResolveNotifier, LinkResolveState>(
  LinkResolveNotifier.new,
);