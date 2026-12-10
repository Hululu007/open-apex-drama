#!/usr/bin/env python3
"""核对 Darwin 发布包里的 media_kit_video 是真实实现，而不是空 stub。

背景：media_kit_video 的 SPM 清单若采用「兄弟目录是否存在」判 libs，
在 git path 依赖布局下会判失败，只编 stub——插件不注册 channel，
表现是 macOS / iOS 视频全黑而音频、弹幕正常。stub 与真实实现在产物上的
判据很稳定：真实实现会链 media_kit_video.framework，framework 内有
VideoOutputManager.Create；stub 只有空的 register，两者都没有。

只读 zip 条目的字节，不落盘、不执行包内代码。

用法：
  python3 tool/verify_darwin_video_plugin.py macos dist/*-macos-universal.zip
  python3 tool/verify_darwin_video_plugin.py ios out/*.ipa
"""

from __future__ import annotations

import argparse
import sys
import zipfile
from pathlib import Path

CHANNEL_METHOD = b"VideoOutputManager.Create"
FRAMEWORK_LINK = b"@rpath/media_kit_video.framework"


def find(names: list[str], suffix: str) -> list[str]:
    return [name for name in names if name.endswith(suffix)]


def contains(archive: zipfile.ZipFile, names: list[str], marker: bytes) -> bool:
    # framework 根目录的 media_kit_video 是符号链接（几十字节），真实二进制在
    # Versions/A/ 下，命中任一即可。
    return any(marker in archive.read(name) for name in names)


def check_macos(archive: zipfile.ZipFile) -> list[str]:
    names = archive.namelist()
    problems: list[str] = []

    frameworks = [
        name
        for name in names
        if "media_kit_video.framework/" in name and name.endswith("/media_kit_video")
    ]
    if not frameworks:
        problems.append("缺少 Contents/Frameworks/media_kit_video.framework（疑似 stub）")
    elif not contains(archive, frameworks, CHANNEL_METHOD):
        problems.append("media_kit_video framework 内没有 VideoOutputManager.Create")

    executables = find(names, "/Contents/MacOS/apexduanju")
    if not executables:
        problems.append("找不到 Contents/MacOS/apexduanju")
    elif not contains(archive, executables, FRAMEWORK_LINK):
        problems.append("主程序没有链接 media_kit_video.framework（疑似 stub）")

    return problems


def check_ios(archive: zipfile.ZipFile) -> list[str]:
    runners = find(archive.namelist(), "Payload/Runner.app/Runner")
    if not runners:
        return ["找不到 Payload/Runner.app/Runner"]

    if not (
        contains(archive, runners, FRAMEWORK_LINK)
        or contains(archive, runners, CHANNEL_METHOD)
    ):
        return ["Runner 没有链接 media_kit_video.framework（疑似 stub）"]
    return []


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("kind", choices=("macos", "ios"))
    parser.add_argument("artifact", type=Path)
    args = parser.parse_args()

    if not args.artifact.is_file():
        print(f"FAIL: 产物不存在：{args.artifact}")
        return 1

    with zipfile.ZipFile(args.artifact) as archive:
        problems = (
            check_macos(archive) if args.kind == "macos" else check_ios(archive)
        )

    if problems:
        for problem in problems:
            print(f"FAIL: {problem}")
        return 1

    print(f"OK: {args.artifact} 的 media_kit_video 是真实实现")
    return 0


if __name__ == "__main__":
    sys.exit(main())
