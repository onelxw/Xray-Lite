#!/usr/bin/env bash
traffic_note() {
    say '原生统计仅覆盖当前运行周期，手动重置后从零计。'
    say '重启核心、修改运行配置、升级或重启主机可能清零。此数据与服务商计费口径不同。'
}
stats_snapshot() {
    local file=$1 pid
    pid=$(main_pid)
    if ! is_active || ! listening "$pid" "$API_PORT" api ||
        ! "$BIN" api statsquery --server="127.0.0.1:$API_PORT" -timeout 3 -pattern 'user>>>' \
          > "$WORK/response" 2>/dev/null; then
        die '统计接口不可用，无有效样本。请检查 xl status / xl check。'
    fi
    jq -e --slurpfile response "$WORK/response" --arg user "$FILTER_USER" --arg kind "$FILTER_KIND" \
        -f "$ROOT/lib/traffic.jq" "$STATE" > "$file" 2>/dev/null || die '统计接口响应异常，无法计算。'
    SAMPLE_PID=$pid
    read -r SAMPLE_TIME _ < /proc/uptime
}
traffic_table() {
    local file=$1 rate=${2-}
    jq -r --arg user "$FILTER_USER" '
        if $user!="" then map({title:.kind,up,down})
        else group_by(.user)|map({title:.[0].user,up:(map(.up)|add),down:(map(.down)|add)}) end |
        .[]|[.title,.up,.down]|@tsv' "$file" |
    awk -F '\t' -v rate="$rate" '
        function size(n, i) {
            i=1; while(n>=1024 && i<5) {i++; n/=1024}
            return sprintf("%.2f %s%s",n,unit[i],rate)
        }
        function row(k,u,d) {printf "%-18s %15s %15s %15s\n",k,size(u),size(d),size(u+d)}
        BEGIN {split("B KiB MiB GiB TiB",unit," "); print "用户 / 协议                  上传            下载            总计"}
        {row($1,$2,$3); up+=$2; down+=$3}
        END {row("合计",up,down)}'
}
speed_delta() {
    jq -n --slurpfile old "$1" --slurpfile new "$2" --argjson dt "$3" '
        if $dt<=0 or ($old[0]|map([.user,.kind]))!=($new[0]|map([.user,.kind])) then null
        else [range(0;($new[0]|length)) as $i | $new[0][$i] as $b | $old[0][$i] as $a |
              $b | .up=(($b.up-$a.up)/$dt) | .down=(($b.down-$a.down)/$dt)] |
              if any(.[]; .up<0 or .down<0) then null else . end end'
}
traffic_live() {
    local previous time elapsed
    say '实时采样，按 Ctrl+C 退出。'
    stats_snapshot "$WORK/old"
    while :; do
        previous=$SAMPLE_PID; time=$SAMPLE_TIME
        flock -u 9
        sleep 1
        flock -sn 9 || die '检测到其他操作，停止采样。'
        stats_snapshot "$WORK/current"
        elapsed=$(awk -v a="$time" -v b="$SAMPLE_TIME" 'BEGIN {printf "%.3f", b-a}')
        speed_delta "$WORK/old" "$WORK/current" "$elapsed" > "$WORK/rate"
        if [[ $previous != "$SAMPLE_PID" ]] || ! jq -e 'type=="array"' "$WORK/rate" >/dev/null; then
            warn '检测到计数器下降、进程或用户变化，本轮重新采样。'
        else
            date '+%T'
            traffic_table "$WORK/rate" /s
        fi
        mv "$WORK/current" "$WORK/old"
    done
}
reset_counters() {
    local key keys count=0
    confirm "确认将 ${FILTER_USER:-全部用户} 的流量计数清零？"
    stats_snapshot "$WORK/current"
    keys=$(jq -r '.[].keys[]' "$WORK/current")
    if [[ -z $keys ]]; then say '尚无已注册的计数器。'; return; fi
    # statsquery -pattern 是子串匹配，不用于重置。只按完整计数器名称逐项调用 GetStats。
    while IFS= read -r key; do
        if [[ $(main_pid) != "$SAMPLE_PID" ]] ||
            ! "$BIN" api stats --server="127.0.0.1:$API_PORT" -timeout 3 -name "$key" -reset \
              > "$WORK/reset" 2>/dev/null ||
            ! jq -e --arg key "$key" '.stat.name==$key' "$WORK/reset" >/dev/null 2>&1; then
            die "重置中断，已确认 $count 项，部分计数器可能已清零。"
        fi
        ((++count))
    done <<< "$keys"
    ok "已重置 $count 个计数器。"
}
traffic_command() {
    local op=show name='' arg=${1-} kind=''
    traffic_note
    case $arg in
        enable|disable)
            edit --arg op "$arg" '.stats.enabled=($op=="enable")'
            commit_changes; return ;;
        --user) name=${2:?需要用户名} ;;
        --protocol) pick_kind "${2-}"; kind=$KIND
            jq -e --arg k "$kind" 'any(.nodes[];.kind==$k)' "$STATE" >/dev/null || die '未配置该协议。' ;;
        live|reset) op=$arg; name=${2-}
            (( $# <= 2 )) || die '请仅指定一个用户名。' ;;
        *) name=$arg ;;
    esac
    if [[ -n $name ]]; then select_user "$name"; say "用户 $name"; fi
    FILTER_USER=$name; FILTER_KIND=$kind
    API_PORT=$(jq -er 'select(.stats.enabled)|.stats.port' "$STATE") || die '尚未开启统计，请执行 xl traffic enable。'
    say "核心运行时间 $(uptime_text)"
    case $op in
        reset) reset_counters ;;
        live) traffic_live ;;
        show) stats_snapshot "$WORK/current"; traffic_table "$WORK/current" ;;
    esac
}
