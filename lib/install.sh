#!/usr/bin/env bash
check_platform() {
    [[ $(uname -s) == Linux && -d /run/systemd/system && -r /etc/os-release ]] || die '需要运行 systemd 的 Debian 或 Ubuntu。'
    # shellcheck disable=SC1091
    source /etc/os-release
    case $ID:$VERSION_ID in
        debian:12|debian:13|ubuntu:22.04|ubuntu:24.04) ;;
        *) die '支持 Debian 12/13、Ubuntu 22.04/24.04。' ;;
    esac
    case $(uname -m) in
        x86_64|amd64) ARCH=64 ;;
        aarch64|arm64) ARCH=arm64-v8a ;;
        *) die '仅支持 amd64 和 arm64。' ;;
    esac
    say "系统 $PRETTY_NAME · $(uname -m)"
}
need_commands() {
    local cmd
    for cmd in jq curl openssl flock ss systemctl journalctl systemd-sysusers unzip; do
        command -v "$cmd" >/dev/null || die "缺少 $cmd，请用 xl install 修复依赖。"
    done
}
dependencies() {
    local pair
    local -a missing=()
    for pair in jq:jq curl:curl openssl:openssl ss:iproute2 flock:util-linux unzip:unzip; do
        command -v "${pair%:*}" >/dev/null || missing+=("${pair#*:}")
    done
    [[ -s /etc/ssl/certs/ca-certificates.crt ]] || missing+=(ca-certificates)
    if (( ${#missing[@]} )); then
        say "安装缺失的依赖：${missing[*]}"
        apt-get update
        DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l apt-get install -y --no-install-recommends --no-upgrade "${missing[@]}"
    fi
    need_commands
}
panel_warning() {
    if [[ -e /etc/x-ui || -e /usr/local/x-ui || -e /etc/3x-ui ]] ||
        systemctl is-active --quiet x-ui.service || systemctl is-active --quiet 3x-ui.service; then
        warn '检测到 x-ui / 3x-ui，可能存在端口冲突。不会操作面板、数据库或其服务。'
    fi
}
preflight() {
    local path
    panel_warning
    check_manager_paths
    for path in "$BIN" "$UNIT" "$UNIT.d" /etc/systemd/system/xray@.service "$CONF_DIR" /etc/xray; do
        safe_path "$path"
        [[ ! -e $path ]] || die "发现已有服务、程序或配置 $path，不会接管或覆盖。"
    done
    if command -v xray >/dev/null || [[ $(systemctl show xray.service -p LoadState --value) != not-found ]]; then
        die '发现非本项目的 Xray 程序或服务，请先人工隔离。'
    fi
    if getent passwd xray >/dev/null || getent group xray >/dev/null; then
        [[ -f $BASE/account && $(id -u xray) == "$(<"$BASE/account")" && $(id -gn xray) == xray ]] ||
            die '已有 xray 系统用户或组，无法确认归属。'
    fi
}
verify_exclusive_dir() {
    [[ -z $(find "$CONF_DIR" -mindepth 1 ! -path "$CONF" -print -quit) ]] || die '配置目录内有其他文件，拒绝让官方安装器修改其权限。'
}
firewall_note() {
    local ports
    ports=$(jq -r '[.nodes[]|select(.enabled)|.port|tostring]|join("、")' "$STATE")
    if [[ -n $ports ]]; then say "请自行核对 TCP 入站 $ports 的 UFW / 安全组 / Realm 来源白名单。未修改防火墙。"; fi
}
configure_stats() {
    local mode=$1 p=10085 enabled=true candidate
    if [[ $mode != quick ]]; then
        choose '原生流量统计 1 开启  2 关闭' 1 '^[12]$'
        if [[ $REPLY == 2 ]]; then enabled=false; fi
    fi
    while ! port_free "$p" || jq -e --argjson p "$p" 'any(.nodes[];.port==$p)' "$NEXT" >/dev/null; do
        ((++p)); (( p<65536 )) || die '找不到空闲的本地统计端口。'
    done
    if [[ $mode != quick && $enabled == true ]]; then
        while :; do
            ask '本机 Stats API 端口（仅 127.0.0.1）' "$p"
            candidate=$REPLY
            if valid_port "$candidate" && port_free "$candidate" &&
               ! jq -e --argjson p "$candidate" 'any(.nodes[];.port==$p)' "$NEXT" >/dev/null; then
                p=$candidate; break
            fi
            warn '统计端口无效、已被占用或与代理端口重复。'
        done
    fi
    edit --argjson p "$p" --argjson enabled "$enabled" '.stats={enabled:$enabled,port:$p}'
}
collect_setup() {
    local mode=$1 proto
    printf '%s\n' '{"schema":1,"nodes":[],"users":[],"stats":{"enabled":true,"port":0}}' > "$NEXT"
    choose '协议 1 TCP + REALITY + Vision  2 XHTTP + REALITY  3 同时安装' 1 '^[123]$'
    proto=$REPLY
    ADDRESS=''
    case $proto in
        1) create_node vision "$mode" 443 ;;
        2) create_node xhttp "$mode" 443 ;;
        3) create_node vision "$mode" 443; create_node xhttp "$mode" 8443 "$ADDRESS" ;;
    esac
    add_user "$mode"
    if [[ $mode == import ]]; then
        while :; do
            choose '继续导入原有用户？ 1 是  2 否' 2 '^[12]$'
            [[ $REPLY == 1 ]] || break
            add_user import
        done
    fi
    configure_stats "$mode"
    prepare_config
    ok '官方核心校验通过。'
}
fresh_deploy() {
    prepare_config
    preflight
    port_check "$WORK/config.json"
    if [[ ! -x /usr/local/bin/xl ]]; then publish_manager "$ROOT"; fi
    begin_transaction fresh
    install -d -m 750 -o root -g root "$CONF_DIR"
    atomic "$ROOT/lib/xray.service" "$UNIT" 644
    systemctl daemon-reload
    install_official
    atomic "$WORK/config.json" "$CONF" 640 xray
    atomic "$NEXT" "$STATE"
    write_owner
    systemctl enable xray.service
    restart_verify || die '首次启动未通过检查。'
    finish_transaction
    ok '安装成功。使用 xl 管理，xl link 查看已授权的节点。'
    firewall_note
}
apply_pending() {
    local tag
    [[ ! -e $OWNER && -f $PENDING ]] || die '没有可切换的迁移计划，或已有受管安装。'
    private_file "$PENDING"; private_file "$BASE/pending-version"
    cp "$PENDING" "$NEXT"
    validate_state "$NEXT"
    node_list "$NEXT"
    preflight
    tag=$(<"$BASE/pending-version")
    jq -f "$ROOT/lib/render.jq" "$NEXT" > "$WORK/config.json"
    port_check "$WORK/config.json"
    check_targets "$NEXT"
    confirm '已确认原有服务和入站端口处理妥当，正式切换？'
    fetch_core "$tag"
    fresh_deploy
    rm -f -- "$PENDING" "$BASE/pending-version"
}
install_flow() {
    local spec=latest mode=''
    while (( $# )); do
        case $1 in
            --version) spec=${2:?需要版本号}; shift ;;
            --quick) mode=quick ;;
            --advanced) mode=advanced ;;
            --import) mode=import ;;
            *) die '安装参数可用 --version v版本、--quick、--advanced 或 --import。' ;;
        esac
        shift
    done
    if [[ -f $OWNER ]]; then
        require_install
        if [[ ! -x /usr/local/bin/xl || ! -x /usr/local/bin/xray-lite ]]; then publish_manager "$ROOT"; fi
        check_install
        ok '已安装，未重建配置或重启。追加协议请用 xl node add，更新核心请用 xl update。'
        return
    fi
    if [[ -f $PENDING ]]; then
        if [[ $mode == import ]]; then confirm '覆盖原待切换计划？'
        else die '已存在待切换方案。请用 xl apply，或 xl install --import 重新准备。'; fi
    fi
    if [[ -z $mode && ! -f $STATE ]]; then
        choose '安装方式 1 快速（推荐）  2 高级自定义  3 从 3x-ui 手动迁移  0 返回' 1 '^[0-3]$'
        case $REPLY in 1) mode=quick ;; 2) mode=advanced ;; 3) mode=import ;; 0) cancel ;; esac
    fi
    if [[ $mode == import ]]; then
        panel_warning
        if [[ -e $UNIT || -e $BIN || -e $CONF_DIR ]]; then warn '发现已有 Xray，允许离线准备配置，正式切换前须解决归属冲突。'; fi
    else
        preflight
    fi
    fetch_core "$spec"
    if [[ -f $STATE ]]; then
        confirm '检测到已保留的数据，按原配置重新安装？'
        fresh_deploy
        return
    fi
    collect_setup "$mode"
    if [[ $mode == import ]]; then
        node_list "$NEXT"
        say "用户数 $(jq '.users|length' "$NEXT")。格式、密钥对应及核心测试已通过。"
        jq -r '.users[] | "  \(.name) · "+([.access|to_entries[]|select(.value)|.key]|join(" / "))' "$NEXT" >&2
        warn '请核对原 Address、端口、UUID、密钥、Short ID、SNI、传输模式和路径。未读取旧数据库，无法自动比对。'
        warn '当前未切换，不会停止原服务。正式切换前将重新检查全部端口和目标。'
        check_manager_paths
        if [[ ! -x /usr/local/bin/xl ]]; then publish_manager "$ROOT"; fi
        printf '%s\n' "$TAG" > "$WORK/tag"
        atomic "$WORK/tag" "$BASE/pending-version"
        atomic "$NEXT" "$PENDING"
        ok '已保存待切换方案。准备就绪后运行 xl apply。'
        return
    fi
    fresh_deploy
}
remove_manager() {
    local f d
    check_manager_paths
    for f in /usr/local/bin/xl /usr/local/bin/xray-lite; do
        if [[ -L $f ]]; then rm -- "$f"; fi
    done
    [[ -d $STORE ]] || return 0
    if [[ -L $STORE/current ]]; then rm -- "$STORE/current"; fi
    for d in "$STORE"/release.????????; do
        [[ -d $d && ! -L $d ]] || continue
        safe_path "$d/lib"
        for f in "${manager_files[@]}"; do rm -f -- "$d/$f"; done
        rmdir "$d/lib" "$d" 2>/dev/null || :
    done
    rm -f -- "$STORE/.xl"
    rmdir "$STORE" 2>/dev/null || warn '管理目录有其他内容，已保留。'
}
uninstall() {
    local mode=${1-} f uid
    if [[ -z $mode ]]; then
        choose '1 仅删除管理命令  2 再删除核心，保留数据  3 同时清除配置和备份  0 返回' 0 '^[0-3]$'
        mode=$REPLY
    fi
    [[ $mode =~ ^[123]$ ]] || cancel
    check_manager_paths
    if [[ $mode != 1 && -f $OWNER ]]; then require_install; verify_exclusive_dir; restart_notice; fi
    confirm "确认执行卸载选项 $mode？"
    if [[ $mode == 3 ]]; then
        warn '所有受管用户、密钥、待迁移配置与备份将永久删除。'
        ask '再次确认请输入 DELETE'
        [[ $REPLY == DELETE ]] || cancel
    fi
    if [[ $mode != 1 && -f $OWNER ]]; then
        systemctl disable --now xray.service
        if is_active; then die '服务仍在运行，终止删除。'; fi
        rm -- "$BIN" "$UNIT" "$CONF" "$OWNER"
        rmdir "$CONF_DIR" 2>/dev/null || :
        systemctl daemon-reload
    fi
    if [[ $mode == 3 ]]; then
        safe_path "$BACKUPS"
        for f in "$BACKUPS"/xl-*.json; do
            if [[ ${f##*/} =~ ^xl-[0-9]{8}T[0-9]{6}Z-[a-f0-9]{8}\.json$ ]] && [[ -f $f && ! -L $f ]]; then rm -- "$f"; fi
        done
        rmdir "$BACKUPS" 2>/dev/null || :
        rm -f -- "$STATE" "$PENDING" "$BASE/pending-version" "$BASE/previous"
        if [[ -f $BASE/account ]]; then
            uid=$(<"$BASE/account")
            if [[ $(id -u xray 2>/dev/null) == "$uid" && $uid != 0 && $(id -gn xray) == xray &&
                $(getent passwd xray | cut -d: -f6,7) == /var/empty:*/nologin ]]; then
                userdel xray || warn '系统服务账户仍被使用，已保留。'
            fi
            rm -f -- "$BASE/account"
        fi
        PURGE_EMPTY=1
    fi
    remove_manager
    ok '卸载操作已完成，防火墙和系统依赖未改变。'
}
