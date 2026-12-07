import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import '../clipboard/clipboard_detection.dart';
import '../core/logging/vortex_logger.dart';
import '../resolver/link_prefetch.dart';
import 'shared_url_extract.dart';
import 'tiktok_share_url_resolver.dart';

bool _vtShareHintShown = false;

bool _isVtShortLink(String url) {
  final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
  return host == 'vt.tiktok.com' || host == 'vm.tiktok.com';
}

String _clipLog(String? text, {int max = 120}) {
  if (text == null || text.isEmpty) return '∅';
  final t = text.replaceAll('\n', '↵');
  if (t.length <= max) return t;
  return '${t.substring(0, max)}…';
}

void logSharedMediaFiles(List<SharedMediaFile> files, String source) {
  VortexLog.share.info('$source : ${files.length} entrée(s)');
  for (var i = 0; i < files.length; i++) {
    final f = files[i];
    VortexLog.share.fine(
      '  [$i] type=${f.type} mime=${f.mimeType ?? "—"} '
      'path=${_clipLog(f.path)} message=${_clipLog(f.message)}',
    );
  }
}

void Function(String message)? _shareUserMessage;

/// Snackbars (disponible après montage de [IncomingShareListener]).
void registerShareUserMessage(void Function(String message)? handler) {
  _shareUserMessage = handler;
}

StreamSubscription<List<SharedMediaFile>>? _shareStreamSub;

/// À appeler au plus tôt au démarrage (avant le presse-papiers).
void bindShareMediaStream({
  required WidgetRef ref,
  required GoRouter router,
}) {
  if (_shareStreamSub != null) {
    VortexLog.share.fine('getMediaStream déjà abonné');
    return;
  }
  VortexLog.share.info('Abonnement getMediaStream (bootstrap)');
  _shareStreamSub = ReceiveSharingIntent.instance.getMediaStream().listen(
    (files) => unawaited(
      handleIncomingSharedMedia(
        files: files,
        ref: ref,
        router: router,
        onUserMessage: _shareUserMessage,
        debugSource: 'getMediaStream',
      ),
    ),
    onError: (Object e, StackTrace st) {
      VortexLog.share.warning('getMediaStream erreur', e, st);
    },
  );
}

/// Traite un partage système (menu Partager).
Future<bool> handleIncomingSharedMedia({
  required List<SharedMediaFile> files,
  required WidgetRef ref,
  GoRouter? router,
  void Function(String message)? onUserMessage,
  String debugSource = 'intent',
}) async {
  if (files.isEmpty) {
    VortexLog.share.fine('$debugSource : liste vide, ignoré');
    return false;
  }
  logSharedMediaFiles(files, debugSource);
  try {
    var url = SharedUrlExtract.fromSharedMedia(files);
    if (url == null) {
      VortexLog.share.warning(
        '$debugSource : aucune URL http(s) extraite des entrées ci-dessus',
      );
      if (SharedUrlExtract.hasLocalMediaOnly(files)) {
        (onUserMessage ?? _shareUserMessage)?.call(
          'Partagez le lien de la publication (TikTok, YouTube…), '
          'pas la vidéo ou la photo seule.',
        );
      }
      await ReceiveSharingIntent.instance.reset();
      return false;
    }

    await TiktokShareUrlResolver.logShareDiagnostics(url);

    final before = ref.read(clipboardDetectionProvider);
    VortexLog.share.info(
      '$debugSource : URL partagée=$url | état avant '
      'phase=${before.phase} url=${_clipLog(before.url)} '
      'manualLock=${before.manualLock}',
    );

    ref.read(linkPrefetchProvider.notifier).invalidate();
    ref.read(clipboardDetectionProvider.notifier).acceptSharedUrl(url);
    ref.read(linkPrefetchProvider.notifier).scheduleNow(url);

    final after = ref.read(clipboardDetectionProvider);
    VortexLog.share.info(
      '$debugSource : état après acceptSharedUrl url=${_clipLog(after.url)} '
      'pausePressePapiers=${ref.read(clipboardDetectionProvider.notifier).isClipboardImportPaused}',
    );

    if (router != null) {
      VortexLog.share.fine('$debugSource : navigation → /');
      router.go('/');
    }
    if (_isVtShortLink(url) && !_vtShareHintShown) {
      _vtShareHintShown = true;
      (onUserMessage ?? _shareUserMessage)?.call(
        'Si ce n’est pas la bonne publication TikTok, utilisez '
        '« Copier le lien » dans TikTok puis collez dans Vortex.',
      );
    }
    await ReceiveSharingIntent.instance.reset();
    VortexLog.share.fine('$debugSource : ReceiveSharingIntent.reset() OK');
    return true;
  } catch (e, st) {
    VortexLog.share.warning('$debugSource : échec traitement', e, st);
    await ReceiveSharingIntent.instance.reset();
    return false;
  }
}

Future<bool>? _initialShareProbeFuture;

/// Lecture du intent initial — plusieurs tentatives (plugin Android prêt après l’Activity).
Future<bool> consumeInitialShareMedia({
  required WidgetRef ref,
  required GoRouter router,
}) {
  return _initialShareProbeFuture ??= _probeInitialShareMedia(
    ref: ref,
    router: router,
  );
}

Future<bool> _probeInitialShareMedia({
  required WidgetRef ref,
  required GoRouter router,
}) async {
  const attempts = 20;
  for (var i = 0; i < attempts; i++) {
    if (i > 0) {
      await Future<void>.delayed(Duration(milliseconds: 35 * i));
    }
    final files = await ReceiveSharingIntent.instance.getInitialMedia();
    if (files.isNotEmpty) {
      VortexLog.share.info(
        'getInitialMedia : OK tentative ${i + 1}/$attempts',
      );
      return handleIncomingSharedMedia(
        files: files,
        ref: ref,
        router: router,
        debugSource: 'getInitialMedia',
      );
    }
    VortexLog.share.fine(
      'getInitialMedia : vide tentative ${i + 1}/$attempts',
    );
  }

  VortexLog.share.info(
    'getInitialMedia : toujours vide après $attempts tentatives → presse-papiers',
  );
  return false;
}