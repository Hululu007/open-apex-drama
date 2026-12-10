#!/usr/bin/env bash
#
# ApexDrama Linux（x64）安装 / 升级脚本。
#
# 一行安装：
#   curl -fsSL https://github.com/Sxuan-Coder/open-apex-drama/releases/latest/download/ApexDrama-install.sh | bash
#
# 流程：解析最新版本 → 按国内镜像链下载 `ApexDrama-<版本>-linux-x64.tar.gz`
# → 装到 ~/.local/opt/apexduanju（先在旁边的暂存目录解压校验，再用两次
# rename 替换，老版本在失败时保持原样）→ 写应用菜单项与图标 → 链到
# ~/.local/bin。重复执行即升级：收藏 / 观看记录在 XDG 数据目录里，本脚本
# 不碰。
#
# 环境变量：
#   APEX_VERSION  指定版本，跳过版本解析
#   APEX_TARBALL  本地 tar.gz，跳过下载（离线 / 内网 / 自测）
#   APEX_PREFIX   安装目录，默认 ~/.local/opt/apexduanju
#
# 需要：curl、tar；运行期还需要系统的 libmpv（随包不带，缺了只提示）。

set -eu
set -o pipefail

OWNER="Sxuan-Coder"
REPO="open-apex-drama"
PREFIX="${APEX_PREFIX:-$HOME/.local/opt/apexduanju}"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
APPS_DIR="$DATA_HOME/applications"
ICON_DIR="$DATA_HOME/icons/hicolor/128x128/apps"
BIN_DIR="$HOME/.local/bin"

say() { printf '%s\n' "$*"; }
warn() { printf '警告：%s\n' "$*" >&2; }
die() {
  printf '错误：%s\n' "$*" >&2
  exit 1
}

WORK_DIR=""
STAGING=""
cleanup() {
  if [ -n "$WORK_DIR" ] && [ -d "$WORK_DIR" ]; then rm -rf "$WORK_DIR" 2>/dev/null || true; fi
  if [ -n "$STAGING" ] && [ -d "$STAGING" ]; then rm -rf "$STAGING" 2>/dev/null || true; fi
}
trap cleanup EXIT

# 官方 API 优先；被限流 / 不通时改读 updates.json 镜像（与应用的检查顺序
# 一致，见 lib/services/update_service.dart）。
latest_tag_from_api() {
  curl -fsSL --connect-timeout 6 --max-time 15 \
    -H 'User-Agent: ApexDrama-Installer' \
    "https://api.github.com/repos/$OWNER/$REPO/releases/latest" 2>/dev/null |
    sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -n 1
}

latest_version_from_manifest() {
  local url body ver
  for url in \
    "https://xget.xi-xu.me/gh/$OWNER/$REPO/raw/master/updates.json" \
    "https://cdn.jsdelivr.net/gh/$OWNER/$REPO@master/updates.json" \
    "https://fastly.jsdelivr.net/gh/$OWNER/$REPO@master/updates.json" \
    "https://raw.githubusercontent.com/$OWNER/$REPO/master/updates.json"; do
    body="$(curl -fsSL --connect-timeout 6 --max-time 15 "$url" 2>/dev/null || true)"
    [ -n "$body" ] || continue
    # 顶层键就是版本号（缩进两格、"x.y.z": {），取最大的一个。
    ver="$(printf '%s\n' "$body" |
      sed -n 's/^ *"\([0-9][0-9.]*\)": *{.*/\1/p' |
      sort -V | tail -n 1)"
    if [ -n "$ver" ]; then
      printf '%s\n' "$ver"
      return 0
    fi
  done
  return 1
}

resolve_version() {
  local tag ver
  if [ -n "${APEX_VERSION:-}" ]; then
    printf '%s\n' "${APEX_VERSION#v}"
    return 0
  fi
  say "查询最新版本…"
  tag="$(latest_tag_from_api || true)"
  if [ -n "$tag" ]; then
    printf '%s\n' "${tag#v}"
    return 0
  fi
  warn "GitHub 接口不可用，改读 updates.json 镜像"
  ver="$(latest_version_from_manifest || true)"
  if [ -n "$ver" ]; then
    printf '%s\n' "$ver"
    return 0
  fi
  return 1
}

