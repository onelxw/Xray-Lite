#!/usr/bin/env bash
# 本地静态与纯数据测试。不需要 systemd 或 root，不更改系统文件。
set -euo pipefail
umask 077
cd -P -- "$(dirname -- "$0")/.."
ROOT=$PWD
for f in *.sh lib/*.sh tests/*.sh tools/*.sh; do bash -n "$f"; done
# 各模块分别静态分析。忽略跨模块全局名及 jq 过滤器中有意保留的美元符号。
shellcheck -s bash -e SC1091,SC2034,SC2153,SC2154,SC2016 ./*.sh lib/*.sh tests/*.sh tools/*.sh
awk '/^[0-9a-f]+  / && length($1)==64 {print $1 " *" $2}' get.sh | sha256sum -c --status -
echo 'PASS bash -n / ShellCheck'
(
    source lib/common.sh
    source lib/install.sh
    # 只模拟命令发现和 apt，不触碰主机软件包。
    # shellcheck disable=SC2329,SC2317
    command() {
        if [[ $1 == -v && $2 == jq && ! -e $fake/installed ]]; then return 1; fi
        if [[ $1 == -v ]]; then return 0; fi
        builtin command "$@"
    }
    # shellcheck disable=SC2329,SC2317
    apt-get() {
        [[ $1 == update ]] && return 0
        [[ $1 == install && ${!#} == jq ]] || exit 1
        touch "$fake/installed"
    }
    fake=$(mktemp -d)
    trap 'rm -rf -- "$fake"' EXIT
    dependencies
    [[ -f $fake/installed ]]
)
echo 'PASS 缺少 jq 时依赖选择（模拟 apt）'
for mod in common config service inbound reality user share traffic; do
    # shellcheck disable=SC1090
    source "lib/$mod.sh"
done
WORK=$(mktemp -d)
trap 'rm -rf -- "$WORK"' EXIT
XRAY=$(command -v xray)
STATE=$WORK/state.json
NEXT=$STATE
bad() { if "$@" >/dev/null 2>&1; then echo "预期拒绝：$1" >&2; exit 1; fi; }
for addr in 1.2.3.4 127.0.0.1 ::1 2001:db8:: 2001:db8:1234::1 foo.example.org; do valid_address "$addr"; done
for addr in 1234.3.4.1 1.2.3.256 bad: 1::2::3 'x y.xx' '$(id)' 'a/b.com' test..com; do bad valid_address "$addr"; done
for p in 0 -1 65536 abc 090 '$(id)' '1 2'; do bad valid_port "$p"; done
bad valid_path '/../test'
bad valid_name '$(whoami)'
normalize_target www.example.org
[[ $SERVER == www.example.org && $TARGET == www.example.org:443 ]]
new_pair
[[ $(derive_public "$PRIV") == "$PUB" ]]
original=$PRIV
read_pair import <<< "$original"
[[ $original == "$PRIV" ]]
read_sid quick
[[ $SID =~ ^[a-f0-9]{16}$ ]]
echo 'PASS 输入、真实 X25519 校验与安全随机参数'
# 使用确定性的非联网测试目标，真实握手在 integration.sh 中验收。
probe_target() { :; }
port_free() { return 0; }
echo '{"schema":1,"stats":{"enabled":true,"port":10085},"nodes":[],"users":[]}' > "$NEXT"
create_node vision quick 443 <<< $'\n127.0.0.1\nexample.org\n中文 & #1'
create_node xhttp quick 8443 <<< $'\n2001:db8::1\nexample.org\n测试 / B'
add_user quick myself
add_user quick friend
prepare_config
jq -e '
  (.nodes[0].private!=.nodes[1].private) and (.users[0].uuid!=.users[1].uuid) and
  (.nodes[1].path|test("^/[a-f0-9]{16}$"))' "$STATE" >/dev/null
jq -e '
  .api.listen=="127.0.0.1:10085" and .api.services==["StatsService"] and
  (.inbounds|length==2) and (.inbounds[0].settings.users|length==2) and
  .inbounds[1].settings.users[0].flow=="" and
  .inbounds[0].settings.users[0].email!=.inbounds[1].settings.users[0].email' "$WORK/config.json" >/dev/null
for kind in vision xhttp; do
    jq --arg name myself --arg kind "$kind" --arg address 127.0.0.1 -f tests/client.jq "$STATE" > "$WORK/client.json"
    test_config "$WORK/client.json"
done
for mode in auto packet-up stream-up stream-one; do
    edit --arg m "$mode" '.nodes[1].mode=$m|.nodes[1].path="/a+b&c=d"'
    prepare_config
done
share_command myself > "$WORK/links"
[[ $(wc -l < "$WORK/links") == 2 ]]
grep -q '@127.0.0.1:443?.*type=tcp&flow=xtls-rprx-vision.*#%E4%B8%AD%E6%96%87%20%26%20%231' "$WORK/links"
grep -qF '@[2001:db8::1]:8443?' "$WORK/links"
grep -qF 'path=%2Fa%2Bb%26c%3Dd&mode=stream-one' "$WORK/links"
if grep 'type=xhttp' "$WORK/links" | grep -q 'flow='; then exit 1; fi
bad grep -Fqf <(jq -r '.nodes[].private' "$STATE") "$WORK/links"
edit '.nodes[0].address="my.example.org"'
share_command --protocol vision > "$WORK/links"
grep -qF '@my.example.org:443?' "$WORK/links"
grep -qF '&sni=example.org&' "$WORK/links"
echo 'PASS 双入站、两用户、四种模式及分享链接编码'
for expr in '.users[1].uuid=.users[0].uuid' '.stats.port=443' '.nodes[1].path="/a/../b"' \
    '.nodes[1].public=.nodes[0].public' '.nodes[0].sni="not-listed.test"' '.extra="no"'; do
    jq "$expr" "$STATE" > "$WORK/bad.json"
    if (validate_state "$WORK/bad.json") 2>/dev/null; then exit 1; fi
done
printf '%s\n' '[{"kind":"xhttp","user":"a","up":100,"down":200}]' > "$WORK/a"
printf '%s\n' '[{"kind":"xhttp","user":"a","up":120,"down":400}]' > "$WORK/b"
speed_delta "$WORK/a" "$WORK/b" 2 | jq -e '.[0].up==10 and .[0].down==100' >/dev/null
speed_delta "$WORK/b" "$WORK/a" 2 | jq -e '.==null' >/dev/null
echo 'PASS 错误数据拒绝、速度计算及重置检测'
