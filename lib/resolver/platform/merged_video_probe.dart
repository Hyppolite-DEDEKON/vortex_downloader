import 'dart:io';

import 'package:video_player/video_player.dart';

/// Vérifie qu’un fichier local contient bien une piste vidéo (pas audio seul en .mp4).
abstract final class MergedVideoProbe {
  static Future<bool> hasVideoTrack(String path) async {
    final file = File(path);
    if (!await file.exists()) return false;
    final controller = VideoPlayerController.file(file);
    try {
      await controller.initialize().timeout(const Duration(seconds: 20));
      final size = controller.value.size;
      return size.width > 0 && size.height > 0;
    } catch (_) {
      return false;
    } finally {
      await controller.dispose();
    }
  }
}