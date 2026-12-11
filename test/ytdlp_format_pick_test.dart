import 'package:extractor/extractor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vortex/downloads/extractor_download_headers.dart';
import 'package:vortex/resolver/analyzed_resource.dart';
import 'package:vortex/resolver/link_analyzer.dart';
import 'package:vortex/resolver/media_variant.dart';
import 'package:vortex/resolver/platform/ytdlp_format_pick.dart';
import 'package:vortex/resolver/platform/ytdlp_variant_list.dart';

void main() {
  test(
    'dashTracksMergeSelector choisit la meilleure vidéo et la meilleure audio',
    () {
      final info = VideoInfo(
        title: 'test',
        formats: [
          VideoFormat(
            formatId: 'v360',
            url: 'https://example.com/v360.mp4',
            vcodec: 'avc1',
            acodec: 'none',
            height: 360,
          ),
          VideoFormat(
            formatId: 'v720',
            url: 'https://example.com/v720.mp4',
            vcodec: 'avc1',
            acodec: 'none',
            height: 720,
          ),
          VideoFormat(
            formatId: 'a128',
            url: 'https://example.com/a128.m4a',
            vcodec: 'none',
            acodec: 'mp4a',
            tbr: 128,
          ),
        ],
      );
      expect(YtdlpFormatPick.dashTracksMergeSelector(info), 'v720+a128');
    },
  );

  group('classify (convention yt-dlp)', () {
    test('codecs inconnus + ext vidéo = vidéo complète (Facebook sd/hd)', () {
      expect(
        YtdlpFormatPick.classify(vcodec: null, acodec: null, ext: 'mp4'),
        YtdlpTrackKind.muxed,
      );
    });
    test("'none' = piste absente", () {
      expect(
        YtdlpFormatPick.classify(vcodec: 'avc1', acodec: 'none', ext: 'mp4'),
        YtdlpTrackKind.videoOnly,
      );
      expect(
        YtdlpFormatPick.classify(vcodec: 'none', acodec: 'mp4a', ext: 'm4a'),
        YtdlpTrackKind.audioOnly,
      );
      expect(
        YtdlpFormatPick.classify(vcodec: 'none', acodec: 'none', ext: 'mhtml'),
        YtdlpTrackKind.none,
      );
    });
  });

  // Réponse type de yt-dlp pour une vidéo Facebook.
  const facebookFormats = [
    YtdlpFormatEntry(url: 'https://fb.cdn/sd.mp4', formatId: 'sd', ext: 'mp4'),
    YtdlpFormatEntry(url: 'https://fb.cdn/hd.mp4', formatId: 'hd', ext: 'mp4'),
    YtdlpFormatEntry(
      url: 'https://fb.cdn/v1080.mp4',
      formatId: '1080v',
      ext: 'mp4',
      vcodec: 'avc1.640028',
      acodec: 'none',
      height: 1080,
    ),
    YtdlpFormatEntry(
      url: 'https://fb.cdn/a.m4a',
      formatId: 'audio',
      ext: 'm4a',
      vcodec: 'none',
      acodec: 'mp4a.40.5',
      tbr: 64,
    ),
  ];
  const fbUrl = 'https://www.facebook.com/watch/?v=123';

  test('Facebook : fusion HD en tête, sd/hd proposés, audio en option', () {
    final variants = YtdlpVariantList.build(
      pageUrl: fbUrl,
      title: 'clip',
      formats: facebookFormats,
      canMerge: true,
    );
    expect(variants.first.id, 'merged_best');
    expect(
      ExtractorDownloadHeaders.isMergedDownload(
        variants.first.resource.downloadHeaders,
      ),
      isTrue,
    );
    final ids = variants.map((v) => v.id).toList();
    expect(ids, containsAll(['hd', 'sd', 'audio']));
    expect(ids, isNot(contains('1080v')));
    expect(ids.indexOf('hd'), lessThan(ids.indexOf('sd')));
    final audio = variants.firstWhere((v) => v.id == 'audio');
    expect(audio.resource.contentKind, ContentKind.audio);
    expect(audio.label, contains('audio seul'));
  });

  test('Pistes DASH seules sans fusion possible : jamais l’audio seul', () {
    final variants = YtdlpVariantList.build(
      pageUrl: fbUrl,
      title: 'clip',
      formats: facebookFormats.skip(2).toList(),
      canMerge: false,
    );
    expect(variants, isEmpty);
  });

  test('keepPrimaryVideo remet la vidéo si la liste n’a que de l’audio', () {
    const primary = AnalyzedResource(
      finalUrl: fbUrl,
      fileName: 'clip.mp4',
      resolverName: 'yt-dlp',
      contentKind: ContentKind.video,
    );
    const audio = MediaVariant(
      id: 'audio',
      label: 'm4a',
      resource: AnalyzedResource(
        finalUrl: 'https://fb.cdn/a.m4a',
        fileName: 'clip.m4a',
        resolverName: 'yt-dlp',
        contentKind: ContentKind.audio,
      ),
    );
    final out = LinkAnalyzer.keepPrimaryVideo(primary, [audio]);
    expect(out.first.resource, same(primary));
    expect(out, hasLength(2));
  });
}
