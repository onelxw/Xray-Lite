#!/usr/bin/env bash
make_backup() {
    local dst
    private_dir "$BACKUPS"; private_file "$STATE"
    dst="$BACKUPS/xl-$(date -u +%Y%m%dT%H%M%SZ)-$(openssl rand -hex 4).json"
    atomic "$STATE" "$dst"
    say "已备份至 $dst"
}
backups() {
    local f
    case ${1-} in
        list)
            private_dir "$BACKUPS"
            for f in "$BACKUPS"/xl-*.json; do
                if [[ -f $f && ! -L $f ]]; then printf '%s\n' "${f##*/}"; fi
            done ;;
        '') [[ -f $STATE ]] || die '暂无可备份的数据。'
            validate_state "$STATE"; make_backup ;;
        *) die '使用 xl backup 或 xl backup list。' ;;
    esac
}
restore_backup() {
    local src=${1-} n=0 file
    local -a choices=()
    if [[ -z $src ]]; then
        while read -r file; do
            choices+=("$file"); ((++n)); say " $n. $file"
        done < <(backups list)
        (( n>0 )) || die '暂无备份。可指定 root:0600 文件的绝对路径。'
        ask '输入备份序号（0 返回）' 0
        if [[ ! $REPLY =~ ^[1-9][0-9]{0,5}$ ]] || (( REPLY>n )); then cancel; fi
        src=${choices[REPLY-1]}
    fi
    if [[ $src =~ ^xl-[0-9]{8}T[0-9]{6}Z-[a-f0-9]{8}\.json$ ]]; then src=$BACKUPS/$src; fi
    [[ $src == /* && $src != *'/../'* && $src != *'/./'* ]] || die '请使用备份文件名或规范的绝对路径。'
    private_file "$src"
    cp -- "$src" "$NEXT"; validate_state "$NEXT"
    node_list "$NEXT"
    warn '恢复会使用备份中的地址、端口和凭据，可能使当前客户端失效。请核对新主机地址。'
    confirm '确认恢复此备份？'
    if [[ -f $OWNER ]]; then
        require_install
        commit_changes
    else
        preflight
        fetch_core latest
        fresh_deploy
    fi
}
