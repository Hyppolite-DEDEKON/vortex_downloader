import 'dart:async';

import '../core/errors/app_exception.dart';
import '../core/logging/vortex_logger.dart';
import '../core/utils/url_security.dart';
import 'analyzed_resource.dart';
import 'media_variant.dart';
import 'platform/streaming_hosts.dart';
import 'resolve_result.dart';
import 'source_resolver.dart';

class LinkAnalyzer {
  LinkAnalyzer(this._chain);
  final SourceResolverChain _chain;

  Future<ResolveResult> analyze(
    String raw, {
    bool fetchVariants = true,
    bool quickExtract = false,
  }) async {
    final uri = UrlSecurity.parseAndValidate(raw);
    if (uri == null) {
      return const ResolveFailure('URL invalide (http/https uniquement).');
    }
    try {
      final normalized = UrlSecurity.normalize(uri);
      if (fetchVariants && StreamingHosts.matches(normalized.host)) {
        return _analyzeStreamingParallel(
          normalized,
          quickExtract: quickExtract,
        );
      }
      return _analyzeSequential(
        normalized,
        fetchVariants: fetchVariants,
        quickExtract: quickExtract,
      );
    } on SecurityBlockedException catch (e) {
      VortexLog.resolve.warning('Sécurité : ${e.message}');
      return ResolveFailure(e.message);
    } on AppException catch (e) {
      VortexLog.resolve.warning('Erreur analyse : ${e.message}');
      return ResolveFailure(e.message);
    }
  }

  Future<ResolveResult> _analyzeStreamingParallel(
    Uri normalized, {
    required bool quickExtract,
  }) async {
    final variantsFuture = _chain
        .listMediaVariants(normalized)
        .catchError((Object e, StackTrace st) {
      VortexLog.resolve.fine('Variantes ignorées : $e', e, st);
      return <MediaVariant>[];
    });
    final resolveFuture = _chain.resolve(
      normalized,
      quickExtract: quickExtract,
    );
    final result = await resolveFuture;
    if (result is! ResolveSuccess) {
      unawaited(variantsFuture.then((_) {}, onError: (_, _) {}));
      return result;
    }
    try {
      final listed = await variantsFuture;
      final variants =
          listed.isNotEmpty ? listed : result.variants;
      return ResolveSuccess(
        result.resource,
        variants: keepPrimaryVideo(result.resource, variants),
      );
    } catch (e, st) {
      VortexLog.resolve.warning('Liste des variantes : $e', e, st);
      return result;
    }
  }

  Future<ResolveResult> _analyzeSequential(
    Uri normalized, {
    required bool fetchVariants,
    required bool quickExtract,
  }) async {
    final result = await _chain.resolve(
      normalized,
      quickExtract: quickExtract,
    );
    if (result is ResolveSuccess) {
      final success = result;
      if (!fetchVariants || success.variants.isNotEmpty) {
        return success;
      }
      try {
        final listed = await _chain.listMediaVariants(normalized);
        final variants = listed.isNotEmpty ? listed : success.variants;
        return ResolveSuccess(
          success.resource,
          variants: keepPrimaryVideo(success.resource, variants),
        );
      } catch (e, st) {
        VortexLog.resolve.warning('Liste des variantes : $e', e, st);
        return success;
      }
    }
    return result;
  }

  /// Si la résolution principale a trouvé une vidéo (ex. fusion Facebook) mais
  /// que la liste des qualités ne contient que de l’audio, on remet la vidéo en
  /// tête : sinon l’app téléchargerait la piste audio seule.
  static List<MediaVariant> keepPrimaryVideo(
    AnalyzedResource primary,
    List<MediaVariant> variants,
  ) {
    if (variants.isEmpty || primary.contentKind != ContentKind.video) {
      return variants;
    }
    final hasVideo = variants.any(
      (v) => v.resource.contentKind == ContentKind.video,
    );
    if (hasVideo) return variants;
    return [
      MediaVariant(
        id: 'primary_video',
        label: 'Vidéo · ${primary.fileName.split('.').last}',
        resource: primary,
        sortKey: 1_000_000,
      ),
      ...variants,
    ];
  }
}
