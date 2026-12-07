import 'package:dio/dio.dart';

import 'resolve_result.dart';

abstract class SourceResolver {
  String get name;
  Future<ResolveResult> resolve(Uri uri, ProbeContext ctx);
}

class ProbeContext {
  ProbeContext(this.dio, {this.quickExtract = false});

  final Dio dio;

  /// Prefetch : une seule extraction yt-dlp, sans essais de fusion lourds.
  final bool quickExtract;
}
