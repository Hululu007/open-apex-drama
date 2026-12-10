#!/usr/bin/env bash
# ApexDrama 应用内更新脚本（随包分发：<安装目录>/data/update.sh）。
#
# 用法：
#   update.sh <tar.gz> [安装目录] [等待退出的进程号]
#
# 由应用以 detached 方式拉起。顺序刻意是「能失败的都先做完」：
#   1) 校验包、解压到安装目录旁的暂存目录并检查内容；
#   2) 等旧进程退出（最多 WAIT_TIMEOUT 秒）；
#   3) 旧目录改名备份 → 暂存目录改名为安装目录 → 删备份；
#   4) RELAUNCH=1 时重新拉起应用。
# 所以包损坏、磁盘不够、目录没权限都发生在旧版本还完好的时候；改名这一
# 步失败会把备份放回去，不会留下「两个目录都跑不起来」的状态。
#
# 环境变量：
#   RELAUNCH=0       替换完不自动重新打开应用（默认 1）
#   WAIT_TIMEOUT=30  等待旧进程退出的秒数
#   APEX_UPDATE_LOG  日志文件（默认 <安装目录父级>/<目录名>-update.log）
#
# 只依赖 bash / tar / coreutils；Ubuntu 24.04 与 Debian 13 默认都有。
set -eu
set -o pipefail

exit_usage() {
  echo "用法: $0 <tar.gz> [安装目录] [等待退出的进程号]" >&2
  exit 2
}

TARBALL="${1:-}"
[ -n "$TARBALL" ] || exit_usage
APP_DIR_ARG="${2:-}"
WAIT_PID="${3:-}"
WAIT_TIMEOUT="${WAIT_TIMEOUT:-30}"
RELAUNCH="${RELAUNCH:-1}"

# 脚本固定在 <安装目录>/data/ 下，所以不带参数时按脚本位置反推安装目录。
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd -P)"
APP_DIR="$(readlink -f "${APP_DIR_ARG:-$(dirname "$SCRIPT_DIR")}")"
APP_PARENT="$(dirname "$APP_DIR")"
APP_NAME="$(basename "$APP_DIR")"

# 日志放在安装目录的父级：替换过程中安装目录本身会被改名，日志不能跟着走。
LOG_FILE="${APEX_UPDATE_LOG:-$APP_PARENT/$APP_NAME-update.log}"

log() {
  local line
  line="$(date '+%Y-%m-%d %H:%M:%S') [update] $*"
  printf '%s\n' "$line"
  if [ -n "$LOG_FILE" ]; then
    printf '%s\n' "$line" >>"$LOG_FILE" 2>/dev/null || true
  fi
}

die() {
  log "失败：$*（旧版本保持原样）"
  exit 1
}

STAGING=""
cleanup() {
  # 成功路径上暂存目录已被改名为安装目录，这里什么都不做。
  if [ -n "$STAGING" ] && [ -d "$STAGING" ]; then
    rm -rf "$STAGING" 2>/dev/null || true
  fi
}
trap cleanup EXIT

log "开始：包=$TARBALL 安装目录=$APP_DIR 等待进程=${WAIT_PID:-无}"

# ---- 1. 前置检查（这一步失败，应用还在跑，用户无感）----
[ -f "$TARBALL" ] || die "找不到更新包 $TARBALL"
[ -s "$TARBALL" ] || die "更新包是空文件 $TARBALL"
[ -d "$APP_DIR" ] || die "安装目录不存在 $APP_DIR"
[ -w "$APP_PARENT" ] || die "安装目录的父目录不可写 $APP_PARENT"

# 暂存目录与安装目录必须同文件系统：跨文件系统的 mv 不是 rename 而是
# 「先复制再删」，中途失败会留下半个目录。安装目录自己就是挂载点时无法
# 保证这一点，宁可拒绝也不冒险（把应用装到普通目录再重试即可）。
dev_app="$(stat -c %d "$APP_DIR" 2>/dev/null || true)"
dev_parent="$(stat -c %d "$APP_PARENT" 2>/dev/null || true)"
if [ -n "$dev_app" ] && [ -n "$dev_parent" ] && [ "$dev_app" != "$dev_parent" ]; then
  die "安装目录 $APP_DIR 与所在目录不在同一文件系统，无法原子替换"
fi

# 坏包不能让解压跑到一半才发现：先让 tar 通读一遍目录项。
tar -tzf "$TARBALL" >/dev/null 2>&1 || die "更新包损坏或不是 tar.gz：$TARBALL"