# 下载候选顺序与应用的镜像链一致：gh-proxy → ghfast.top → xget → 官方直链。
# 每个候选都要「下完 + 能当 tar.gz 解开」才算成功。
download_tarball() {
  local version="$1" dest="$2"
  local asset base url
  asset="ApexDrama-$version-linux-x64.tar.gz"
  base="https://github.com/$OWNER/$REPO/releases/download/v$version/$asset"
  for url in \
    "https://gh-proxy.com/$base" \
    "https://ghfast.top/$base" \
    "https://xget.xi-xu.me/gh/$OWNER/$REPO/releases/download/v$version/$asset" \
    "$base"; do
    say "下载：$url"
    if curl -fL --connect-timeout 10 --max-time 600 --retry 1 --retry-delay 1 \
      -o "$dest" "$url" 2>/dev/null &&
      [ -s "$dest" ] &&
      tar -tzf "$dest" >/dev/null 2>&1; then
      return 0
    fi
    rm -f "$dest"
  done
  return 1
}

# ---- 0. 环境 ----
arch="$(uname -m)"
[ "$arch" = "x86_64" ] || die "只提供 x86_64 包，当前架构是 $arch"
command -v curl >/dev/null 2>&1 || die "缺少 curl，请先安装（sudo apt install curl）"
command -v tar >/dev/null 2>&1 || die "缺少 tar"

# libmpv 是运行期依赖（media_kit 链接系统库），随包不带；缺了应用起不来。
# 只提示不中断：装包本身是完好的，装完再补库即可。
if ! ldconfig -p 2>/dev/null | grep -q 'libmpv\.so\.2'; then
  warn "没有找到 libmpv.so.2，应用可能无法启动或播放"
  warn "Ubuntu 24.04 / Debian 13 上执行：sudo apt install libmpv2"
fi

# ---- 1. 取包 ----
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/apexduanju-install.XXXXXX")" ||
  die "无法创建临时目录"

if [ -n "${APEX_TARBALL:-}" ]; then
  TARBALL="$APEX_TARBALL"
  [ -f "$TARBALL" ] || die "APEX_TARBALL 指向的文件不存在：$TARBALL"
  # 从发布命名里反推版本，只用于提示；本地包不必严格合规。
  version="$(basename "$TARBALL" |
    sed -n 's/^ApexDrama-\([0-9][0-9.]*\)-linux-x64\.tar\.gz$/\1/p')"
  version="${APEX_VERSION:-${version:-unknown}}"
  say "使用本地安装包：$TARBALL"
else
  version="$(resolve_version)" ||
    die "无法解析最新版本，请用 APEX_VERSION=x.y.z 指定后重试"
  TARBALL="$WORK_DIR/ApexDrama-$version-linux-x64.tar.gz"
  say "目标版本：$version"
  download_tarball "$version" "$TARBALL" ||
    die "下载失败：所有镜像都不可用，可到 Release 页手动下载"
fi
tar -tzf "$TARBALL" >/dev/null 2>&1 || die "安装包损坏：$TARBALL"

# ---- 2. 解压到暂存目录并校验 ----
say "安装到 $PREFIX（版本 $version）"
if [ -e "$PREFIX" ] && [ ! -d "$PREFIX" ]; then
  die "$PREFIX 已存在且不是目录"
fi
parent="$(dirname "$PREFIX")"
mkdir -p "$parent" || die "无法创建 $parent"
[ -w "$parent" ] || die "$parent 不可写"

# 跨文件系统的 mv 是「先复制再删」，不是原子的；升级时遇到这种安装目录
# 宁可拒绝，避免中途失败留下半个目录。
if [ -d "$PREFIX" ]; then
  dev_prefix="$(stat -c %d "$PREFIX" 2>/dev/null || true)"
  dev_parent="$(stat -c %d "$parent" 2>/dev/null || true)"
  if [ -n "$dev_prefix" ] && [ -n "$dev_parent" ] && [ "$dev_prefix" != "$dev_parent" ]; then
    die "$PREFIX 与所在目录不在同一文件系统，无法原子替换"
  fi
fi

