import '../clipboard/clipboard_service.dart';
import '../core/logging/vortex_logger.dart';
import '../core/utils/url_security.dart';
import '../resolver/platform/tiktok_oembed.dart';

/// Choisit la meilleure URL quand TikTok envoie un lien court dans le partage.
abstract final class TiktokShareUrlResolver {
  static bool _isTiktokUrl(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host == 'tiktok.com' || host.endsWith('.tiktok.com');
  }

  /// Diagnostic uniquement : le menu Partager prime toujours sur le presse-papiers.
  static Future<void> logShareDiagnostics(String intentUrl) async {
    if (!_isTiktokUrl(intentUrl)) return;

    final clip = await ClipboardService().readUrl();
    if (clip == null || !_isTiktokUrl(clip)) {
      VortexLog.share.fine(
        'TikTok partage : intent=$intentUrl (presse-papiers vide ou hors TikTok)',
      );
      final intentId = await TiktokOembed.awemeId(intentUrl);
      if (intentId != null) {
        VortexLog.share.info('TikTok partage : oEmbed intent aweme=$intentId');
      }
      return;
    }

    final intentNorm = UrlSecurity.normalize(
      UrlSecurity.parseAndValidate(intentUrl)!,
    ).toString();
    final clipNorm = UrlSecurity.normalize(
      UrlSecurity.parseAndValidate(clip)!,
    ).toString();

    if (intentNorm == clipNorm) {
      VortexLog.share.fine('TikTok partage : intent = presse-papiers');
      return;
    }

    await TiktokOembed.logAwemeComparison(
      labelA: 'intent',
      urlA: intentUrl,
      labelB: 'clipboard',
      urlB: clip,
    );
    VortexLog.share.info(
      'TikTok partage : intent conservé (ignorer presse-papiers $clipNorm)',
    );
  }
}