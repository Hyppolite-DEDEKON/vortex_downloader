import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../app/providers.dart';
import '../core/logging/vortex_logger.dart';
import 'clipboard_service.dart';

String _clip(String? url, {int max = 100}) {
  if (url == null || url.isEmpty) return '∅';
  return url.length <= max ? url : '${url.substring(0, max)}…';
}

/// URL déjà traitée / ignorée : ne pas la réimporter tant qu’elle est encore dans le presse-papiers.
const _kSuppressedClipboardUrl = 'clipboard_suppressed_url';

enum DetectionPhase { idle, detected, unsupported, error }

class ClipboardDetectionState {
  const ClipboardDetectionState({
    this.phase = DetectionPhase.idle,
    this.url,
    this.message,
    this.manualLock = false,
  });

  final DetectionPhase phase;
  final String? url;
  final String? message;
  final bool manualLock;

  ClipboardDetectionState copyWith({
    DetectionPhase? phase,
    String? url,
    String? message,
    bool? manualLock,
    bool clearUrl = false,
  }) {
    return ClipboardDetectionState(
      phase: phase ?? this.phase,
      url: clearUrl ? null : (url ?? this.url),
      message: message ?? this.message,
      manualLock: manualLock ?? this.manualLock,
    );
  }
}

class ClipboardDetectionNotifier extends Notifier<ClipboardDetectionState> {
  String? _ignoredUrl;
  String? _lastShownUrl;
  DateTime? _clipboardPausedUntil;

  @override
  ClipboardDetectionState build() => const ClipboardDetectionState();

  void _syncIgnoredFromDisk() {
    _ignoredUrl ??=
        ref.read(sharedPreferencesProvider).getString(_kSuppressedClipboardUrl);
  }

  Future<void> _suppressUrl(String url) async {
    _ignoredUrl = url;
    await ref
        .read(sharedPreferencesProvider)
        .setString(_kSuppressedClipboardUrl, url);
  }

  Future<void> _clearSuppressedUrl() async {
    _ignoredUrl = null;
    await ref
        .read(sharedPreferencesProvider)
        .remove(_kSuppressedClipboardUrl);
  }

  bool get isClipboardImportPaused {
    final until = _clipboardPausedUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  Future<void> onAppResumed({String trigger = 'resume'}) async {
    VortexLog.clipboard.fine(
      '$trigger : entrée state.url=${_clip(state.url)} manualLock=${state.manualLock} '
      'paused=$isClipboardImportPaused',
    );
    if (isClipboardImportPaused) {
      VortexLog.clipboard.info(
        '$trigger : skip (pause partage jusqu’à $_clipboardPausedUntil)',
      );
      return;
    }
    if (state.manualLock) {
      VortexLog.clipboard.info('$trigger : skip (manualLock)');
      return;
    }
    _syncIgnoredFromDisk();
    final url = await ref.read(clipboardServiceProvider).readUrl();
    if (url == null) {
      VortexLog.clipboard.fine('$trigger : presse-papiers sans URL valide');
      if (state.phase == DetectionPhase.detected) return;
      state = state.copyWith(phase: DetectionPhase.idle, clearUrl: true);
      return;
    }
    if (url == _ignoredUrl) {
      final active = state.url?.trim();
      if (active == url || state.manualLock) {
        VortexLog.clipboard.info(
          '$trigger : ignore disque levé (lien actif) ${_clip(url)}',
        );
        await _clearSuppressedUrl();
      } else {
        VortexLog.clipboard.info(
          '$trigger : skip (URL ignorée/supprimée) ${_clip(url)}',
        );
        return;
      }
    }
    if (url == _lastShownUrl && state.url == url) {
      VortexLog.clipboard.fine('$trigger : skip (déjà affichée) ${_clip(url)}');
      return;
    }

    final current = state.url?.trim();
    if (current == null || current.isEmpty || url != current) {
      VortexLog.clipboard.info(
        '$trigger : import presse-papiers ${_clip(url)} '
        '(remplace ${_clip(current)})',
      );
      _lastShownUrl = url;
      state = ClipboardDetectionState(
        phase: DetectionPhase.detected,
        url: url,
      );
    } else {
      VortexLog.clipboard.fine('$trigger : inchangé ${_clip(url)}');
    }
  }

  void lockManualEntry() {
    state = state.copyWith(manualLock: true);
  }

  void unlockManual() {
    state = state.copyWith(manualLock: false);
  }

  void setManualUrl(String url) {
    _syncIgnoredFromDisk();
    if (_ignoredUrl == url) {
      unawaited(_clearSuppressedUrl());
      VortexLog.clipboard.info(
        'setManualUrl : retrait ignore disque ${_clip(url)}',
      );
    }
    _lastShownUrl = url;
    state = ClipboardDetectionState(
      phase: DetectionPhase.detected,
      url: url,
      manualLock: true,
    );
  }

  /// Lien reçu via le menu Partager (prioritaire sur l’ignore post-téléchargement).
  /// Ne retire la suppression disque que si c’est la même URL (re-partage).
  Future<void> _unsuppressOnlyIfMatches(String url) async {
    _syncIgnoredFromDisk();
    if (_ignoredUrl != url) {
      VortexLog.clipboard.fine(
        'acceptSharedUrl : garde ignore disque ${_clip(_ignoredUrl)}',
      );
      return;
    }
    await _clearSuppressedUrl();
  }

  void acceptSharedUrl(String url) {
    VortexLog.clipboard.info(
      'acceptSharedUrl : ${_clip(url)} (était ${_clip(state.url)})',
    );
    unawaited(_unsuppressOnlyIfMatches(url));
    _clipboardPausedUntil =
        DateTime.now().add(const Duration(seconds: 10));
    _lastShownUrl = url;
    state = ClipboardDetectionState(
      phase: DetectionPhase.detected,
      url: url,
    );
    VortexLog.clipboard.fine(
      'acceptSharedUrl : pause presse-papiers jusqu’à $_clipboardPausedUntil',
    );
  }

  void ignore() {
    final url = state.url;
    if (url != null) {
      unawaited(_suppressUrl(url));
    }
    state = const ClipboardDetectionState(phase: DetectionPhase.idle);
  }

  void unsupported(String message) {
    state = state.copyWith(
      phase: DetectionPhase.unsupported,
      message: message,
    );
  }

  void error(String message) {
    state = state.copyWith(
      phase: DetectionPhase.error,
      message: message,
    );
  }

  /// Après un téléchargement lancé : vide l’accueil (évite de garder l’ancien lien).
  void resetAfterSuccessfulDownload(String? sourceUrl) {
    if (sourceUrl != null && sourceUrl.isNotEmpty) {
      unawaited(_suppressUrl(sourceUrl));
    }
    _lastShownUrl = null;
    state = const ClipboardDetectionState(phase: DetectionPhase.idle);
  }
}

final clipboardServiceProvider = Provider((ref) => ClipboardService());

final clipboardDetectionProvider =
    NotifierProvider<ClipboardDetectionNotifier, ClipboardDetectionState>(
  ClipboardDetectionNotifier.new,
);