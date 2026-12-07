import 'package:dio/dio.dart';

import '../../core/logging/vortex_logger.dart';
import '../../downloads/platform_download_headers.dart';

/// Métadonnées publiques TikTok (aweme id) sans suivre les redirections trompeuses.
abstract final class TiktokOembed {
  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 20),
      headers: PlatformDownloadHeaders.tiktok(
        pageReferer: 'https://www.tiktok.com/',
      ),
    ),
  );

  static Future<String?> awemeId(String pageUrl) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        'https://www.tiktok.com/oembed',
        queryParameters: {'url': pageUrl.trim()},
      );
      final data = res.data;
      if (data == null) return null;
      final product = data['embed_product_id']?.toString();
      if (product != null && RegExp(r'^\d{10,}$').hasMatch(product)) {
        return product;
      }
      final html = data['html']?.toString() ?? '';
      final m = RegExp(r'/player/v1/(\d+)').firstMatch(html);
      return m?.group(1);
    } catch (e, st) {
      VortexLog.resolve.fine('TikTok oEmbed échec $pageUrl', e, st);
      return null;
    }
  }

  static Future<void> logAwemeComparison({
    required String labelA,
    required String urlA,
    required String labelB,
    required String urlB,
  }) async {
    final idA = await awemeId(urlA);
    final idB = await awemeId(urlB);
    VortexLog.share.info(
      'TikTok oEmbed $labelA=$idA ($urlA) | $labelB=$idB ($urlB)',
    );
  }
}