import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/providers.dart';
import '../../../clipboard/clipboard_detection.dart';
import '../../../core/design/vortex_tokens.dart';
import '../../../core/logging/vortex_logger.dart';
import '../../../core/utils/url_security.dart';
import '../../../features/downloads/domain/download_selection.dart';
import '../../../downloads/extractor_download_headers.dart';
import '../../../resolver/analyzed_resource.dart';
import '../../../resolver/link_prefetch.dart';
import '../../../resolver/resolve_result.dart';
import 'quality_picker_sheet.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _urlCtrl = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final det = ref.read(clipboardDetectionProvider);
      VortexLog.app.info(
        'Accueil 1er frame : detection.url=${det.url} '
        'champ=${_urlCtrl.text.trim().isEmpty ? "∅" : _urlCtrl.text.trim()}',
      );
      _applyClipboardToUrlField();
      final u = det.url?.trim();
      if (u != null && u.isNotEmpty) {
        _warmResolveCache(url: u, immediate: true);
      } else {
        ref.read(linkPrefetchProvider.notifier).invalidate();
        VortexLog.app.fine('Accueil : pas de prefetch (aucune URL détectée)');
      }
    });
  }

  /// Affiche le lien détecté dans le champ (y compris si la lecture a eu lieu avant l’accueil).
  void _applyClipboardToUrlField({
    ClipboardDetectionState? fromState,
    bool force = false,
  }) {
    final ClipboardDetectionState det =
        fromState ?? ref.read(clipboardDetectionProvider);
    if (det.manualLock && !force) {
      VortexLog.app.fine(
        'Accueil champ : skip sync (manualLock) url=${det.url}',
      );
      return;
    }
    final url = det.url?.trim();
    if (url == null || url.isEmpty) return;
    if (_urlCtrl.text.trim() == url) return;
    VortexLog.app.info(
      'Accueil champ : ${_urlCtrl.text.trim().isEmpty ? "∅" : _urlCtrl.text.trim()} '
      '→ $url (force=$force)',
    );
    _urlCtrl.value = TextEditingValue(
      text: url,
      selection: TextSelection.collapsed(offset: url.length),
    );
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  void _warmResolveCache({String? url, bool immediate = false}) {
    final u = url ?? _displayedUrl;
    if (u.isEmpty) {
      ref.read(linkPrefetchProvider.notifier).invalidate();
      return;
    }
    final prefetch = ref.read(linkPrefetchProvider.notifier);
    if (immediate) {
      prefetch.scheduleNow(u);
    } else {
      prefetch.schedule(u);
    }
  }

  String? get _effectiveUrl {
    final det = ref.read(clipboardDetectionProvider);
    if (_urlCtrl.text.trim().isNotEmpty) return _urlCtrl.text.trim();
    return det.url;
  }

  Future<void> _onHeroTap() async {
    if (_busy) return;
    await _analyzeAndDownload();
  }

  Future<void> _analyzeAndDownload() async {
    final url = _effectiveUrl;
    if (url == null || UrlSecurity.parseAndValidate(url) == null) {
      _toast('Collez ou saisissez une URL http(s) valide.');
      return;
    }

    setState(() => _busy = true);
    final detUrl = ref.read(clipboardDetectionProvider).url;
    VortexLog.app.info(
      'Téléchargement demandé : $url | champ=${_urlCtrl.text.trim()} '
      'detection=${detUrl ?? "∅"} prefetch=${ref.read(linkPrefetchProvider).url}',
    );

    try {
      final result =
          await ref.read(linkPrefetchProvider.notifier).resolveForDownload(url);
      if (!mounted) return;
      switch (result) {
        case final ResolveSuccess success:
          VortexLog.app.info(
            'resolveForDownload : OK ${success.resource.fileName} '
            'variantes=${success.choices.length} '
            'fusion=${success.resource.downloadHeaders?['x-vortex-ytdlp-merge'] == '1'}',
          );
          if (success.bundle.isNotEmpty) {
            VortexLog.app.info(
              'Téléchargement : lot de ${success.bundle.length} fichier(s)',
            );
            await _startDownloads(url, [
              for (final r in success.bundle) DownloadSelection(resource: r),
            ]);
            return;
          }
          final settings = ref.read(settingsProvider);
          final choices = success.choices;
          var selections = [
            DownloadSelection(resource: success.resource),
          ];
          if (settings.promptQualityChoice && choices.length > 1) {
            if (!mounted) return;
            setState(() => _busy = false);
            final picked = await showQualityPickerSheet(
              context: context,
              title: success.resource.fileName,
              variants: choices,
              defaultResource: success.resource,
            );
            if (!mounted) return;
            if (picked == null) return;
            selections = picked.selections;
          } else if (choices.length == 1 &&
              !_wouldDropVideo(success.resource, choices.first.resource)) {
            selections = [
              DownloadSelection(resource: choices.first.resource),
            ];
            VortexLog.app.info(
              'Téléchargement : format unique (${choices.first.label}), '
              'fusion=${ExtractorDownloadHeaders.isMergedDownload(choices.first.resource.downloadHeaders)}',
            );
          }
          await _startDownloads(url, selections);
        case ResolveFailure(:final message):
          ref.read(clipboardDetectionProvider.notifier).unsupported(message);
          _toast(message);
        case ResolveUnsupported(:final message):
          ref.read(clipboardDetectionProvider.notifier).unsupported(message);
          _toast(message);
      }
    } catch (e, st) {
      VortexLog.app.severe('Téléchargement interrompu', e, st);
      if (mounted) {
        ref.read(clipboardDetectionProvider.notifier).error('$e');
        _toast('Impossible de traiter le lien.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _startDownloads(
    String source,
    List<DownloadSelection> selections,
  ) async {
    if (selections.isEmpty) return;
    final manager = ref.read(downloadManagerProvider);
    for (final selection in selections) {
      final merged = ExtractorDownloadHeaders.isMergedDownload(
        selection.resource.downloadHeaders,
      );
      VortexLog.app.info(
        'Téléchargement : file en file ${selection.resource.fileName} '
        'fusion=$merged',
      );
      final task = await manager.createTask(
        sourceUrl: source,
        resource: selection.resource,
        outputProfile: selection.outputProfile,
      );
      await manager.enqueue(task);
    }
    ref.read(tasksRefreshProvider.notifier).bump();
    ref.read(linkPrefetchProvider.notifier).invalidate();
    ref
        .read(clipboardDetectionProvider.notifier)
        .resetAfterSuccessfulDownload(source);
    _urlCtrl.clear();
    if (!mounted) return;
    context.go('/downloads');
    if (selections.length == 1) {
      final name = selections.first.resource.fileName;
      _toast('Téléchargement lancé — $name');
    } else {
      _toast('${selections.length} téléchargements lancés');
    }
  }

  /// Ne pas remplacer une vidéo par un choix unique audio seul.
  bool _wouldDropVideo(AnalyzedResource primary, AnalyzedResource choice) =>
      primary.contentKind == ContentKind.video &&
      choice.contentKind != ContentKind.video;

  void _toast(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  String get _displayedUrl {
    final field = _urlCtrl.text.trim();
    if (field.isNotEmpty) return field;
    return ref.read(clipboardDetectionProvider).url?.trim() ?? '';
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(clipboardDetectionProvider, (previous, next) {
      if (next.url != previous?.url) {
        VortexLog.clipboard.fine(
          'Accueil listen : url ${previous?.url} → ${next.url}',
        );
      }
      if (next.url != null && next.url != previous?.url) {
        _warmResolveCache(url: next.url, immediate: true);
      }
      if (next.phase == DetectionPhase.detected && next.url != null) {
        final urlChanged = next.url != previous?.url;
        _applyClipboardToUrlField(fromState: next, force: urlChanged);
      }
    });

    final detection = ref.watch(clipboardDetectionProvider);
    ref.watch(linkPrefetchProvider);
    if (detection.phase == DetectionPhase.detected &&
        detection.url != null &&
        !detection.manualLock &&
        _urlCtrl.text.trim() != detection.url!.trim()) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _applyClipboardToUrlField(fromState: detection);
      });
    }
    final activeCount = ref.watch(activeDownloadCountProvider);
    final theme = Theme.of(context);
    final effective = _effectiveUrl;
    final hasValidLink = UrlSecurity.parseAndValidate(effective ?? '') != null;
    final prefetching = ref.read(linkPrefetchProvider.notifier).isResolvingUrl(
          effective,
        );
    final heroBusy = _busy || prefetching;

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        'Vortex',
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      if (activeCount > 0)
                        TextButton.icon(
                          onPressed: () => context.go('/downloads'),
                          icon: const Icon(Icons.bolt_rounded, size: 18),
                          label: Text('$activeCount'),
                        ),
                      IconButton(
                        icon: const Icon(Icons.settings_outlined),
                        onPressed: () => context.push('/settings'),
                      ),
                    ],
                  ),
                  Expanded(
                    child: Center(
                      child: _HeroDownloadButton(
                        showProgress: heroBusy,
                        tapEnabled: !_busy && hasValidLink,
                        prefetching: prefetching && !_busy,
                        hasLink: hasValidLink,
                        onPressed: _onHeroTap,
                      ),
                    ),
                  ),
                  TextField(
                    controller: _urlCtrl,
                    enabled: !_busy,
                    onChanged: (v) {
                      setState(() {});
                      if (v.trim().isNotEmpty) {
                        ref
                            .read(clipboardDetectionProvider.notifier)
                            .setManualUrl(v.trim());
                        _warmResolveCache(url: v.trim());
                      } else {
                        ref
                            .read(clipboardDetectionProvider.notifier)
                            .ignore();
                        _warmResolveCache();
                      }
                    },
                    decoration: InputDecoration(
                      hintText: 'https://…',
                      prefixIcon: const Icon(Icons.link_rounded),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (detection.url != null)
                            IconButton(
                              icon: const Icon(Icons.close_rounded, size: 20),
                              onPressed: _busy
                                  ? null
                                  : () {
                                      _urlCtrl.clear();
                                      ref
                                          .read(clipboardDetectionProvider.notifier)
                                          .ignore();
                                      _warmResolveCache();
                                    },
                            ),
                          IconButton(
                            icon: const Icon(Icons.content_paste_go_rounded),
                            onPressed: _busy
                                ? null
                                : () async {
                                    await ref
                                        .read(clipboardServiceProvider)
                                        .pasteToController((u) {
                                      _urlCtrl.text = u;
                                      ref
                                          .read(clipboardDetectionProvider
                                              .notifier)
                                          .setManualUrl(u);
                                      _warmResolveCache(url: u, immediate: true);
                                    });
                                  },
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
          ),
        ),
      ),
    );
  }
}

