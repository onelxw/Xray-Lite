#!/usr/bin/env bash
help_text() {
    cat <<'HELP'
Xray-Lite · 本地中文管理
  xl                                  主菜单
  xl install [--quick|--advanced|--import] [--version v版本号]
  xl apply                            检查并切换已准备的迁移方案
  xl start | stop | restart | status | log | check
  xl autostart enable|disable          开关自启
  xl version | latest | update [版本] | rollback [旧版本]
  xl update-script [本地目录 | 发布标签 SHA256]
  xl node list | add | remove | edit | enable | disable [vision|xhttp]
  xl user list | show | add | remove | edit | enable | disable [用户名]
  xl user edit 名称 [name|uuid|separate|shared|access] [vision|xhttp]
  xl link [用户名] [--protocol vision|xhttp] [--qr]
  xl traffic [用户名 | --user 名称 | --protocol vision|xhttp]
  xl traffic live [用户名] | reset [用户名] | enable | disable
  xl reality check [协议] | rotate-key [协议] | rotate-sid [协议]
  xl backup [list] | restore [备份名或绝对路径]
  xl uninstall [1|2|3]                卸载管理器 / 同时移除核心 / 清除全部数据
  xl help
命令缺少必要选择时进入交互。用户名与统计命令重名时使用 xl traffic --user 名称。
HELP
}
# 每个动作复用完整 CLI 入口，独立获取锁并清理临时文件，错误后可留在菜单。
run_action() {
    bash "$ENTRY" "$@" || warn '操作未完成。'
}
menu_links() {
    local -a args=()
    ask '用户名（回车显示全部）'
    if [[ -n $REPLY ]]; then args+=("$REPLY"); fi
    choose '协议 1 全部  2 Vision  3 XHTTP' 1 '^[1-3]$'
    case $REPLY in 2) args+=(--protocol vision) ;; 3) args+=(--protocol xhttp) ;; esac
    choose '同时显示二维码？ 1 否  2 是' 1 '^[12]$'
    if [[ $REPLY == 2 ]]; then args+=(--qr); fi
    run_action link "${args[@]}"
}
submenu() {
    local group=$1 title choice
    while :; do
        case $group in
            node) title='节点  1 列表  2 添加  3 修改  4 删除  5 启用  6 禁用  7 链接' ;;
            user) title='用户  1 列表  2 添加  3 修改 / 协议授权  4 删除  5 启用  6 禁用  7 链接  8 详情' ;;
            stats) traffic_note; title='流量  1 汇总  2 指定用户  3 指定协议  4 实时  5 重置  6 开启  7 关闭' ;;
            reality) title='REALITY  1 检查目标  2 目标 / SNI  3 更换密钥  4 更换 Short ID  5 客户端指纹' ;;
            service) title='服务  1 状态  2 启动  3 停止  4 重启  5 校验  6 开启自启  7 关闭自启' ;;
            core) title='核心  1 本机版本  2 最新稳定版  3 更新  4 回退  5 指定版本' ;;
            backup) title='配置  1 备份  2 列表  3 恢复  4 按路径恢复' ;;
        esac
        say '────────────────────────────────────────────'
        ask "$title  0 返回" 0
        choice=$REPLY
        case $group:$choice in
            *:0) return 0 ;;
            node:1|user:1) run_action "$group" list ;;
            node:2|user:2) run_action "$group" add ;;
            node:3|user:3) run_action "$group" edit ;;
            node:4|user:4) run_action "$group" remove ;;
            node:5|user:5) run_action "$group" enable ;;
            node:6|user:6) run_action "$group" disable ;;
            node:7|user:7) menu_links ;;
            user:8) run_action user show ;;
            stats:1) run_action traffic ;;
            stats:2) ask '用户名'; run_action traffic --user "$REPLY" ;;
            stats:3) pick_kind; run_action traffic --protocol "$KIND" ;;
            stats:4) run_action traffic live ;;
            stats:5) ask '用户名（回车重置全部）'; run_action traffic reset "$REPLY" ;;
            stats:6) run_action traffic enable ;;
            stats:7) run_action traffic disable ;;
            reality:1) run_action reality check ;;
            reality:2) pick_kind; run_action node edit "$KIND" target ;;
            reality:3) run_action reality rotate-key ;;
            reality:4) run_action reality rotate-sid ;;
            reality:5) pick_kind; run_action node edit "$KIND" fp ;;
            service:1) run_action status ;;
            service:2) run_action start ;;
            service:3) run_action stop ;;
            service:4) run_action restart ;;
            service:5) run_action check ;;
            service:6) run_action autostart enable ;;
            service:7) run_action autostart disable ;;
            core:1) run_action version ;;
            core:2) run_action latest ;;
            core:3) run_action update ;;
            core:4) run_action rollback ;;
            core:5) ask '稳定版标签'; run_action update "$REPLY" ;;
            backup:1) run_action backup ;;
            backup:2) run_action backup list ;;
            backup:3) run_action restore ;;
            backup:4) ask '备份绝对路径'; run_action restore "$REPLY" ;;
            *) warn '请输入菜单中的编号。' ;;
        esac
    done
}
main_menu() {
    trap 'printf "\n" >&2; exit 130' INT TERM HUP
    while :; do
        dashboard
        cat >&2 <<'MENU'
────────────────────────────────────────────
  1  安装 / 切换迁移方案     2  节点管理
  3  用户管理                4  查看节点链接
  5  流量统计                6  REALITY 管理
  7  服务管理                8  核心版本
  9  运行日志               10  备份与恢复
 11  更新管理脚本           12  卸载
  0  退出
MENU
        ask '选择' 0
        case $REPLY in
            0) return 0 ;;
            1) if [[ -f $PENDING ]]; then run_action apply; else run_action install; fi ;;
            2) submenu node ;;
            3) submenu user ;;
            4) menu_links ;;
            5) submenu stats ;;
            6) submenu reality ;;
            7) submenu service ;;
            8) submenu core ;;
            9) run_action log ;;
            10) submenu backup ;;
            11) run_action update-script; return 0 ;;
            12) run_action uninstall; return 0 ;;
            *) warn '无效选项。' ;;
        esac
    done
}
