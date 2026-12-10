"""构造 Release 正文：保留 GitHub 自动生成的 What's Changed / Full Changelog，
加上简短说明段与底部多平台下载徽标。输入当前正文（stdin），输出新正文（stdout）。

用法：
  python3 tool/build_release_notes.py <版本> < 当前正文.md > 新正文.md
      预发布：插「## 预发布版本」说明到 Full Changelog 前。
  python3 tool/build_release_notes.py <版本> --summary-file notes.md < 当前正文.md > 新正文.md
      转正：用 notes.md（含「## 本次更新」标题）插到 What's Changed 前。

幂等：先剥离旧的说明段与下载段，再重新插入，重复执行结果不变。
"""
import argparse
import sys

BASE = 'https://github.com/Sxuan-Coder/open-apex-drama/releases/download/v'
DROPPED = (
    '## 本次更新', '## 预发布版本', '## 多平台下载',
    '## iOS', '## macOS', '## Linux',
)
PRE_NOTE = [
    '## 预发布版本', '',
    '这是预发布版本，包含最新改动，可能存在未发现的问题；',
    '欢迎试用并反馈。正式版说明以本页后续更新为准。',
]


def download_section(ver):
    def badge(label, file, url):
        return '[![' + label + '](' + url + ')](' + BASE + ver + '/' + file + ')'

    items = [
        badge('Android arm64', 'ApexDrama-v' + ver + '-arm64-v8a.apk',
              'https://img.shields.io/badge/Android-arm64%20v8a-3DDC84?style=for-the-badge&logo=android&logoColor=white'),
        badge('Android armv7', 'ApexDrama-v' + ver + '-armeabi-v7a.apk',
              'https://img.shields.io/badge/Android-armeabi%20v7a-3DDC84?style=for-the-badge&logo=android&logoColor=white'),
        badge('Windows 安装器', 'ApexDrama-' + ver + '-windows-x64-setup.exe',
              'https://img.shields.io/badge/Windows-setup.exe-0078D6?style=for-the-badge&logo=windows&logoColor=white'),
        badge('Windows 便携版', 'ApexDrama-' + ver + '-windows-x64.zip',
              'https://img.shields.io/badge/Windows-zip-0078D6?style=for-the-badge&logo=windows&logoColor=white'),
        badge('macOS', 'ApexDrama-' + ver + '-macos-universal.zip',
              'https://img.shields.io/badge/macOS-universal-000000?style=for-the-badge&logo=apple&logoColor=white'),
        badge('iOS', 'ApexDrama-' + ver + '_ios_unsigned.ipa',
              'https://img.shields.io/badge/iOS-unsigned%20IPA-555555?style=for-the-badge&logo=apple&logoColor=white'),
        badge('Linux', 'ApexDrama-' + ver + '-linux-x64.tar.gz',
              'https://img.shields.io/badge/Linux-x64-FCC624?style=for-the-badge&logo=linux&logoColor=black'),
    ]
    return ['## 多平台下载', '', ' '.join(items)]


def strip_sections(lines):
    out, skipping = [], False
    for line in lines:
        if line.startswith('## '):
            skipping = line.strip() in DROPPED
            if skipping:
                continue
        if skipping:
            continue
        out.append(line)
    while out and not out[-1].strip():
        out.pop()
    return out


def insert_before(out, marker, block):
    for i, line in enumerate(out):
        if line.strip() == marker:
            return out[:i] + block + [''] + out[i:]
    return out + [''] + block


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('version')
    ap.add_argument('--summary-file')
    ap.add_argument('--body-file', help='从文件读正文（默认 stdin）；Windows PS 下用此参数避开管道编码问题')
    ap.add_argument('--output-file', help='写文件（默认 stdout）')
    args = ap.parse_args()
    if args.body_file:
        with open(args.body_file, encoding='utf-8') as f:
            raw = f.read()
    else:
        raw = sys.stdin.read()
    out = strip_sections(raw.split('\n'))
    if args.summary_file:
        with open(args.summary_file, encoding='utf-8') as f:
            summary = f.read().strip().split('\n')
        out = insert_before(out, "## What's Changed", summary)
    else:
        out = insert_before(out, '**Full Changelog**', PRE_NOTE)
    out += ['', ''] + download_section(args.version)
    result = '\n'.join(out) + '\n'
    if args.output_file:
        with open(args.output_file, 'w', encoding='utf-8', newline='\n') as f:
            f.write(result)
    else:
        sys.stdout.write(result)


if __name__ == '__main__':
    main()
