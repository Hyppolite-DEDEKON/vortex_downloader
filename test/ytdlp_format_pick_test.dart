import 'package:extractor/extractor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vortex/resolver/platform/ytdlp_format_pick.dart';

void main() {
  test('dashTracksMergeSelector choisit la meilleure vidéo et la meilleure audio', () {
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
  });
}