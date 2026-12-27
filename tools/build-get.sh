#!/usr/bin/env bash
# 从即将打标签的工作树生成独立入口。运行文件必须使用 LF。
set -euo pipefail
export LC_ALL=C
cd -P -- "$(dirname -- "$0")/.."
# shellcheck disable=SC1091
source ./release.sh
[[ $XL_REPO =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ && $XL_VERSION =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
tmp=$(mktemp ./get.sh.XXXXXXXX)
trap 'rm -f -- "$tmp"' EXIT
{
    printf '%s\n' '#!/usr/bin/env bash' '# 由 tools/build-get.sh 自动生成，请勿手工修改。'
    printf "repo='%s'\ntag='%s'\n" "$XL_REPO" "$XL_VERSION"
    cat <<'SCRIPT'
set -euo pipefail
umask 077
install_release() {
    local prefix file expected
    local -a elevate=()
    if (( EUID != 0 )) && [[ ${1-} != help ]]; then
        command -v sudo >/dev/null || { echo '请使用 root 运行或安装 sudo。' >&2; return 1; }
        elevate=(sudo)
    fi
    prefix=${repo##*/}-${tag#v}
    work=$(mktemp -d)
    trap 'rm -rf -- "$work"' EXIT
    mkdir "$work/lib"
    printf '下载并校验 %s %s …\n' "$repo" "$tag" >&2
    curl -q -fsSL --proto '=https' --proto-redir '=https' --retry 2 --connect-timeout 10 \
        --max-time 120 "https://github.com/$repo/archive/refs/tags/$tag.tar.gz" -o "$work/src.tgz"
    # 只读取内置清单指定的文件，不展开归档中的链接或其他路径。
    while read -r expected file; do
        tar -xzOf "$work/src.tgz" "$prefix/$file" > "$work/$file"
        printf '%s *%s\n' "$expected" "$work/$file" | sha256sum -c --status - ||
            { printf 'SHA-256 校验失败，停止安装。文件 %s\n' "$file" >&2; return 1; }
    done <<'CHECKSUMS'
SCRIPT
    for file in install.sh release.sh xray-lite.sh lib/*.sh lib/*.jq lib/xray.service; do
        hash=$(sha256sum -b -- "$file")
        printf '%s  %s\n' "${hash%% *}" "$file"
    done
    cat <<'SCRIPT'
CHECKSUMS
    "${elevate[@]}" bash "$work/install.sh" "$@"
}
install_release "$@"
SCRIPT
} > "$tmp"
bash -n "$tmp"
chmod 755 "$tmp"
mv -f -- "$tmp" get.sh