# 空间按包内文件的实际大小算（解压后的占用），再加 8MB 余量。
need_bytes="$(tar -tzvf "$TARBALL" 2>/dev/null | awk '{s += $3} END {print s + 0}')"
avail_kb="$(df -Pk "$APP_PARENT" 2>/dev/null | awk 'NR == 2 {print $4}')"
if [ "${need_bytes:-0}" -gt 0 ] && [ -n "${avail_kb:-}" ]; then
  if [ $((avail_kb * 1024)) -lt $((need_bytes + 8388608)) ]; then
    die "磁盘空间不足：解压需要约 $((need_bytes / 1048576))MB，可用 $((avail_kb / 1024))MB"
  fi
fi

# ---- 2. 解压到暂存目录并校验内容 ----
# 暂存目录与安装目录同一个父级 → 同一文件系统 → 最后一步是原子的 rename。
STAGING="$APP_PARENT/$APP_NAME.new.$$"
if [ -e "$STAGING" ]; then
  rm -rf "$STAGING" || die "无法清理残留的暂存目录 $STAGING"
fi
mkdir -p "$STAGING" || die "无法创建暂存目录 $STAGING"
log "解压到 $STAGING"
tar -xzf "$TARBALL" -C "$STAGING" || die "解压失败（磁盘已满或包损坏）"

# 发布包只有一个顶层 bundle/；也兼容直接把内容打在根上的包。
if [ -d "$STAGING/bundle" ]; then
  NEW_ROOT="$STAGING/bundle"
else
  NEW_ROOT="$STAGING"
fi

[ -f "$NEW_ROOT/apexduanju" ] || die "更新包里没有可执行文件 apexduanju"
chmod +x "$NEW_ROOT/apexduanju" 2>/dev/null || true
[ -x "$NEW_ROOT/apexduanju" ] || die "更新包里的 apexduanju 不可执行"
[ -f "$NEW_ROOT/lib/libopenhongguo.so" ] || die "更新包缺少 lib/libopenhongguo.so"
if [ ! -f "$NEW_ROOT/data/update.sh" ]; then
  # 不拦：这次更新照做，只是下次起应用内更新会退回网页下载。
  log "警告：新包不含 data/update.sh，下次更新需要手动下载"
fi
log "新版本内容校验通过"

# ---- 3. 等旧进程退出 ----
# 直接 kill -0 会把「已退出但还没被回收的僵死进程」当成活着，所以看
# /proc/<pid> 的状态位；没有 /proc 时退回 kill -0。
is_running() {
  local check_pid="$1"
  local rest
  if [ -d /proc ]; then
    [ -d "/proc/$check_pid" ] || return 1
    rest="$(sed 's/^.*) //' "/proc/$check_pid/stat" 2>/dev/null || true)"
    [ -n "$rest" ] || return 1
    [ "${rest%% *}" != "Z" ]
    return $?
  fi
  kill -0 "$check_pid" 2>/dev/null
}

if [ -n "$WAIT_PID" ]; then
  waited=0
  while is_running "$WAIT_PID"; do
    if [ "$waited" -ge "$WAIT_TIMEOUT" ]; then
      die "等待旧进程 $WAIT_PID 退出超时（${WAIT_TIMEOUT}s）"
    fi
    sleep 1
    waited=$((waited + 1))
  done
  log "旧进程已退出（等待 ${waited}s）"
fi

# ---- 4. 替换（两次 rename，失败要把备份放回去）----
BACKUP="$APP_PARENT/$APP_NAME.bak.$$"
if [ -e "$BACKUP" ]; then
  rm -rf "$BACKUP" || die "无法清理残留的备份目录 $BACKUP"
fi
log "备份当前版本：$BACKUP"
mv "$APP_DIR" "$BACKUP" || die "无法重命名当前安装目录（是否有文件被占用？）"
if ! mv "$NEW_ROOT" "$APP_DIR"; then
  if mv "$BACKUP" "$APP_DIR"; then
    die "新版本无法就位，已恢复旧版本"
  fi
  die "新版本无法就位，且恢复失败；旧版本在 $BACKUP"
fi
log "已切换到新版本"

# 备份删除只是回收磁盘：失败不影响新版本运行。
if ! rm -rf "$BACKUP" 2>/dev/null; then
  log "警告：未能删除备份 $BACKUP（可手动删除）"
fi

# ---- 5. 重新拉起 ----
if [ "$RELAUNCH" = "1" ]; then
  log "重新启动应用"
  ( cd "$APP_DIR" && nohup ./apexduanju >/dev/null 2>&1 & )
fi

log "更新完成"
exit 0
