#!/usr/bin/env bash
set -euo pipefail
cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")"
case ${1-} in
  restore|apply|help|install) exec bash ./xray-lite.sh "$@" ;;
  *) exec bash ./xray-lite.sh install "$@" ;;
esac
