#!/usr/bin/env bash
node_list() {
    jq -r 'if .nodes==[] then "暂无节点。" else .nodes[]|
        "\(.kind) · \(.name) · \(if .enabled then "已启用" else "已停用" end)",
        "  Address \(.address)   Listen [::]:\(.port)   指纹 \(.fp)",
        "  Target \(.target)   Server Names \(.names|join(","))   SNI \(.sni)",
        (if .kind=="xhttp" then "  Path \(.path)   Mode \(.mode)" else empty end) end' "${1:-$STATE}"
}
existing_kind() {
    pick_kind "${1-}"
    jq -e --arg k "$KIND" 'any(.nodes[];.kind==$k)' "$NEXT" >/dev/null || die '未配置该协议。'
}
read_port() {
    local def=$1 mode=$2 exclude=${3-}
    while :; do
        ask '代理监听 TCP 端口' "$def"
        if ! valid_port "$REPLY"; then warn '端口范围为 1～65535。'; continue; fi
        if jq -e --argjson p "$REPLY" --arg k "$exclude" \
            '.stats.port==$p or any(.nodes[];.kind!=$k and .port==$p)' "$NEXT" >/dev/null; then
            warn '与已保留的入站或统计端口重复。'; continue
        fi
        if [[ $REPLY != "$def" || -z $exclude ]] && ! port_free "$REPLY"; then
            warn '端口已被占用，未停止任何服务。'
            [[ $mode == import ]] || continue
            warn '只准备待切换配置，正式切换前需要释放该端口。'
        fi
        PORT=$REPLY
        return
    done
}
public_ip() {
    local family=$1 url addr
    for url in https://api64.ipify.org https://icanhazip.com; do
        addr=$(curl -q "-$family" --proto '=https' -fsS --connect-timeout 3 --max-time 5 \
            --max-filesize 128 "$url" 2>/dev/null) || continue
        if valid_ip "$addr" && [[ $family == 4 && $addr == *.* || $family == 6 && $addr == *:* ]]; then
            printf '%s' "$addr"; return 0
        fi
    done
    return 1
}
read_address() {
    local def=${1-} a
    say 'Address 是客户端连接的域名或 IP，与伪装目标和 SNI 分开。'
    say '输入 auto4 或 auto6 会向 api64.ipify.org、必要时向 icanhazip.com 查询公网 IP。手填不会查询。'
    while :; do
        ask '节点连接地址' "$def"
        a=$REPLY
        case $a in
            auto4|auto6)
                if a=$(public_ip "${a: -1}"); then say "检测到 $a"; def=$a
                else warn '查询失败，请手填或尝试另一地址族。'; def=''; fi
                continue ;;
        esac
        if [[ $a == \[*:*\] ]]; then a=${a:1:-1}; fi
        if valid_address "$a"; then ADDRESS=$a; return; fi
        warn '请填写 IPv4、IPv6 或域名，不含协议和端口。'
    done
}
read_fp() {
    choose '客户端指纹 chrome / firefox / safari / ios / android / edge / 360 / qq / random / randomized' \
        "${1:-chrome}" '^(chrome|firefox|safari|ios|android|edge|360|qq|random|randomized)$'
    FP=$REPLY
}
read_xhttp() {
    local def=${1-}
    while :; do
        ask 'XHTTP Path（以 / 开头，原样填写）' "$def"
        if valid_path "$REPLY"; then XPATH_VALUE=$REPLY; break; fi
        warn '路径不能包含空格、查询串、片段、. 或 .. 路径段。'
    done
    choose 'XHTTP Mode auto / packet-up / stream-up / stream-one' "${2:-auto}" '^(auto|packet-up|stream-up|stream-one)$'
    XMODE=$REPLY
}
create_node() {
    local kind=$1 mode=$2 def=$3 previous=${4-} label
    local TARGET SERVER NAMES SNI PORT PRIV PUB SID FP=chrome XPATH_VALUE='' XMODE=''
    local host
    host=$(hostname -s 2>/dev/null || printf VPS)
    say "──── 添加 ${kind} 入站 ────"
    if [[ $mode == import ]]; then def=''; fi
    read_port "$def" "$mode"
    if [[ $mode == import ]]; then read_address "$previous"; else read_address "${previous:-auto4}"; fi
    read_target "$mode"
    ask '节点名称' "$host-$kind"
    label=$REPLY
    if [[ $mode != quick ]]; then read_fp; fi
    read_pair "$mode"; read_sid "$mode"
    if [[ $kind == xhttp ]]; then
        if [[ $mode != import ]]; then XPATH_VALUE="/$(openssl rand -hex 8)"; fi
        XMODE=auto
        if [[ $mode != quick ]]; then read_xhttp "$XPATH_VALUE"; fi
    fi
    edit --arg k "$kind" --arg address "$ADDRESS" --argjson port "$PORT" --arg title "$label" \
        --arg target "$TARGET" --arg names "$NAMES" --arg sni "$SNI" --arg fp "$FP" \
        --arg path "$XPATH_VALUE" --arg mode "$XMODE" --rawfile pri <(printf %s "$PRIV") \
        --rawfile pub <(printf %s "$PUB") --rawfile sid <(printf %s "$SID") \
        '.nodes += [{kind:$k,enabled:true,name:$title,address:$address,port:$port,target:$target,
         names:($names|split(",")),sni:$sni,fp:$fp,private:$pri,public:$pub,sid:$sid,
         path:(if $k=="xhttp" then $path else null end),mode:(if $k=="xhttp" then $mode else null end)}]'
    ok "已准备 $kind 的独立密钥、Short ID 和入站参数。"
}
node_edit() {
    local existing action=${1-} p a n t names sni fp path mode
    existing=$(jq -r --arg k "$KIND" '.nodes[]|select(.kind==$k)|[.port,.address,.name,.target,(.names|join(",")),.sni,.fp,(.path//"-"),(.mode//"-")]|@tsv' "$NEXT")
    IFS=$'\t' read -r p a n t names sni fp path mode <<< "$existing"
    if [[ -z $action ]]; then
        choose '修改 1 名称  2 连接地址  3 端口  4 目标 / SNI  5 指纹  6 XHTTP 参数  0 返回' 1 '^[0-6]$'
        action=$REPLY
    fi
    case $action in
        0) cancel ;;
        1|name) ask '节点名称' "$n"; n=$REPLY ;;
        2|address) warn '请同步更新客户端连接地址。'; read_address "$a"; a=$ADDRESS ;;
        3|port) warn '改端口会使原链接失效，请自行检查 UFW 或中转白名单。'; read_port "$p" advanced "$KIND"; p=$PORT ;;
        4|target|sni)
            warn '如移除原 SNI，原客户端将无法连接。'
            read_target advanced "$t" "$names" "$sni"
            t=$TARGET; names=$NAMES; sni=$SNI ;;
        5|fp) read_fp "$fp"; fp=$FP ;;
        6|xhttp|path|mode)
            [[ $KIND == xhttp ]] || die '请先选择 XHTTP。'
            warn 'Path / Mode 改变后客户端也需同步修改。'
            read_xhttp "$path" "$mode"; path=$XPATH_VALUE; mode=$XMODE ;;
        *) die '没有此编辑项。' ;;
    esac
    edit --arg k "$KIND" --arg n "$n" --arg a "$a" --arg t "$t" --arg names "$names" \
        --arg s "$sni" --arg fp "$fp" --argjson p "$p" --arg path "$path" --arg mode "$mode" \
        '(.nodes[]|select(.kind==$k))|=(.name=$n|.port=$p|.address=$a|.target=$t|.names=($names|split(","))|
        .sni=$s|.fp=$fp|if $k=="xhttp" then .path=$path|.mode=$mode else . end)'
}
node_command() {
    local cmd=${1:-list} def=443 mode
    case $cmd in
        list) node_list "$STATE"; return ;;
        add)
            pick_kind "${2-}"
            if jq -e --arg k "$KIND" 'any(.nodes[];.kind==$k)' "$NEXT" >/dev/null; then die '该协议已有入站。'; fi
            if jq -e 'any(.nodes[];.port==443)' "$NEXT" >/dev/null; then def=8443; fi
            choose '添加方式 1 快速  2 高级' 1 '^[12]$'
            if [[ $REPLY == 1 ]]; then mode=quick; else mode=advanced; fi
            create_node "$KIND" "$mode" "$def"
            warn '新入站继承每位用户已有的协议授权。' ;;
        edit|remove|enable|disable)
            existing_kind "${2-}"
            case $cmd in
                edit) node_edit "${3-}" ;;
                remove) confirm '该协议的密钥和链接将失效，删除节点？'
                    edit --arg k "$KIND" '.nodes|=map(select(.kind!=$k))' ;;
                enable|disable)
                    if [[ $cmd == disable ]]; then warn '该协议将暂停，用户凭据保留。'; fi
                    edit --arg k "$KIND" --arg action "$cmd" '(.nodes[]|select(.kind==$k).enabled)=($action=="enable")' ;;
            esac ;;
        *) die '无效的节点命令。' ;;
    esac
    commit_changes
    if [[ $cmd == add || $cmd == enable ]]; then firewall_note; fi
}
