#!/usr/bin/env bash
# 실행 파일이 네트워크 API를 하나도 가져다 쓰지 않는지 확인함 (가져다 쓴 심볼 목록 기준).
set -euo pipefail
bin=${1:?usage: check_no_network.sh BINARY}
hits=$(nm -u "$bin" | grep -E 'URLSession|NSURLConnection|CFNetwork|CFSocket|CFStream|_socket$|_connect$|_sendto$|_getaddrinfo$|nw_|SCNetwork|WebKit|NSURLRequest|NSURLDownload' || true)
if [ -n "$hits" ]; then
    echo "network symbols found:" >&2
    echo "$hits" >&2
    exit 1
fi
echo "no network symbols in $(basename "$bin") ($(nm -u "$bin" | wc -l | tr -d ' ') imports checked)"
