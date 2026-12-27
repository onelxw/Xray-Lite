#!/usr/bin/env bash
release_info() {
    local spec=$1 endpoint=latest
    if [[ $spec != latest ]]; then
        [[ $spec =~ ^v?[0-9]{1,4}\.[0-9]{1,2}\.[0-9]{1,3}$ ]] || die '版本格式应为 v数字.数字.数字。'
        endpoint=tags/v${spec#v}
    fi
    https -o "$WORK/release" "https://api.github.com/repos/XTLS/Xray-core/releases/$endpoint" || die '获取官方版本失败。'
    TAG=$(jq -er 'select(.draft==false and .prerelease==false)|.tag_name' "$WORK/release") || die '不是已发布的稳定版本。'
    [[ $TAG =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die '发布标签无效。'
    [[ $spec == latest || $TAG == "v${spec#v}" ]] || die '版本与请求不符。'
}
core_version() {
    local v
    v=$("$1" version | awk 'NR==1 && $1=="Xray"{print $2}')
    [[ $v =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die '无法识别核心版本。'
    printf 'v%s' "$v"
}
fetch_core() {
    local spec=$1 asset expected url
    release_info "$spec"
    asset=Xray-linux-$ARCH.zip
    url="https://github.com/XTLS/Xray-core/releases/download/$TAG/$asset"
    say "下载官方 $TAG ($ARCH) 并核验 SHA-256…"
    expected=$(jq -er --arg name "$asset" '.assets[]|select(.name==$name)|.digest//""' "$WORK/release") || die '未找到当前架构的发布包。'
    if [[ -z $expected ]]; then
        https -o "$WORK/sums" "$url.dgst"
        expected=$(awk -F '= ' '/256=/ {print $2}' "$WORK/sums")
    else expected=${expected#sha256:}; fi
    [[ $expected =~ ^[0-9a-fA-F]{64}$ ]] || die '缺少有效的 SHA-256 摘要。'
    https -o "$WORK/core.zip" "$url"
    [[ $(digest "$WORK/core.zip") == "${expected,,}" ]] || die '核心校验值不一致，停止安装。'
    https -o "$WORK/official" "https://raw.githubusercontent.com/XTLS/Xray-install/$INSTALL_REV/install-release.sh"
    [[ $(digest "$WORK/official") == "$INSTALL_SHA" ]] || die '官方安装脚本校验失败。'
    XRAY=$WORK/xray
    unzip -p "$WORK/core.zip" xray > "$XRAY"
    chmod 700 "$XRAY"
    [[ $(core_version "$XRAY") == "$TAG" ]] || die '核心自报版本与发布标签不一致。'
    ok "已验证 Xray-core $TAG 及官方安装脚本。"
}
install_official() {
    # 授权官方脚本只处理本项目独占的路径。全新安装时服务的配置条件仍不满足。
    env -i PATH="$PATH" TMPDIR="$WORK" HOME=/root LC_ALL=C.UTF-8 \
        bash "$WORK/official" install --local "$WORK/core.zip" --without-geodata \
        --without-logfiles --manually-restart-later --no-update-service > "$WORK/install.out" 2>&1 ||
        die '官方 Xray-install 执行失败，检查 systemd、解压工具及磁盘空间。'
    cmp -s "$XRAY" "$BIN" || die '安装后核心文件与校验包不匹配。'
    XRAY=$BIN
    [[ $(id -u xray) -gt 0 && $(id -g xray) -gt 0 && $(id -gn xray) == xray ]] || die '核心运行账户不安全。'
    printf '%s\n' "$(id -u xray)" > "$WORK/uid"
    atomic "$WORK/uid" "$BASE/account"
}
change_core() {
    local action=$1 spec=${2-} old
    check_platform
    old=$(core_version "$BIN")
    if [[ $action == rollback && -z $spec ]]; then
        [[ -f $BASE/previous ]] || die '无上次版本记录，可指定 xl rollback v版本号。'
        spec=$(<"$BASE/previous")
    fi
    fetch_core "${spec:-latest}"
    if [[ $old == "$TAG" ]]; then ok '核心版本相同，无需更新。'; return; fi
    if [[ $action == update && -z $spec ]] && dpkg --compare-versions "${old#v}" gt "${TAG#v}"; then
        die '本机版本更高，不自动降级。'
    fi
    if [[ $action == rollback ]] && ! dpkg --compare-versions "${old#v}" gt "${TAG#v}"; then
        die '回退版本须低于当前版本。'
    fi
    test_config "$CONF"
    verify_exclusive_dir
    restart_notice
    confirm "将核心从 $old 切换到 $TAG？"
    begin_transaction core
    install_official
    if [[ -f $BASE/recovery/active ]]; then restart_verify || die '新版核心启动失败。'; fi
    write_owner
    printf '%s\n' "$old" > "$WORK/previous"
    atomic "$WORK/previous" "$BASE/previous"
    finish_transaction
    ok "核心已切换至 $TAG。"
}

# 只复制白名单内的文件。以一个 current 链接原子切换整套模块。
manager_files=(release.sh xray-lite.sh lib/{common,reality,config,service,inbound,user,share,traffic,backup,update,install,menu}.sh
    lib/{render,validate,share,traffic}.jq lib/xray.service)
check_manager_paths() {
    local path target
    safe_path "$STORE"
    safe_path /usr/local/bin
    if [[ -e $STORE ]]; then
        [[ -d $STORE && ! -L $STORE/.xl && -f $STORE/.xl && $(<"$STORE/.xl") == xray-lite-v1 &&
           $(stat -c %u:%a "$STORE") == 0:755 ]] || die "管理目录归属不明：$STORE"
        if [[ -L $STORE/current ]]; then
            [[ $(readlink "$STORE/current") =~ ^release\.[A-Za-z0-9]{8}$ ]] || die '管理版本链接不属于本项目。'
            safe_path "$STORE/$(readlink "$STORE/current")"
        elif [[ -e $STORE/current ]]; then die '管理版本路径已被占用。'; fi
    fi
    for path in /usr/local/bin/xl /usr/local/bin/xray-lite; do
        target=$STORE/current/xray-lite.sh
        if [[ -e $path || -L $path ]]; then
            [[ -L $path && $(readlink "$path") == "$target" ]] || die "命令 $path 已存在，不会覆盖。"
        fi
    done
}
publish_manager() {
    local src=$1 dir f path
    check_manager_paths
    if [[ ! -d $STORE ]]; then
        install -d -m 755 "$STORE"
        printf 'xray-lite-v1\n' > "$STORE/.xl"
    fi
    dir=$(mktemp -d "$STORE/release.XXXXXXXX")
    chmod 755 "$dir"
    install -d -m 755 "$dir/lib"
    for f in "${manager_files[@]}"; do
        [[ -f $src/$f && ! -L $src/$f ]] || die "脚本包不完整：$f"
        if [[ $f == *.sh ]]; then bash -n "$src/$f"; fi
        install -m 644 -- "$src/$f" "$dir/$f"
    done
    chmod 755 "$dir/xray-lite.sh"
    "$dir/xray-lite.sh" help >/dev/null
    if [[ -f $STATE ]]; then
        jq -se -f "$dir/lib/validate.jq" "$STATE" >/dev/null 2>&1 || die '新脚本与当前数据格式不一致。'
    fi
    ln -s "${dir##*/}" "$dir/link"
    mv -fT "$dir/link" "$STORE/current"
    for path in /usr/local/bin/xray-lite /usr/local/bin/xl; do
        if [[ ! -L $path ]]; then ln -s "$STORE/current/xray-lite.sh" "$path"; fi
    done
    ok '本地管理命令已部署：xl / xray-lite'
}
upgrade_manager() {
    local src=${1-} sha=${2-} tag f name
    if [[ -f $OWNER ]]; then require_install; fi
    if [[ -z $src ]]; then
        ask '可信本地新版源码目录或 GitHub 发布标签'
        src=$REPLY
    fi
    if [[ -d $src ]]; then
        src=$(realpath -e -- "$src")
    else
        [[ $XL_REPO != YOUR_OWNER/YOUR_REPO && $XL_REPO =~ ^[a-zA-Z0-9_.-]+/[a-zA-Z0-9_.-]+$ ]] ||
            die '尚未设置 GitHub 仓库，请使用 xl update-script /可信目录。'
        [[ $src =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die '发布标签无效。'
        tag=$src
        if [[ -z $sha ]]; then ask '发布包的可信 SHA-256'; sha=$REPLY; fi
        [[ $sha =~ ^[a-fA-F0-9]{64}$ ]] || die '发布包校验值格式无效。'
        https -o "$WORK/source.tgz" "https://github.com/$XL_REPO/archive/refs/tags/$tag.tar.gz"
        [[ $(digest "$WORK/source.tgz") == "${sha,,}" ]] || die '管理脚本校验失败。'
        src=$WORK/src; mkdir -p "$src/lib"
        name=${XL_REPO##*/}-${tag#v}
        for f in "${manager_files[@]}"; do tar -xzOf "$WORK/source.tgz" "$name/$f" > "$src/$f"; done
    fi
    confirm "将以 root 权限运行此来源的脚本，确认信任 $src 并切换？"
    publish_manager "$src"
    ok '新版本将在下次运行 xl 时生效。'
}
