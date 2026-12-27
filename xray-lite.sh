#!/usr/bin/env bash
set +x
set -Eeuo pipefail
umask 077
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
export LC_ALL=C.UTF-8
unset BASH_ENV CDPATH ENV
ENTRY=$(readlink -f -- "${BASH_SOURCE[0]}")
ROOT=${ENTRY%/*}
source "$ROOT/release.sh"
for module in common reality config service inbound user share traffic backup update install menu; do
    # shellcheck disable=SC1090
    source "$ROOT/lib/$module.sh"
done

main() {
    case ${1-} in
        -h|--help|help) help_text; return ;;
        version) show_version; return ;;
    esac
    (( EUID == 0 )) || die '请使用 root 或 sudo 执行。'
    case ${1-} in
        ''|menu) main_menu; return ;;
        install|restore|apply) check_platform; dependencies ;;
        *) need_commands ;;
    esac
    begin_operation "$@"
    case $1 in
        install) shift; install_flow "$@" ;;
        restore) restore_backup "${2-}" ;;
        apply) apply_pending ;;
        update-script) upgrade_manager "${2-}" "${3-}" ;;
        uninstall) uninstall "${2-}" ;;
        backup) backups "${2-}" ;;
        status) dashboard ;;
        latest) release_info latest; printf '%s\n' "$TAG" ;;
        *)
            require_install
            case $1 in
                start|stop|restart|autostart) service_command "$@" ;;
                log) journalctl -u xray.service -n 80 --no-pager ;;
                update|rollback) change_core "$@" ;;
                check) check_install ;;
                node) shift; node_command "$@" ;;
                user) shift; user_command "$@" ;;
                reality) shift; reality_command "$@" ;;
                link) shift; share_command "$@" ;;
                traffic) shift; traffic_command "$@" ;;
                *) die '未知命令。请查看 xl help。' ;;
            esac ;;
    esac
}
main "$@"
