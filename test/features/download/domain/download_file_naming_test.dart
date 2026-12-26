import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:koyze/features/download/domain/download_file_naming.dart';
import 'package:koyze/features/download/domain/download_service.dart';
import 'package:koyze/features/player/domain/music_item.dart';

void main() {
  test('formatDownloadFileStem 按四种规则生成安全可读文件名', () {
    expect(
      formatDownloadFileStem(
        rule: DownloadFileNamingRule.singerDashSong,
        songName: '晴天',
        singer: '周杰伦',
        album: '叶惠美',
      ),
      '周杰伦 - 晴天',
    );
    expect(
      formatDownloadFileStem(
        rule: DownloadFileNamingRule.songDashSinger,
        songName: '晴天',
        singer: '周杰伦',
        album: '叶惠美',
      ),
      '晴天 - 周杰伦',
    );
    expect(
      formatDownloadFileStem(
        rule: DownloadFileNamingRule.songOnly,
        songName: '晴天',
        singer: '周杰伦',
        album: '叶惠美',
      ),
      '晴天',
    );
    expect(
      formatDownloadFileStem(
        rule: DownloadFileNamingRule.singerAlbumSong,
        songName: '晴天',
        singer: '周杰伦',
        album: '叶惠美',
      ),
      '周杰伦 - 叶惠美 - 晴天',
    );
  });

  test('缺失歌手/专辑、非法字符与 Windows 保留名均安全降级', () {
    expect(
      formatDownloadFileStem(
        rule: DownloadFileNamingRule.singerAlbumSong,
        songName: '晴天',
        singer: '周杰伦',
        album: '   ',
      ),
      '周杰伦 - 晴天',
    );
    expect(
      formatDownloadFileStem(
        rule: DownloadFileNamingRule.singerDashSong,
        songName: 'A/B:C*?"<>|',
        singer: '',
      ),
      'A B C',
    );
    expect(
      formatDownloadFileStem(
        rule: DownloadFileNamingRule.songOnly,
        songName: 'CON',
      ),
      'CON_track',
    );
    expect(
      formatDownloadFileStem(
        rule: DownloadFileNamingRule.songOnly,
        songName: '...',
      ),
      'track',
    );
  });

  test('resolveUniqueDownloadPath 遇到同名文件自动递增 (2)、(3) 不覆盖', () async {
    final dir = await Directory.systemTemp.createTemp('koyze_naming_');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    final first = resolveUniqueDownloadPath(
      directory: dir.path,
      stem: '周杰伦 - 晴天',
      extension: '.flac',
    );
    expect(first, '${dir.path}/周杰伦 - 晴天.flac');
    File(first).writeAsBytesSync([1, 2, 3]);

    final second = resolveUniqueDownloadPath(
      directory: dir.path,
      stem: '周杰伦 - 晴天',
      extension: '.flac',
    );
    expect(second, '${dir.path}/周杰伦 - 晴天 (2).flac');

    final third = resolveUniqueDownloadPath(
      directory: dir.path,
      stem: '周杰伦 - 晴天',
      extension: '.flac',
      occupiedPaths: {second},
    );
    expect(third, '${dir.path}/周杰伦 - 晴天 (3).flac');
  });

  test('DownloadService 支持动态切换文件命名规则', () {
    final service = DownloadService(
      downloader: (_, __, ___) async {},
      fileNamingRule: DownloadFileNamingRule.songDashSinger,
    );
    addTearDown(service.dispose);

    expect(service.fileNamingRule, DownloadFileNamingRule.songDashSinger);
    service.setFileNamingRule(DownloadFileNamingRule.singerAlbumSong);
    expect(service.fileNamingRule, DownloadFileNamingRule.singerAlbumSong);
  });

  test('DownloadFileNamingRule 持久化键值可往返解析且非法值回退默认', () {
    for (final rule in DownloadFileNamingRule.values) {
      expect(DownloadFileNamingRule.fromStorage(rule.storageKey), rule);
      expect(DownloadFileNamingRule.fromStorage(rule.name), rule);
    }
    expect(
      DownloadFileNamingRule.fromStorage(null),
      DownloadFileNamingRule.singerDashSong,
    );
    expect(
      DownloadFileNamingRule.fromStorage('unknown'),
      DownloadFileNamingRule.singerDashSong,
    );
  });

  test('MusicItem 元数据字段与命名规则字段衔接完整', () {
    final item = MusicItem(
      id: '1',
      name: '七里香',
      singer: '周杰伦',
      album: '七里香',
      source: 'tx',
    );
    expect(
      formatDownloadFileStem(
        rule: DownloadFileNamingRule.singerAlbumSong,
        songName: item.name,
        singer: item.singer,
        album: item.album,
      ),
      '周杰伦 - 七里香 - 七里香',
    );
  });
}
