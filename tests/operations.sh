#!/usr/bin/env bash
# 需要 integration.sh 生成的两协议、两用户一次性 VM。
set -euo pipefail
umask 077
[[ $EUID == 0 && -f /etc/xl-disposable-test && ${1-} == --disposable ]] || exit 2
db=/etc/xray-lite/state.json
conf=/usr/local/etc/xray/config.json
work=$(mktemp -d /root/xl-ops.XXXXXXXX)
trap 'rm -rf -- "$work"' EXIT
trap 'echo "失败行 $LINENO" >&2' ERR
pid() { systemctl show xray.service -p MainPID --value; }
expect_error() {
    if "$@" > "$work/error" 2>&1; then echo "应当拒绝 $1 $2" >&2; exit 1; fi
}
jq -e '(.nodes|length)==2 and [.users[].name]==["myself","friend"]' "$db" >/dev/null
cp "$db" "$work/before"
xl backup
backup=$(xl backup list | tail -n 1)
[[ $(stat -c '%a:%U' "/etc/xray-lite/backups/$backup") == 600:root ]]
[[ $(stat -c '%a:%U:%G' "$conf") == 640:root:xray ]]
[[ $(stat -c '%a:%U' "$db") == 600:root ]]
before=$(pid)
xl install
xl restart
[[ $(pid) != "$before" ]]
cmp "$db" "$work/before"
before=$(pid)
xl user edit friend name <<< 'live'
xl user show live
xl traffic --user live
xl user edit live name <<<friend
xl node edit vision name <<< '测试 $(touch /tmp/xl-should-not-exist) & #'
[[ ! -f /tmp/xl-should-not-exist ]]
xl node edit vision name <<< "$(jq -r '.nodes[]|select(.kind=="vision").name' "$work/before")"
xl node enable vision
xl user enable friend
[[ $(pid) == "$before" ]]
cmp "$db" "$work/before"
expect_error xl user add bogus <<< "$(jq -r '.users[0].uuid' "$db")"
expect_error xl user add '$(touch /tmp/xl-should-not-exist)' <<<''
expect_error xl node edit vision port <<<25444
expect_error xl node edit vision port <<<10085
cmp "$db" "$work/before"
[[ $(pid) == "$before" ]]
echo 'PASS 备份权限、重启稳定、元数据操作不重启、冲突及重复拒绝'
xl user edit friend separate xhttp <<< $'y\n'
jq -e '.users[1].override.xhttp!=null' "$db" >/dev/null
xl user edit friend access vision <<<2
jq -e '[.inbounds[].settings.users|length]==[1,2]' "$conf" >/dev/null
xl user disable friend
jq -e 'all(.inbounds[];(.settings.users|length)==1)' "$conf" >/dev/null
xl user enable friend
xl user edit friend access vision <<<1
xl user edit friend shared xhttp <<<y
cmp "$db" "$work/before"
xl user add third <<<''
xl user remove third <<<y
cmp "$db" "$work/before"
xl node edit vision port <<<24443
ss -Hltnp 'sport = :24443' | grep -q "pid=$(pid),"
xl node edit vision address <<<my.example.org
xl link myself --protocol vision > "$work/link"
grep -q 'my.example.org:24443.*sni=xl.test' "$work/link"
xl reality rotate-key vision <<<y
xl reality rotate-sid vision <<<y
xl user edit friend uuid <<< $'y\n'
jq -e --slurpfile old "$work/before" '
  .nodes[0].private!=$old[0].nodes[0].private and .nodes[0].sid!=$old[0].nodes[0].sid and
  .nodes[1]==$old[0].nodes[1] and .users[1].uuid!=$old[0].users[1].uuid and
  .users[0]==$old[0].users[0]' "$db" >/dev/null
xl node edit xhttp xhttp <<< $'/hello+%bad\n/test+a&b\nstream-one'
jq -e '.nodes[1].path=="/test+a&b" and .nodes[1].mode=="stream-one"' "$db" >/dev/null
xl restore "$backup" <<<y
cmp "$db" "$work/before"
echo 'PASS 用户增删改、单协议授权、独立 UUID、端口 / XHTTP 修改与恢复'
jq '.users[1].uuid=.users[0].uuid' "$db" > "$work/corrupt.json"
ln -s "$work/before" "$work/symlink.json"
before=$(pid)
expect_error xl restore "$work/corrupt.json" <<<y
expect_error xl restore "$work/symlink.json" <<<y
cmp "$db" "$work/before"
[[ $(pid) == "$before" ]]
xl stop
expect_error xl traffic
grep -q '统计接口不可用' "$work/error"
xl start
xl traffic disable
expect_error xl traffic
jq -e 'has("api") or has("stats") or has("policy")|not' "$conf" >/dev/null
xl traffic enable
rc=0
timeout --signal=INT 10 xl traffic live > "$work/live" 2>&1 || rc=$?
[[ $rc == 124 || $rc == 130 ]]
grep -q 'B/s' "$work/live"
xl check
xl log > "$work/log"
if grep -Fqf <(jq -r '.nodes[].private,.users[].uuid,"vless://"' "$db") "$work/log"; then exit 1; fi
[[ $(pidof xray | wc -w) -eq 1 ]]
cmp "$db" "$work/before"
echo 'PASS 符号链接、非法备份、API 失联、统计开关、实时采样退出、日志和单进程检查'
