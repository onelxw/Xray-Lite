#!/usr/bin/env bash
is_active() { systemctl is-active --quiet xray.service; }
main_pid() { systemctl show xray.service -p MainPID --value; }
port_free() {
    local lines
    valid_port "$1" || return 1
    lines=$(ss -Hltn "sport = :$1") || die '无法读取 TCP 监听列表。'
    [[ -z $lines ]]
}
listening() {
    local pid=$1 port=$2 role=$3 lines addr
    [[ $pid =~ ^[1-9][0-9]*$ ]] || return 1
    lines=$(ss -Hltnp "sport = :$port") || return 1
    [[ -n $lines ]] || return 1
    while read -r _ _ _ addr _; do
        if [[ $role == api && $addr != "127.0.0.1:$port" ]]; then return 1; fi
    done <<< "$lines"
    [[ $lines == *"pid=$pid,"* ]]
}
ports() {
    jq -r '(.inbounds[]|[.port,"node"]|@tsv),
        (if .api then [(.api.listen|split(":")[1]),"api"]|@tsv else empty end)' "$1"
}
port_check() {
    local config=$1 pid=0 list port role
    if [[ -f $OWNER ]] && is_active; then pid=$(main_pid); fi
    list=$(ports "$config")
    [[ -n $list ]] || return 0
    while read -r port role; do
        if ! port_free "$port" && ! listening "$pid" "$port" "$role"; then
            die "TCP 端口 $port 被占用。请先自行处理冲突，未停止其他服务。"
        fi
    done <<< "$list"
}
healthy() {
    local pid list port role
    is_active || return 1
    pid=$(main_pid) || return 1
    [[ $pid =~ ^[1-9][0-9]*$ && $(readlink "/proc/$pid/exe") == "$BIN" ]] || return 1
    list=$(ports "$CONF") || return 1
    if [[ -n $list ]]; then
        while read -r port role; do
            listening "$pid" "$port" "$role" || return 1
            if [[ $role == api ]]; then
                "$BIN" api statsquery --server="127.0.0.1:$port" -timeout 2 >/dev/null 2>&1 || return 1
            fi
        done <<< "$list"
    fi
    is_active && [[ $(main_pid) == "$pid" ]]
}
wait_service() {
    local i
    for i in {1..16}; do
        sleep 0.3
        if healthy; then return 0; fi
    done
    warn 'Xray 状态、监听端口或本地统计接口异常，请检查 xl log。'
    return 1
}
restart_verify() {
    systemctl reset-failed xray.service >/dev/null 2>&1 || :
    systemctl restart xray.service && wait_service
}
service_command() {
    case $1 in
        stop) restart_notice; systemctl stop xray.service; ! is_active || die '停止失败。' ;;
        restart) test_config "$CONF"; port_check "$CONF"; restart_notice; restart_verify || die '重启失败。' ;;
        start) test_config "$CONF"; port_check "$CONF"; systemctl start xray.service; wait_service || die '启动失败。' ;;
        autostart)
            case ${2-} in
                enable|disable) systemctl "$2" xray.service ;;
                *) die '请使用 xl autostart enable 或 disable。' ;;
            esac ;;
    esac
    ok '服务操作完成。'
}
uptime_text() {
    local since now seconds
    since=$(systemctl show xray.service -p ActiveEnterTimestampMonotonic --value) || return 1
    read -r now _ </proc/uptime
    [[ $since =~ ^[1-9][0-9]*$ ]] || { printf '—'; return; }
    seconds=$(( ${now%.*} - since/1000000 ))
    printf '%d天 %02d小时 %02d分 %02d秒' "$((seconds/86400))" "$((seconds%86400/3600))" "$((seconds%3600/60))" "$((seconds%60))"
}
show_version() {
    printf 'Xray-Lite %s\n' "$XL_VERSION"
    if [[ -x $BIN && ! -L $BIN ]]; then "$BIN" version | awk 'NR==1'; else printf '未安装官方核心\n'; fi
}
dashboard() {
    local boot=关闭 run=已停止 mem='—' up='—' bytes
    say '================= Xray-Lite ================='
    if [[ ! -f $OWNER || ! -f $STATE || ! -f $BASE/.managed || -L $BASE ]]; then
        say "脚本 $XL_VERSION · 未安装或已保留配置"
        if [[ -e $PENDING ]]; then warn '有待切换方案，执行 xl apply。'; fi
        return 0
    fi
    private_file "$STATE"
    show_version
    if is_active; then
        run=运行中
        up=$(uptime_text)
        bytes=$(systemctl show xray.service -p MemoryCurrent --value)
        if [[ $bytes =~ ^[0-9]+$ ]]; then mem=$(awk -v n="$bytes" 'BEGIN{printf "%.2f MiB",n/1048576}'); fi
    fi
    if systemctl is-enabled --quiet xray.service; then boot=开启; fi
    if [[ $run == 运行中 ]]; then ok "$run · 自启 $boot · 内存 $mem · $up"
    elif systemctl is-failed --quiet xray.service; then warn "启动失败 · 自启 $boot"
    else warn "$run · 自启 $boot"; fi
    jq -r '"原生统计 "+(if .stats.enabled then "开启" else "关闭" end)+" · 用户 "+(.users|length|tostring),
      (.nodes[] | (if .enabled then "[√] " else "[ ] " end)+
      (if .kind=="vision" then "VLESS + TCP + REALITY + Vision" else "VLESS + XHTTP + REALITY" end)+" · "+.name)' "$STATE"
}
