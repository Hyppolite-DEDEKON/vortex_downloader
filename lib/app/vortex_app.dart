import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'dart:async';

import '../clipboard/clipboard_detection.dart';
import '../core/design/vortex_theme.dart';
import '../core/logging/vortex_logger.dart';
import '../resolver/link_prefetch.dart';
import '../resolver/platform/extractor_service.dart';
import '../resolver/platform/ytdlp_bootstrap.dart';
import '../sharing/incoming_share_handler.dart';
import '../sharing/incoming_share_listener.dart';
import 'providers.dart';

class VortexApp extends ConsumerStatefulWidget {
  const VortexApp({super.key, required this.router});

  final GoRouter router;

  @override
  ConsumerState<VortexApp> createState() => _VortexAppState();
}

class _VortexAppState extends ConsumerState<VortexApp>
    with WidgetsBindingObserver {
  static Future<void>? _bootstrapFuture;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(
      (_bootstrapFuture ??= _runBootstrap(ref, widget.router)).catchError(
        (Object e, StackTrace st) {
          VortexLog.app.warning('Bootstrap : échec', e, st);
        },
      ),
    );
  }

  static var _bootstrapLoggedStart = false;

  static Future<void> _runBootstrap(WidgetRef ref, GoRouter router) async {
    if (!_bootstrapLoggedStart) {
      _bootstrapLoggedStart = true;
      VortexLog.app.fine('Bootstrap : démarrage (unique)');
    }
    bindShareMediaStream(ref: ref, router: router);

    if (ExtractorService.isPlatform) {
      unawaited(ExtractorService.ensureReady());
    } else {
      unawaited(YtdlpBootstrap.ensureBinary());
    }
    await ref.read(downloadManagerProvider).restoreInterrupted();
    ref.read(tasksRefreshProvider.notifier).bump();
    VortexLog.app.info('Bootstrap : partage initial puis presse-papiers');
    final openedViaShare = await consumeInitialShareMedia(
      ref: ref,
      router: router,
    );
    if (!openedViaShare) {
      VortexLog.app.info('Bootstrap : pas de partage → presse-papiers');
      await ref
          .read(clipboardDetectionProvider.notifier)
          .onAppResumed(trigger: 'bootstrap');
      final clipUrl = ref.read(clipboardDetectionProvider).url;
      if (clipUrl != null && clipUrl.trim().isNotEmpty) {
        VortexLog.app.info('Bootstrap : prefetch presse-papiers $clipUrl');
        ref.read(linkPrefetchProvider.notifier).scheduleNow(clipUrl);
      }
    } else {
      VortexLog.app.info('Bootstrap : ouvert via partage, presse-papiers ignoré');
    }
    unawaited(Future(() async {
      if (ExtractorService.isPlatform) {
        await ExtractorService.ensureReady();
      } else {
        await YtdlpBootstrap.ensureBinary();
      }
      VortexLog.ytdlp.fine('Préparation yt-dlp en arrière-plan terminée');
    }));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_onResume());
    }
  }

  Future<void> _onResume() async {
    VortexLog.app.fine('Lifecycle : resumed');
    final detection = ref.read(clipboardDetectionProvider.notifier);
    if (detection.isClipboardImportPaused) {
      VortexLog.clipboard.info('Lifecycle resumed : skip (pause partage)');
      return;
    }
    await detection.onAppResumed(trigger: 'lifecycle');
    final clipUrl = ref.read(clipboardDetectionProvider).url;
    if (clipUrl != null && clipUrl.trim().isNotEmpty) {
      VortexLog.app.fine('Lifecycle resumed : prefetch $clipUrl');
      ref.read(linkPrefetchProvider.notifier).scheduleNow(clipUrl);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      title: 'Vortex',
      debugShowCheckedModeBanner: false,
      theme: VortexTheme.light(),
      darkTheme: VortexTheme.dark(),
      themeMode: ref.watch(themeModeProvider),
      routerConfig: widget.router,
      builder: (context, child) {
        final brightness = Theme.of(context).brightness;
        final overlay = brightness == Brightness.dark
            ? SystemUiOverlayStyle.light.copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
              )
            : SystemUiOverlayStyle.dark.copyWith(
                statusBarColor: Colors.transparent,
                systemNavigationBarColor: Colors.transparent,
              );
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlay,
          child: IncomingShareListener(
            router: widget.router,
            child: child ?? const SizedBox.shrink(),
          ),
        );
      },
    );
  }
}
