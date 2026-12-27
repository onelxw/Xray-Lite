#!/usr/bin/env bash
BASE=/etc/xray-lite
STATE=$BASE/state.json
BACKUPS=$BASE/backups
PENDING=$BASE/pending.json
OWNER=$BASE/owned
STORE=/usr/local/share/xray-lite
BIN=/usr/local/bin/xray
UNIT=/etc/systemd/system/xray.service
CONF_DIR=/usr/local/etc/xray
CONF=$CONF_DIR/config.json
XRAY=$BIN
WORK='' TX='' RED='' GREEN='' YELLOW='' NORMAL='' PURGE_EMPTY=0
if [[ -t 2 && -z ${NO_COLOR+x} && ${TERM-} != dumb ]]; then
    RED=$'\e[31m'; GREEN=$'\e[32m'; YELLOW=$'\e[33m'; NORMAL=$'\e[0m'
fi
say()  { printf '%s\n' "$*" >&2; }
ok()   { say "$GREEN$*$NORMAL"; }
warn() { say "$YELLOW$*$NORMAL"; }
die()  { say "${RED}错误：$*$NORMAL"; exit 1; }
cancel() { warn '已取消。'; exit 1; }
restart_notice() { warn '会中断现有连接，当前运行周期的内存流量统计可能清零。'; }

ask() {
    local title=$1 default=${2-} line
    printf '%s%s：' "$title" "${default:+ [$default]}" >&2
    IFS= read -r line || cancel
    REPLY=${line:-$default}
}
secret() {
    printf '%s：' "$1" >&2
    IFS= read -rs REPLY || cancel
    printf '\n' >&2
}
confirm() {
    ask "$1 (y/N)" n
    [[ $REPLY == [yY] ]] || cancel
}
choose() {
    local title=$1 def=$2 pattern=$3
    while :; do
        ask "$title" "$def"
        [[ $REPLY =~ $pattern ]] && return 0
        warn '选项无效，请重新输入。'
    done
}

