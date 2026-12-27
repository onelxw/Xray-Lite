#!/usr/bin/env bash
share_command() {
    local user='' kind='' qr=0 rows name proto url
    while (( $# )); do
        case $1 in
            --protocol) shift; pick_kind "${1-}"; kind=$KIND ;;
            --qr) qr=1 ;;
            *) [[ -z $user ]] || die '只允许指定一名用户。'
               select_user "$1"; user=$USER_NAME ;;
        esac
        shift
    done
    if (( qr )) && ! command -v qrencode >/dev/null; then warn '未安装 qrencode，本次只显示链接。'; qr=0; fi
    rows=$(jq -r --arg kind "$kind" --arg user "$user" -f "$ROOT/lib/share.jq" "$STATE")
    [[ -n $rows ]] || die '没有已启用且获得授权的节点。'
    warn '以下链接包含登录凭据，请勿公开、录屏或重定向到普通日志。'
    while IFS=$'\t' read -r name proto url; do
        say "$name · $proto"
        printf '%s\n' "$url"
        if (( qr )); then printf %s "$url" | qrencode -t ANSIUTF8; fi
    done <<< "$rows"
}
