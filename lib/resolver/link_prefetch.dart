import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../core/utils/url_security.dart';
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
    _debounce?.cancel();
    _inFlight = null;
    _inFlightUrl = null;
    state = const LinkResolveState();
  }

  /// Pré-charge en arrière-plan (debounce pour la saisie au clavier).
  void schedule(String raw) => _enqueue(raw, immediate: false);

  /// Pré-charge tout de suite (presse-papiers, collage, lien détecté).
  void scheduleNow(String raw) => _enqueue(raw, immediate: true);

  void _enqueue(String raw, {required bool immediate}) {
    final normalized = _normalize(raw);
    if (normalized == null) {
      invalidate();
      return;
    }
    if (state.url == normalized &&
        _isPrefetchFresh(normalized) &&
        state.result is ResolveSuccess) {
      return;
    }
    if (_inFlightUrl == normalized && _inFlight != null) {
      return;
    }
    _debounce?.cancel();
    state = state.copyWith(url: normalized, resolving: true, clearResult: true);
    if (immediate) {
      unawaited(_resolve(normalized));
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 180), () {
      unawaited(_resolve(normalized));
    });
  }

  /// Résultat pour le tap Télécharger : cache récent ou analyse en cours.
  Future<ResolveResult> resolveForDownload(String raw) async {
    final normalized = _normalize(raw);
    if (normalized == null) {
      return const ResolveFailure('URL invalide (http/https uniquement).');
    }
    if (_inFlightUrl == normalized && _inFlight != null) {
      return _inFlight!;
    }
    if (_isPrefetchFresh(normalized) && state.result is ResolveSuccess) {
      return state.result!;
    }
    return _resolve(normalized);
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

  Future<ResolveResult> _resolve(String url) async {
    if (_inFlightUrl == url && _inFlight != null) {
      return _inFlight!;
    }

    _debounce?.cancel();
    _inFlightUrl = url;
    state = state.copyWith(url: url, resolving: true);
    final future = _analyze(url);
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

  Future<ResolveResult> _analyze(String url) async {
    try {
      final fetchVariants = ref.read(settingsProvider).promptQualityChoice;
      final result = await ref.read(linkAnalyzerProvider).analyze(
            url,
            fetchVariants: fetchVariants,
          );
      state = LinkResolveState(
        url: url,
        result: result,
        resolvedAt: DateTime.now(),
        resolving: false,
      );
      return result;
    } catch (e) {
      final failure = ResolveFailure('$e');
      state = LinkResolveState(
        url: url,
        result: failure,
        resolvedAt: DateTime.now(),
        resolving: false,
      );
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