# 不跟随路径中的符号链接。仅对本项目的固定绝对路径使用。
safe_path() {
    local p=$1
    [[ $p == /* && $p != *'/../'* && $p != *'/./'* ]] || die '路径无效。'
    while [[ -n $p ]]; do
        [[ ! -L $p ]] || die "拒绝符号链接：$p"
        p=${p%/*}
    done
}
private_dir() {
    safe_path "$1"
    if [[ ! -e $1 ]]; then install -d -m 700 -o root -g root "$1"; fi
    [[ -d $1 && $(stat -c '%u:%a' "$1") == 0:700 ]] || die "需要 root:0700 目录：$1"
}
private_file() {
    safe_path "$1"
    [[ -f $1 && $(stat -c '%u:%a:%h' "$1") == 0:600:1 ]] || die "需要独立的 root:0600 文件：$1"
}
# 同文件系统内先写入随机文件，再执行 rename。
atomic() {
    local from=$1 dest=$2 mode=${3:-600} group=${4:-root} tmp
    safe_path "$dest"
    tmp=$(mktemp "${dest%/*}/.xl.XXXXXXXX")
    if ! install -m "$mode" -o root -g "$group" -- "$from" "$tmp" ||
        ! mv -fT -- "$tmp" "$dest"; then
        rm -f -- "$tmp"
        return 1
    fi
}
digest() { sha256sum < "$1" | cut -d ' ' -f1; }
https() {
    curl -q -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 10 \
        --max-time 180 --retry 2 "$@"
}
cleanup() {
    local rc=$?
    trap - EXIT
    trap '' INT TERM HUP
    set +e
    if [[ -n $TX ]]; then
        warn '操作未完成，正在回滚。'
        (set -e; rollback_transaction)
        local rollback_rc=$?
        if (( rollback_rc == 0 )); then ok '已回滚并核验原状态。'
        else warn "自动回滚未完全成功。已保留恢复材料 $BASE/recovery，请先检查服务和磁盘。"; fi
        rc=1
    fi
    if [[ $WORK == "$BASE"/.work.* ]]; then rm -rf -- "$WORK"; fi
    if [[ $PURGE_EMPTY == 1 && -z $(find "$BASE" -mindepth 1 ! -name .managed -print -quit) ]]; then
        rm -f -- "$BASE/.managed"
        rmdir "$BASE" 2>/dev/null || :
    fi
    exit "$rc"
}
begin_operation() {
    local flag=-x
    private_dir "$BASE"
    case "$1:${2-}" in
        status:*|check:*|link:*|log:*|latest:*|backup:list|user:list|user:show|node:list|reality:check) flag=-s ;;
        traffic:*) case ${2-} in reset|enable|disable) ;; *) flag=-s ;; esac ;;
    esac
    # 目录本身充当锁，避免可替换的锁文件。菜单等待输入时不持锁。
    exec 9<"$BASE"
    flock -n "$flag" 9 || die '有其他管理操作正在进行，请稍后再试。'
    safe_path "$BASE/.managed"
    if [[ ! -f $BASE/.managed ]]; then
        [[ -z $(find "$BASE" -mindepth 1 -print -quit) ]] ||
            die "已有未标记的目录 $BASE，拒绝使用或清理其中的文件。"
        printf 'xray-lite-v1\n' > "$BASE/.managed"
    fi
    [[ $(<"$BASE/.managed") == xray-lite-v1 ]] || die '无法确认管理目录归属。'
    WORK=$(mktemp -d "$BASE/.work.XXXXXXXX")
    NEXT=$WORK/new.json
    trap cleanup EXIT
    trap 'exit 130' INT TERM HUP
    if [[ -e $BASE/recovery ]]; then
        [[ $flag == -x ]] || die '有中断的事务。请用 xl install 恢复原状态。'
        warn '检测到上次中断，先恢复至修改前的状态。'
        rollback_transaction
        ok '原状态已恢复，请重新执行命令。'
        exit 0
    fi
    safe_path "$STATE"; safe_path "$OWNER"; safe_path "$PENDING"
    if [[ -f $STATE ]]; then private_file "$STATE"; cp -- "$STATE" "$NEXT"; fi
}
valid_port() { [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && (( 10#$1 <= 65535 )); }
valid_uuid() { [[ $1 =~ ^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$ ]]; }
valid_name() { [[ $1 =~ ^[[:alnum:]_.-]{1,40}$ && $1 != -* ]]; }
valid_domain() {
    local re='^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$'
    [[ ${#1} -le 253 && $1 =~ $re && $1 =~ [a-zA-Z] ]]
}
valid_ip() {
    local part ip=$1
    local -a fields
    if [[ $ip =~ ^[0-9A-Fa-f:]+$ && $ip == *:* ]]; then
        [[ $ip != *:::* && $ip != *::*::* && $ip != :[!:]* && $ip != *[!:]: ]] || return 1
        IFS=: read -ra fields <<< "${ip/::/:}"
        local n=0
        for part in "${fields[@]}"; do
            [[ -n $part ]] || continue
            (( ${#part} <= 4 )) || return 1
            ((++n))
        done
        [[ $ip == *::* && $n -lt 8 || $ip != *::* && $n == 8 ]]
        return
    fi
    [[ $1 =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
    for part in ${1//./ }; do [[ $part != 0?* ]] && (( 10#$part < 256 )) || return 1; done
}
valid_address() { valid_domain "$1" || valid_ip "$1"; }
valid_path() {
    local re="^/[a-zA-Z0-9._~!&'()*+,=:@/\$-]*$"
    [[ ${#1} -le 512 && $1 =~ $re && /$1/ != *'/../'* && /$1/ != *'/./'* ]]
}
# 所有 jq 变更作用于工作副本。凭据经文件描述符传递。
edit() {
    jq -e "$@" "$NEXT" > "$WORK/edit" 2>/dev/null || die '参数或配置结构无效，未提交。'
    mv -fT "$WORK/edit" "$NEXT"
}
pick_kind() {
    KIND=${1-}
    if [[ -z $KIND ]]; then
        choose '协议  1 Vision  2 XHTTP' 1 '^[12]$'
        if [[ $REPLY == 1 ]]; then KIND=vision; else KIND=xhttp; fi
    fi
    [[ $KIND == vision || $KIND == xhttp ]] || die '协议仅支持 vision 或 xhttp。'
}
