#!/usr/bin/env bash
# 由 tools/build-get.sh 自动生成，请勿手工修改。
repo='onelxw/Xray-Lite'
tag='v1.0.0'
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
d16da508bb98c2fd99e3b1b7cbb7d780955576d98f892e06d5fe2157952630f3  install.sh
89125679d42e4ec632aa29f19abf62fc6ddbf27ab7e596085d75a3e0c30ac29e  release.sh
4201000fac837898b2e8a0073edff9958a78fe0b6f6863258c454620fba3051c  xray-lite.sh
ab4a338b74cce5bfe08c296b40bb9386d661c44ccbb74696f8117d86d3208083  lib/backup.sh
859e92d1e285bf2ca10dfbb86261524842a787acc4a3810e26861980cd2ad066  lib/common.sh
1f4898362644e76ddd706a8f4eae6a3005796aeb3c1f8e3e2415ed07c1fe4c90  lib/config.sh
e12b0856ace14d1c41b1fc2a213e701c4e648c9bcac05ec0f803f15f113792d2  lib/inbound.sh
2681fa789b1c3f5742830585730bbe6ed0ad6fcc68620d66a466459563a0f813  lib/install.sh
9357943f752703bbb2fdbb801b354dd8006bc615391d758a61d38c69864aeb60  lib/menu.sh
3ae54319a9e5c9283203449b03f7f6b120473a508eef0ef8075ad41fc3d778e0  lib/reality.sh
77efe2d6373f9b4fcc4abc6b70e96ebfc12448c4ad16b3d476536e831541de8e  lib/service.sh
b6a4e8b9dd9514f12245e51372e9d1da266c79d207a6c068f44114f79c8bebe3  lib/share.sh
3d44ab67c5994c8a05a6d6a4640a5373da9430c6aba82b474309cb8ee4f2fe6e  lib/traffic.sh
881b2291af93f42be09d0493fe00c4f1a81eef6f4da964713e3018ccb98c9e21  lib/update.sh
84497e9b3aadad7055ce7e0dd39be1e5d0c6979af74ab749406d512ed3868fef  lib/user.sh
22852aba90029744fad125dd0d5cddd98adbee66104f5d01e8184ee58468d344  lib/render.jq
0e0e4ce64f9e753f98e40fd6f4efc3eda108cad88dbe209ccb248d3ce5c938b0  lib/share.jq
e58f669ebe25fcb74e7562990ba71128987493c26c78ade64de284997834cbd3  lib/traffic.jq
aa9c3424de2a970311dc4eb482a913fb403651d0cc57cad27a12bbff1dc28436  lib/validate.jq
44107b45c9657eb006ed4c3137c3ae1b99fd78667ae7feced14d2a205c3526e4  lib/xray.service
CHECKSUMS
    "${elevate[@]}" bash "$work/install.sh" "$@"
}
install_release "$@"
