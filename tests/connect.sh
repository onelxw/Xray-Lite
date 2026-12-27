#!/usr/bin/env bash
# 仅在一次性本地实验 VM 中运行。目标服务和证书由集成测试提供。
set -euo pipefail
umask 077
[[ -f /etc/xl-disposable-test && $EUID == 0 ]] || exit 2
cd -P -- "$(dirname -- "$0")"
temp=$(mktemp -d)
cleanup() {
    if [[ -n ${pid-} ]]; then kill "$pid" 2>/dev/null || :; wait "$pid" || :; fi
    rm -rf -- "$temp"
}
trap cleanup EXIT
jq -e --arg kind "$1" --arg name "$2" --arg address "${3:-127.0.0.1}" \
    -f client.jq /etc/xray-lite/state.json > "$temp/client.json"
xray run -test -config "$temp/client.json" >/dev/null 2>&1
xray run -config "$temp/client.json" > "$temp/client.log" 2>&1 &
pid=$!
for i in {1..40}; do
    if ss -Hltnp 'sport = :25108' | grep -q "pid=$pid,"; then break; fi
    sleep 0.1
done
ss -Hltnp 'sport = :25108' | grep -q "pid=$pid,"
curl -q --noproxy '' --socks5 127.0.0.1:25108 --resolve xl.test:25444:127.0.0.1 \
    --cacert /root/fixtures/cert -fsS --max-time 20 https://xl.test:25444/ -o "$temp/reply"
grep -qi 's_server' "$temp/reply"
printf 'PASS %s %s %s\n' "$1" "$2" "${3:-127.0.0.1}"
