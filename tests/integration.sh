#!/usr/bin/env bash
# 破坏性测试，仅在隔离、可销毁、网络受限的干净 Debian VM 中运行。
set -euo pipefail
umask 077
[[ $EUID == 0 && -f /etc/xl-disposable-test && ${1-} == --disposable ]] || {
    echo '仅允许在已标记的临时 VM 中显式执行。' >&2; exit 2;
}
[[ ! -e /usr/local/bin/xray && ! -e /etc/xray-lite/state.json && ! -e /etc/systemd/system/xray.service ]]
cd -P -- "$(dirname -- "$0")/.."
src=$PWD
lab=$(mktemp -d /root/xl-test.XXXXXXXX)
trap 'echo "失败行 $LINENO，临时 VM 中的工作目录 $lab" >&2' ERR
cp -a -- install.sh xray-lite.sh release.sh lib tests "$lab/"
cd "$lab"
for file in Xray-linux-64.zip api.github.com.txt pin.sh; do [[ -f /root/fixtures/$file ]]; done
for tool in curl jq openssl unzip iptables-save ip6tables-save; do command -v "$tool" >/dev/null; done
# 在临时副本重放官方 HTTPS 响应。保留发布元数据、SHA-256 和安装器本身的全部检查。
cat >> lib/common.sh <<'FIXTURE'
https() {
    case $3 in
        *api.github.com/*v26.11.9) cp /root/fixtures/old.json "$2" ;;
        *v26.11.9/Xray-linux-64.zip) cp /root/fixtures/old.zip "$2" ;;
        *api.github.com/*) cp /root/fixtures/api.github.com.txt "$2" ;;
        *raw.githubusercontent.com/*) cp /root/fixtures/pin.sh "$2" ;;
        *Xray-linux-64.zip) cp /root/fixtures/Xray-linux-64.zip "$2" ;;
        *) die '意外的下载请求。' ;;
    esac
}
FIXTURE
# 只有这个临时单元能解析 xl.test。仅为回环 HTTPS 回显端点建立核心内部出站例外。
# 28473 用于注入启动故障。没有更改来宾或宿主机的 DNS 和防火墙规则。
printf '127.0.0.1 localhost xl.test test.xl.test\n::1 localhost\n' > /run/xl-test-hosts
sed -i '/^\[Service\]/a BindReadOnlyPaths=/run/xl-test-hosts:/etc/hosts\nExecStartPre=/bin/sh -c "! grep -q 28473, /usr/local/etc/xray/config.json"' lib/xray.service
sed -i 's/-connect "$target"/-CAfile \/root\/fixtures\/cert -connect 127.0.0.1:25443/' lib/reality.sh
printf '%s\n' '|.outbounds[0].settings.firewall=[{action:"allow",network:"tcp",ip:["127.0.0.1/32"],port:"25444"}]' >> lib/render.jq
if [[ ! -e /root/fixtures/cert ]]; then
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -keyout /root/fixtures/key \
        -out /root/fixtures/cert -days 2 -nodes -subj /CN=xl.test \
        -addext subjectAltName=DNS:xl.test,DNS:test.xl.test 2>/dev/null
fi
for port in 25443 25444; do
    flags=()
    if [[ $port == 25443 ]]; then flags=(-tls1_3 -alpn h2); fi
    systemd-run --unit="xl-local-$port" --working-directory=/root/fixtures openssl s_server \
        -accept "127.0.0.1:$port" -www -cert cert -key key "${flags[@]}"
done
trap 'systemctl stop xl-local-25443.service xl-local-25444.service' EXIT
rules() { iptables-save; ip6tables-save; }
rules > before.rules
ssh_pid=$(systemctl show -p MainPID --value ssh)
# 单独安装 XHTTP，高级模式验证自定义参数和多个名称。
bash install.sh --advanced <<'INPUT'
2

::1
xl.test:25443
xl.test,test.xl.test
xl.test
独立 XHTTP
chrome


/demo+x&y
auto
myself

1

INPUT
xl check
bash tests/connect.sh xhttp myself ::1
xl uninstall 3 <<< $'y\nDELETE'
bash install.sh --quick <<'INPUT'
1

127.0.0.1
xl.test:25443
测试 # /A
myself
INPUT
db=/etc/xray-lite/state.json
bash tests/connect.sh vision myself
before_pid=$(systemctl show -p MainPID --value xray)
printf '9\n0\n' | xl >/dev/null
[[ $(systemctl show -p MainPID --value xray) == "$before_pid" && $(pidof xray | wc -w) == 1 ]]
jq -S '[.nodes[0],.users[0]]' "$db" > first.json
xl node add xhttp <<'INPUT'
1

127.0.0.1
xl.test:25443
双协议# &中文
INPUT
cmp first.json <(jq -S '[.nodes[0],.users[0]]' "$db")
xl user add friend <<<''
cp "$db" original.json
ss -Hltnp 'sport = :10085' | grep -Fq '127.0.0.1:10085'
bash tests/connect.sh vision myself
bash tests/connect.sh xhttp myself ::1
bash tests/connect.sh vision friend
query() { xray api statsquery --server=127.0.0.1:10085 | jq -S '.stat|sort_by(.name)'; }
query > snapshot
xl traffic
xl traffic myself
xl traffic --protocol xhttp
cmp snapshot <(query)
jq -e 'length==6 and all(.[];.value>0)' snapshot >/dev/null
xl traffic reset myself <<<y
friend=$(jq -r '.users[1].id' "$db")
query | jq -e --arg id "$friend" --slurpfile prev snapshot '
   def theirs: map(select(.name|contains($id)));
   (theirs==($prev[0]|theirs)) and all(.[]|select(.name|contains($id)|not); (.value//0)==0)' >/dev/null
xl traffic reset <<<y
query | jq -e 'all(.[]; (.value//0)==0)' >/dev/null
echo 'PASS 真实双协议传输、用户计数和重置隔离'
if xl node edit vision port <<<28473; then exit 1; fi
cmp original.json "$db"
xl check
systemctl is-active --quiet xray
echo 'PASS 真实 systemd 启动失败后恢复'
if [[ -f /root/fixtures/old.zip ]]; then
    xl rollback v26.11.9 <<<y
    xl update <<<y
    cmp original.json "$db"
fi
bash tests/operations.sh --disposable
xl uninstall 1 <<<y
systemctl is-active --quiet xray
bash install.sh
xl uninstall 2 <<<y
cmp original.json "$db"
bash install.sh <<<y
cmp original.json "$db"
xl uninstall 3 <<< $'y\nDELETE'
[[ ! -f $db && ! -e /usr/local/bin/xl && ! -e /usr/local/bin/xray ]]
bash install.sh restore "$lab/original.json" <<<y
cmp original.json "$db"
xl check
cmp before.rules <(rules)
[[ $ssh_pid == "$(systemctl show -p MainPID --value ssh)" ]]
xl uninstall 3 <<< $'y\nDELETE'
echo "PASS 卸载、跨空白安装恢复、防火墙快照和 SSH 进程对比，测试源 $src"
systemctl stop xl-local-25443.service xl-local-25444.service
trap - EXIT
bash tests/migration.sh --disposable
