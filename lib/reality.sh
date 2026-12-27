#!/usr/bin/env bash
# 用 OpenSSL 的 X25519 PKCS#8 接口，避免 xray x25519 -i 将私钥放入 argv。
b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
derive_public() {
    local key=$1 result
    [[ $key =~ ^[A-Za-z0-9_-]{43}$ ]] || return 1
    result=$(
        {
            printf '\x30\x2e\x02\x01\x00\x30\x05\x06\x03\x2b\x65\x6e\x04\x22\x04\x20'
            printf '%s=' "$key" | tr '_-' '/+' | openssl base64 -d -A
        } | openssl pkey -inform DER -pubout -outform DER 2>/dev/null | tail -c 32 | b64url
    ) || return 1
    [[ $result =~ ^[A-Za-z0-9_-]{43}$ ]] || return 1
    printf '%s' "$result"
}
new_pair() {
    local out field value
    PRIV='' PUB=''
    out=$("$XRAY" x25519 2>/dev/null) || die '核心生成密钥失败。'
    while IFS=: read -r field value; do
        case ${field,,} in
            privatekey|'private key') PRIV=${value//[[:space:]]/} ;;
            password|'password (publickey)'|publickey|'public key') PUB=${value//[[:space:]]/} ;;
        esac
    done <<< "$out"
    [[ -n $PUB && $(derive_public "$PRIV") == "$PUB" ]] || die '核心密钥输出无法识别或校验失败。'
}
read_pair() {
    local mode=$1
    if [[ $mode == quick ]]; then new_pair; return; fi
    while :; do
        if [[ $mode == import ]]; then secret '原 REALITY 私钥（必填，隐藏输入）'
        else secret 'REALITY 私钥（回车自动生成，隐藏输入）'; fi
        if [[ -z $REPLY && $mode != import ]]; then new_pair; return; fi
        PRIV=$REPLY
        if PUB=$(derive_public "$PRIV"); then return; fi
        warn '需要 32 字节的 X25519 私钥，使用无填充 Base64URL。'
    done
}
read_sid() {
    local mode=$1
    if [[ $mode == quick ]]; then SID=$(openssl rand -hex 8); return; fi
    while :; do
        if [[ $mode == import ]]; then secret '原 Short ID（隐藏输入，原值为空请输入 EMPTY）'
        else secret 'Short ID（隐藏输入，回车随机生成）'; fi
        if [[ $mode == import && $REPLY == EMPTY ]]; then SID=''; return; fi
        if [[ $mode != import && -z $REPLY ]]; then SID=$(openssl rand -hex 8); return; fi
        if [[ $REPLY =~ ^([a-fA-F0-9]{2}){1,8}$ ]]; then SID=$REPLY; return; fi
        warn 'Short ID 应为 2～16 位偶数长度十六进制字符。'
    done
}
normalize_target() {
    local host=${1%:*} port=443
    if [[ $1 == *:* ]]; then port=${1##*:}; fi
    valid_domain "$host" && valid_port "$port" || return 1
    TARGET=$host:$port
    SERVER=$host
}
# 只验证用户选择的目标和指定的 SNI。无扫描、无证书下载。
probe_target() {
    local target=$1 sni=$2 output
    valid_domain "$sni" || return 1
    if ! output=$(timeout 12 openssl s_client -connect "$target" -servername "$sni" \
        -tls1_3 -alpn h2 -verify_hostname "$sni" -verify_return_error </dev/null 2>&1); then
        warn "无法验证 $target 的 TLS 1.3、证书链或 SNI $sni，请检查 DNS、连通性、时间和证书。"
        return 1
    fi
    if [[ $output != *'ALPN protocol: h2'* || $output != *'Verify return code: 0 (ok)'* ]]; then
        warn "$target 未通过 h2 或证书匹配检查（$sni）。"
        return 1
    fi
    ok "TLS 1.3、h2、证书与 SNI 验证通过：$sni"
}
read_target() {
    local mode=$1 prev=${2-} original_names=${3-} original_sni=${4-} name def
    local -a domains
    def=${prev:-www.cloudflare.com:443}
    [[ $mode != import ]] || def=$prev
    while :; do
        say 'REALITY 目标需支持 TLS 1.3 和 h2，请选择非跳转站点。可填域名[:端口] 或 1 www.cloudflare.com / 2 www.wikipedia.org。'
        ask '目标（将直接发起 TLS 检查）' "$def"
        case $REPLY in 1) REPLY=www.cloudflare.com ;; 2) REPLY=www.wikipedia.org ;; esac
        if ! normalize_target "$REPLY"; then warn '目标必须是域名和有效端口。'; continue; fi
        NAMES=$SERVER; SNI=$SERVER
        if [[ $mode != quick ]]; then
            ask '允许的 Server Names（用英文逗号分隔）' "${original_names:-$SERVER}"
            NAMES=$REPLY
            if [[ $NAMES == ,* || $NAMES == *, || $NAMES == *,,* ]]; then warn '域名列表无效。'; continue; fi
            ask '客户端 SNI' "${original_sni:-${NAMES%%,*}}"
            SNI=$REPLY
            if [[ ,$NAMES, != *",$SNI,"* ]] || ! valid_domain "$SNI"; then warn 'SNI 必须是允许列表中的一个域名。'; continue; fi
        fi
        IFS=, read -ra domains <<< "$NAMES"
        for name in "${domains[@]}"; do
            valid_domain "$name" || { warn '域名格式错误。'; continue 2; }
            if ! probe_target "$TARGET" "$name"; then
                if [[ $mode == import ]]; then
                    warn '仅可保存待切换方案，切换前必须重新通过检查。'
                    confirm '继续准备此方案？'
                    continue
                fi
                continue 2
            fi
        done
        return 0
    done
}
check_targets() {
    local file=$1 kind=${2-} rows target sni
    rows=$(jq -r --arg k "$kind" '.nodes[]|select($k=="" or .kind==$k)|.target as $t|.names[]|[$t,.]|@tsv' "$file")
    [[ -n $rows ]] || die '没有可检查的节点。'
    while IFS=$'\t' read -r target sni; do
        probe_target "$target" "$sni" || die '目标检查未通过。'
    done <<< "$rows"
}
reality_command() {
    local cmd=${1:-check}
    if [[ $cmd == check ]]; then check_targets "$STATE" "${2-}"; return; fi
    existing_kind "${2-}"
    case $cmd in
        rotate-key)
            confirm '更换密钥会使该协议全部旧链接失效，继续？'
            new_pair
            edit --arg k "$KIND" --rawfile priv <(printf %s "$PRIV") --rawfile pub <(printf %s "$PUB") \
                '(.nodes[]|select(.kind==$k)) |= (.private=$priv|.public=$pub)' ;;
        rotate-sid)
            confirm '更换 Short ID 会使该协议全部旧链接失效，继续？'
            SID=$(openssl rand -hex 8)
            edit --arg k "$KIND" --rawfile sid <(printf %s "$SID") '(.nodes[]|select(.kind==$k).sid)=$sid' ;;
        *) die '请使用 check、rotate-key 或 rotate-sid。' ;;
    esac
    commit_changes
}
