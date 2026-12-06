import 'dart:async';

import '../core/errors/app_exception.dart';
import '../core/logging/vortex_logger.dart';
import '../core/utils/url_security.dart';
import 'platform/streaming_hosts.dart';
import 'resolve_result.dart';
import 'source_resolver.dart';

class LinkAnalyzer {
  LinkAnalyzer(this._chain);
  final SourceResolverChain _chain;

  Future<ResolveResult> analyze(
    String raw, {
    bool fetchVariants = true,
  }) async {
    final uri = UrlSecurity.parseAndValidate(raw);
    if (uri == null) {
      return const ResolveFailure('URL invalide (http/https uniquement).');
    }
    try {
      final normalized = UrlSecurity.normalize(uri);
      if (fetchVariants && StreamingHosts.matches(normalized.host)) {
        return _analyzeStreamingParallel(normalized);
      }
      return _analyzeSequential(normalized, fetchVariants: fetchVariants);
    } on SecurityBlockedException catch (e) {
      VortexLog.resolve.warning('Sécurité : ${e.message}');
      return ResolveFailure(e.message);
    } on AppException catch (e) {
      VortexLog.resolve.warning('Erreur analyse : ${e.message}');
      return ResolveFailure(e.message);
    }
  }

  Future<ResolveResult> _analyzeStreamingParallel(Uri normalized) async {
    final variantsFuture = _chain.listMediaVariants(normalized);
    final resolveFuture = _chain.resolve(normalized);
    final result = await resolveFuture;
    if (result is! ResolveSuccess) {
      unawaited(variantsFuture.then((_) {}, onError: (_, _) {}));
      return result;
    }
    try {
      final listed = await variantsFuture;
      final variants =
          listed.isNotEmpty ? listed : result.variants;
      return ResolveSuccess(result.resource, variants: variants);
    } catch (e, st) {
      VortexLog.resolve.warning('Liste des variantes : $e', e, st);
      return result;
    }
  }

  Future<ResolveResult> _analyzeSequential(
    Uri normalized, {
    required bool fetchVariants,
  }) async {
    final result = await _chain.resolve(normalized);
    if (result is ResolveSuccess) {
      final success = result;
      if (!fetchVariants || success.variants.isNotEmpty) {
        return success;
      }
      try {
        final listed = await _chain.listMediaVariants(normalized);
        final variants = listed.isNotEmpty ? listed : success.variants;
        return ResolveSuccess(success.resource, variants: variants);
      } catch (e, st) {
        VortexLog.resolve.warning('Liste des variantes : $e', e, st);
        return success;
      }
    }
    return result;
  }
}