#!/usr/bin/env bash
validate_state() {
    local db=$1 lines address target name path private public other_names
    [[ -s $db && $(stat -c %s "$db") -le 1048576 ]] || die '配置为空或大于 1 MiB。'
    jq -es -f "$ROOT/lib/validate.jq" "$db" >/dev/null 2>&1 ||
        die '配置结构、名称、端口、协议或凭据无效。请检查重复 UUID、用户名及端口。'
    lines=$(jq -r '.nodes[]|[.address,.target,(.path//"/"),.private,.public,.names[]]|@tsv' "$db")
    [[ -n $lines ]] || return 0
    local -a names
    while read -r address target path private public other_names; do
        valid_address "$address" || die '节点连接地址无效。'
        if ! normalize_target "$target" || [[ $TARGET != "$target" ]]; then die 'REALITY 目标无效。'; fi
        valid_path "$path" || die 'XHTTP 路径无效。'
        [[ $(derive_public "$private") == "$public" ]] || die '密钥对不匹配。'
        read -ra names <<< "$other_names"
        for name in "${names[@]}"; do valid_domain "$name" || die 'Server Names 中包含无效域名。'; done
    done <<< "$lines"
}
test_config() {
    "$XRAY" run -test -config "$1" >/dev/null 2>&1 ||
        die '官方核心未通过配置测试。为保护凭据，未输出可能含密钥的原始错误。'
}
prepare_config() {
    validate_state "$NEXT"
    jq -S . "$NEXT" > "$WORK/canonical"
    mv -fT "$WORK/canonical" "$NEXT"
    jq -f "$ROOT/lib/render.jq" "$NEXT" > "$WORK/config.json"
    test_config "$WORK/config.json"
}
write_owner() {
    { digest "$BIN"; digest "$UNIT"; digest "$CONF"; } > "$WORK/hashes"
    atomic "$WORK/hashes" "$OWNER"
}
require_install() {
    local f
    [[ -f $OWNER && -f $STATE ]] || die '没有受管的 Xray，请先运行 xl install。'
    private_file "$OWNER"
    private_file "$BASE/account"
    if [[ $(id -u xray) != "$(<"$BASE/account")" || $(id -gn xray) != xray || $(id -u xray) == 0 ]]; then
        die 'Xray 运行账户与安装记录不符。'
    fi
    for f in "$UNIT" "$BIN" "$CONF" "$UNIT.d"; do safe_path "$f"; done
    [[ -x $BIN && -f $UNIT && -f $CONF ]] || die '缺少受管文件，请检查安装状态。'
    [[ ! -e $UNIT.d && $(systemctl show xray.service -p FragmentPath --value) == "$UNIT" &&
        -z $(systemctl show xray.service -p DropInPaths --value) ]] || die '服务被外部单元或覆盖文件改变，拒绝接管。'
    [[ $(digest "$BIN") == "$(sed -n '1p' "$OWNER")" &&
       $(digest "$UNIT") == "$(sed -n '2p' "$OWNER")" &&
       $(digest "$CONF") == "$(sed -n '3p' "$OWNER")" ]] ||
        die '核心、服务或运行配置已被外部改动。为避免覆盖，请先人工核对。'
    [[ $(stat -c '%U:%G:%a:%h' "$CONF") == root:xray:640:1 ]] || die '运行配置权限异常。'
}
check_install() {
    prepare_config
    cmp -s "$WORK/config.json" "$CONF" || die '管理数据与运行配置不一致。'
    if is_active; then healthy || die '服务或监听校验失败。'; else warn '服务未运行，仅校验配置。'; fi
    ok '数据结构、密钥对应、运行配置和官方核心测试通过。'
}
# 先准备完整的恢复目录，再进入写入阶段。中断后下次写操作优先恢复。
begin_transaction() {
    local mode=$1 dir=$WORK/snapshot
    mkdir -m 700 "$dir"
    printf '%s\n' "$mode" > "$dir/type"
    if [[ $mode == fresh ]]; then
        cp "$ROOT/lib/xray.service" "$dir/unit"
        digest "$XRAY" > "$dir/binary.sha"
        digest "$WORK/config.json" > "$dir/config.sha"
    fi
    if [[ -f $STATE ]]; then
        make_backup
        cp "$STATE" "$dir/state"
    fi
    if [[ -f $OWNER ]]; then
        cp "$OWNER" "$dir/owner"
        cp "$CONF" "$dir/config"
        if is_active; then touch "$dir/active"; fi
    fi
    if [[ $mode == core ]]; then cp "$BIN" "$dir/xray"; fi
    if [[ -f $BASE/previous ]]; then cp "$BASE/previous" "$dir/previous"; fi
    mv -T "$dir" "$BASE/recovery"
    TX=running
}
finish_transaction() {
    mv -T "$BASE/recovery" "$WORK/committed"
    TX=''
}
rollback_transaction() {
    local dir=$BASE/recovery mode
    private_dir "$dir"
    mode=$(<"$dir/type")
    case $mode in
        fresh)
            safe_path "$BIN"; safe_path "$UNIT"; safe_path "$CONF"
            if [[ -f $BIN && $(digest "$BIN") != "$(<"$dir/binary.sha")" ]] ||
               [[ -f $CONF && $(digest "$CONF") != "$(<"$dir/config.sha")" ]] ||
               { [[ -e $UNIT ]] && ! cmp -s "$UNIT" "$dir/unit"; }; then
                die '发现未知内容，保留现场，未删除文件。'
            fi
            if [[ -f $UNIT ]] && cmp -s "$UNIT" "$dir/unit"; then
                systemctl disable --now xray.service
                rm -f -- "$UNIT"
                systemctl daemon-reload
            fi
            rm -f -- "$CONF" "$BIN" "$OWNER"
            rmdir "$CONF_DIR" 2>/dev/null || :
            ;;
        core|service|data)
            if [[ $mode == core ]]; then atomic "$dir/xray" "$BIN" 755; fi
            atomic "$dir/config" "$CONF" 640 xray
            atomic "$dir/owner" "$OWNER"
            ;;
        *) die '恢复目录异常，未自动修改。' ;;
    esac
    if [[ -f $dir/state ]]; then atomic "$dir/state" "$STATE"; else rm -f -- "$STATE"; fi
    if [[ $mode == core ]]; then
        if [[ -f $dir/previous ]]; then atomic "$dir/previous" "$BASE/previous"; else rm -f -- "$BASE/previous"; fi
    fi
    if [[ $mode == core || $mode == service ]]; then
        if [[ -f $dir/active ]]; then
            restart_verify
        elif is_active; then systemctl stop xray.service; fi
    fi
    mv -T "$dir" "$WORK/recovered"
}
commit_changes() {
    local mode=data
    prepare_config
    if cmp -s "$NEXT" "$STATE"; then ok '配置没有变化。'; return; fi
    if ! cmp -s "$WORK/config.json" "$CONF"; then
        port_check "$WORK/config.json"
        mode=service
        if is_active; then restart_notice; fi
    fi
    begin_transaction "$mode"
    if [[ $mode == service ]]; then atomic "$WORK/config.json" "$CONF" 640 xray; fi
    atomic "$NEXT" "$STATE"
    write_owner
    if [[ $mode == service && -f $BASE/recovery/active ]]; then
        restart_verify || die '应用配置失败。'
    fi
    finish_transaction
    if [[ $mode == data ]]; then ok '管理信息已保存，无需重启。'
    elif is_active; then ok '配置已生效，服务和监听检查通过。'
    else ok '已保存，保留服务停止状态。'; fi
}
