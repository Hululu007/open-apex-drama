import 'dart:io';

import 'package:apexduanju/services/update_prompt.dart';
import 'package:flutter_test/flutter_test.dart';

/// Linux 应用内更新的路径约定：应用按 `<安装目录>/data/update.sh` 找脚本，
/// 下载好的包先拷到 `<安装目录>/apexduanju.update.tar.gz` 再由脚本 rename。
/// 这两处写错的表现是「静默退回网页下载」，所以单独盯住。
void main() {
  test('更新脚本固定在安装目录的 data/ 下', () {
    final String path = UpdatePrompt.linuxUpdateScriptPath('/opt/apexduanju');
    expect(
      path.split(Platform.pathSeparator).join('/'),
      '/opt/apexduanju/data/update.sh',
    );
  });

  test('暂存包放在安装目录里，与 update.sh 同一文件系统', () {
    final String path = UpdatePrompt.linuxStagedTarballPath('/opt/apexduanju');
    expect(
      path.split(Platform.pathSeparator).join('/'),
      '/opt/apexduanju/apexduanju.update.tar.gz',
    );
  });
}
