#!/usr/bin/env bash
# 从 integration.sh 的实验副本执行。original.json 是仅在测试 VM 生成的迁移基线。
set -euo pipefail
umask 077
[[ $EUID == 0 && -f /etc/xl-disposable-test && ${1-} == --disposable ]] || exit 2
[[ -f original.json && ! -f /etc/xray-lite/state.json && -f /run/xl-test-hosts ]]
trap 'echo "失败行 $LINENO" >&2' ERR
server() {
    systemd-run --unit="$1" --working-directory=/root/fixtures openssl s_server \
        -accept "127.0.0.1:$2" -www -cert cert -key key -tls1_3 -alpn h2
}
server xl-migrate-target 25443
server xl-occupied 443
trap 'systemctl stop xl-migrate-target.service xl-occupied.service 2>/dev/null || :' EXIT
# 直接向隐藏输入管道投递原凭据，严格按同一顺序核对，测试日志里不打印。
jq -r '"3",
    (.nodes[]|(.port|tostring),.address,.target,(.names|join(",")),.sni,.name,.fp,.private,
        (if .sid=="" then "EMPTY" else .sid end),
        (if .kind=="xhttp" then .path,.mode else empty end)),
    .users[0].name,"1",.users[0].uuid,"1",.users[1].name,"1",.users[1].uuid,"2","1",
    (.stats.port|tostring)' original.json | bash install.sh --import
[[ -f /etc/xray-lite/pending.json && ! -e /usr/local/bin/xray ]]
if xl apply <<<y; then exit 1; fi
systemctl is-active --quiet xl-occupied
[[ -f /etc/xray-lite/pending.json && ! -e /etc/xray-lite/state.json ]]
systemctl stop xl-occupied
xl apply <<<y
db=/etc/xray-lite/state.json
cmp <(jq -S 'del(.users[].id)' original.json) <(jq -S 'del(.users[].id)' "$db")
xl check
echo 'PASS 保留两用户、两节点凭据，端口冲突时只预检，释放后切换'
xl uninstall 3 <<< $'y\nDELETE'
