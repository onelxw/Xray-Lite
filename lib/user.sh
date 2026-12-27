#!/usr/bin/env bash
read_uuid() {
    local mode=$1 title=${2:-UUID}
    while :; do
        REPLY=''
        if [[ $mode == import ]]; then secret "$title（原值必填，隐藏输入）"
        elif [[ $mode != quick ]]; then secret "$title（回车由官方核心生成，隐藏输入）"; fi
        if [[ -z $REPLY && $mode != import ]]; then
            REPLY=$("$XRAY" uuid) || die '生成 UUID 失败。'
            valid_uuid "$REPLY" || die '核心返回了无效 UUID。'
        fi
        if valid_uuid "$REPLY"; then UUID=${REPLY,,}; return; fi
        warn '需要标准的带连字符 UUID。'
    done
}
add_user() {
    local mode=$1 name=${2-} id UUID second='' vision=true xhttp=true
    if [[ -z $name ]]; then
        local def=''
        if [[ $(jq '.users|length' "$NEXT") == 0 ]]; then def=myself; fi
        while :; do
            ask '用户显示名（字母、中文、数字及 _ . -）' "$def"
            if valid_name "$REPLY" && ! jq -e --arg n "$REPLY" 'any(.users[];.name==$n)' "$NEXT" >/dev/null; then
                name=$REPLY; break
            fi
            warn '用户名重复或格式不正确。'
        done
    fi
    valid_name "$name" || die '用户名无效。'
    id=$(openssl rand -hex 8)
    if [[ $mode == import ]]; then
        if [[ $(jq '.nodes|length' "$NEXT") == 2 ]]; then
            choose '此用户原有授权 1 两种共用 UUID  2 两种独立 UUID  3 仅 Vision  4 仅 XHTTP' 1 '^[1-4]$'
            case $REPLY in
                2) read_uuid import 'XHTTP UUID'; second=$UUID ;;
                3) xhttp=false ;;
                4) vision=false ;;
            esac
        fi
    fi
    if [[ -n $second ]]; then read_uuid import 'Vision UUID'; else read_uuid "$mode"; fi
    edit --arg name "$name" --arg id "$id" --rawfile uuid <(printf %s "$UUID") \
        --rawfile second <(printf %s "$second") --argjson v "$vision" --argjson x "$xhttp" \
        '.users+=[{id:$id,name:$name,enabled:true,uuid:$uuid,access:{vision:$v,xhttp:$x},
         override:{vision:null,xhttp:(if $second=="" then null else $second end)}}]'
    ok "已准备用户 $name。"
}
select_user() {
    USER_NAME=${1-}
    if [[ -z $USER_NAME ]]; then
        list_users
        ask '用户名'
        USER_NAME=$REPLY
    fi
    if ! valid_name "$USER_NAME" || ! jq -e --arg n "$USER_NAME" 'any(.users[];.name==$n)' "$STATE" >/dev/null; then
        die '找不到该用户。'
    fi
}
list_users() {
    jq -r --arg n "${1-}" '
        def switch: if . then "开" else "关" end;
        if .users==[] then "暂无用户。" else .users[]|select($n=="" or .name==$n)|
          "\(.name) · 用户 \( .enabled|switch ) · Vision \(.access.vision|switch) · XHTTP \(.access.xhttp|switch)",
          (if $n!="" then "  内部标识 \(.id) · 独立 UUID 协议 \([.override|to_entries[]|select(.value!=null)|.key]|join(",")|if .=="" then "无" else . end)" else empty end)
        end' "$STATE"
}
user_edit() {
    local action=${1-} scope=${2-} UUID
    if [[ -z $action ]]; then
        choose '修改 1 改名  2 共享 UUID  3 独立 UUID  4 恢复共享  5 协议授权  0 返回' 1 '^[0-5]$'
        action=$REPLY
    fi
    case $action in
        0) cancel ;;
        1|name)
            ask '新名称' "$USER_NAME"
            valid_name "$REPLY" || die '用户名无效。'
            edit --arg n "$USER_NAME" --arg new "$REPLY" '(.users[]|select(.name==$n).name)=$new' ;;
        2|uuid|3|separate|4|shared)
            case $action in
                2|uuid) scope=uuid ;;
                *) pick_kind "$scope"; scope=$KIND ;;
            esac
            confirm '变更认证会使相应旧链接失效，继续？'
            if [[ $action == 4 || $action == shared ]]; then
                edit --arg n "$USER_NAME" --arg k "$scope" '(.users[]|select(.name==$n).override[$k])=null'
            else
                read_uuid advanced
                edit --arg n "$USER_NAME" --arg k "$scope" --rawfile u <(printf %s "$UUID") \
                    '(.users[]|select(.name==$n))|=if $k=="uuid" then .uuid=$u else .override[$k]=$u end'
            fi ;;
        5|access)
            pick_kind "$scope"
            choose '授权 1 启用  2 禁用（该用户此协议将中断）' 1 '^[12]$'
            edit --arg n "$USER_NAME" --arg k "$KIND" --arg on "$REPLY" '(.users[]|select(.name==$n).access[$k])=($on=="1")' ;;
        *) die '无效的用户编辑项。' ;;
    esac
}
user_command() {
    local cmd=${1:-list}
    case $cmd in
        list) list_users; return ;;
        add) add_user advanced "${2-}" ;;
        show|edit|remove|enable|disable)
            select_user "${2-}"
            case $cmd in
                show) list_users "$USER_NAME"; return ;;
                remove)
                    confirm '该用户的全部节点将失效，确认删除？'
                    edit --arg n "$USER_NAME" '.users|=map(select(.name!=$n))' ;;
                edit) user_edit "${3-}" "${4-}" ;;
                enable|disable)
                    if [[ $cmd == disable ]]; then warn '暂停该用户，原 UUID 保留。'; fi
                    edit --arg n "$USER_NAME" --arg a "$cmd" '(.users[]|select(.name==$n).enabled)=($a=="enable")' ;;
            esac ;;
        *) die '无效的用户命令。' ;;
    esac
    commit_changes
}