class _HeroDownloadButton extends StatefulWidget {
  const _HeroDownloadButton({
    required this.showProgress,
    required this.tapEnabled,
    required this.hasLink,
    required this.onPressed,
    this.prefetching = false,
  });

  final bool showProgress;
  final bool tapEnabled;
  final bool hasLink;
  final bool prefetching;
  final VoidCallback onPressed;

  @override
  State<_HeroDownloadButton> createState() => _HeroDownloadButtonState();
}

class _HeroDownloadButtonState extends State<_HeroDownloadButton>
    with SingleTickerProviderStateMixin {
  static const _size = 188.0;
  static const _fg = Color(0xE8FFFFFF);

  bool _pressed = false;
  late final AnimationController _glow;

  @override
  void initState() {
    super.initState();
    _glow = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    );
    _syncBreathing();
  }

  @override
  void didUpdateWidget(covariant _HeroDownloadButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hasLink != widget.hasLink ||
        oldWidget.showProgress != widget.showProgress) {
      _syncBreathing();
    }
  }

  void _syncBreathing() {
    final breathe = widget.hasLink && !widget.showProgress;
    if (breathe) {
      if (!_glow.isAnimating) {
        _glow.repeat(reverse: true);
      }
    } else {
      _glow.stop();
      _glow.value = 0;
    }
  }

  @override
  void dispose() {
    _glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = widget.showProgress;
    final canTap = widget.tapEnabled;
    const gradient = VortexTokens.heroGradient;

    return Semantics(
      button: true,
      label: progress
          ? (widget.prefetching
              ? 'Analyse du lien'
              : 'Téléchargement en cours')
          : 'Télécharger',
      child: SizedBox(
        width: _size + 36,
        height: _size + 36,
        child: Stack(
          alignment: Alignment.center,
          children: [
            AnimatedBuilder(
              animation: _glow,
              builder: (context, child) {
                final breathe = widget.hasLink && !progress;
                final pressScale = _pressed && canTap ? 0.94 : 1.0;
                final breatheScale = breathe
                    ? 1.0 + 0.085 * Curves.easeInOut.transform(_glow.value)
                    : 1.0;
                return Transform.scale(
                  scale: pressScale * breatheScale,
                  child: child,
                );
              },
              child: GestureDetector(
                onTapDown:
                    canTap ? (_) => setState(() => _pressed = true) : null,
                onTapUp: canTap
                    ? (_) {
                        setState(() => _pressed = false);
                        widget.onPressed();
                      }
                    : null,
                onTapCancel:
                    canTap ? () => setState(() => _pressed = false) : null,
                child: Material(
                  elevation: 0,
                  shadowColor: Colors.transparent,
                  shape: const CircleBorder(),
                  color: Colors.transparent,
                  child: Ink(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        width: 1.5,
                        color: progress
                            ? Colors.white.withValues(alpha: 0.18)
                            : Colors.white.withValues(alpha: 0.28),
                      ),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: progress
                            ? const [
                                Color(0xFF1E2230),
                                Color(0xFF12151E),
                              ]
                            : gradient,
                      ),
                    ),
                    child: SizedBox(
                      width: _size,
                      height: _size,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (progress)
                            const SizedBox(
                              width: 40,
                              height: 40,
                              child: CircularProgressIndicator(
                                strokeWidth: 3,
                                color: _fg,
                              ),
                            )
                          else
                            const Icon(
                              Icons.download_rounded,
                              size: 58,
                              color: _fg,
                            ),
                          const SizedBox(height: 8),
                          Text(
                            progress && widget.prefetching
                                ? 'Analyse…'
                                : 'Télécharger',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: _fg,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
