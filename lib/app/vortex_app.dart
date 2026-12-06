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
import 'providers.dart';

class VortexApp extends ConsumerStatefulWidget {
  const VortexApp({super.key, required this.router});

  final GoRouter router;

  @override
  ConsumerState<VortexApp> createState() => _VortexAppState();
}

class _VortexAppState extends ConsumerState<VortexApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(() async {
      if (ExtractorService.isPlatform) {
        unawaited(ExtractorService.ensureReady());
      } else {
        unawaited(YtdlpBootstrap.ensureBinary());
      }
      await ref.read(downloadManagerProvider).restoreInterrupted();
      ref.read(tasksRefreshProvider.notifier).bump();
      await ref.read(clipboardDetectionProvider.notifier).onAppResumed();
      final clipUrl = ref.read(clipboardDetectionProvider).url;
      if (clipUrl != null && clipUrl.trim().isNotEmpty) {
        ref.read(linkPrefetchProvider.notifier).scheduleNow(clipUrl);
      }
      unawaited(Future(() async {
        if (ExtractorService.isPlatform) {
          await ExtractorService.ensureReady();
        } else {
          await YtdlpBootstrap.ensureBinary();
        }
        VortexLog.ytdlp.fine('Préparation yt-dlp en arrière-plan terminée');
      }));
    });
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
    await ref.read(clipboardDetectionProvider.notifier).onAppResumed();
    final clipUrl = ref.read(clipboardDetectionProvider).url;
    if (clipUrl != null && clipUrl.trim().isNotEmpty) {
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
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
  }
}