# 暂存目录与安装目录同一个父级 → 同一文件系统 → 最后一步是原子的。
STAGING="$parent/$(basename "$PREFIX").new.$$"
rm -rf "$STAGING" 2>/dev/null || true
mkdir -p "$STAGING" || die "无法创建暂存目录 $STAGING"
tar -xzf "$TARBALL" -C "$STAGING" || die "解压失败（磁盘已满或包损坏）"

# 发布包只有一个顶层 bundle/；也兼容直接把内容打在根上的包。
if [ -d "$STAGING/bundle" ]; then
  NEW_ROOT="$STAGING/bundle"
else
  NEW_ROOT="$STAGING"
fi
[ -f "$NEW_ROOT/apexduanju" ] || die "安装包里没有可执行文件 apexduanju"
[ -f "$NEW_ROOT/lib/libopenhongguo.so" ] || die "安装包缺少 lib/libopenhongguo.so"
chmod +x "$NEW_ROOT/apexduanju" 2>/dev/null || true
[ -x "$NEW_ROOT/apexduanju" ] || die "安装包里的 apexduanju 不可执行"

# ---- 3. 替换（失败要把旧版本放回去）----
if [ -d "$PREFIX" ]; then
  BACKUP="$parent/$(basename "$PREFIX").bak.$$"
  rm -rf "$BACKUP" 2>/dev/null || true
  say "备份旧版本：$BACKUP"
  mv "$PREFIX" "$BACKUP" || die "无法重命名旧版本（是否有进程占用？）"
  if ! mv "$NEW_ROOT" "$PREFIX"; then
    if mv "$BACKUP" "$PREFIX"; then
      die "新版本无法就位，已恢复旧版本"
    fi
    die "新版本无法就位，且恢复失败；旧版本在 $BACKUP"
  fi
  rm -rf "$BACKUP" 2>/dev/null || warn "未能删除备份 $BACKUP（可手动删除）"
  say "已升级"
else
  mv "$NEW_ROOT" "$PREFIX" || die "无法就位新版本"
  say "已安装"
fi

# ---- 4. 桌面入口 / 图标 / 命令 ----
mkdir -p "$ICON_DIR" "$APPS_DIR" 2>/dev/null || true
ICON_PATH="$PREFIX/data/apexduanju.png"
if [ -f "$ICON_PATH" ] && cp -f "$ICON_PATH" "$ICON_DIR/apexduanju.png" 2>/dev/null; then
  ICON_PATH="$ICON_DIR/apexduanju.png"
fi

# 菜单项写不进去不该让整个安装失败：应用已经在磁盘上了，用户还能从
# 安装目录直接运行。
if cat >"$APPS_DIR/apexduanju.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=ApexDrama
GenericName=Short Drama Player
Comment=短剧客户端
Exec="$PREFIX/apexduanju"
Icon=$ICON_PATH
Terminal=false
Categories=AudioVideo;Video;Player;
StartupWMClass=com.apex.apexduanju
EOF
then
  chmod 0644 "$APPS_DIR/apexduanju.desktop" 2>/dev/null || true
else
  warn "未能写入菜单项 $APPS_DIR/apexduanju.desktop（不影响使用）"
fi

# 菜单缓存：有 update-desktop-database 就刷新，没有也不影响（多数桌面会
# 自己发现新文件）。
if command -v update-desktop-database >/dev/null 2>&1; then
  update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
fi

SHELL_HINT="$BIN_DIR/apexduanju"
if mkdir -p "$BIN_DIR" 2>/dev/null && [ -w "$BIN_DIR" ]; then
  if ln -sfn "$PREFIX/apexduanju" "$BIN_DIR/apexduanju"; then
    :
  else
    SHELL_HINT=""
  fi
else
  SHELL_HINT=""
fi

cat <<EOF

安装完成：$version
  安装目录：$PREFIX
  菜单项：  $APPS_DIR/apexduanju.desktop
启动方式：
  - 在应用菜单里搜索「ApexDrama」
  - 终端执行：$PREFIX/apexduanju
EOF
if [ -n "$SHELL_HINT" ]; then
  cat <<EOF
  - 或（~/.local/bin 在 PATH 里时）：apexduanju
EOF
fi
cat <<EOF

以后再升级，重跑本脚本即可（也可以等应用内提示更新）。
EOF
