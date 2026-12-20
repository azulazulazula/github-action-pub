#!/bin/sh
set -eu

case "$MESSAGE" in
  Start|Hello|Bye|NoHttp|8080) ;;
  *) printf 'Unsupported message: %s\n' "$MESSAGE" >&2; exit 1 ;;
esac

port=80
http_target='path=/'
if [ "$MESSAGE" = 8080 ]; then
  port=8080
  http_target='path=/ port=8080'
  printf '%s\n' 'server { listen 8080; root /usr/share/nginx/html; }' > /etc/nginx/conf.d/default.conf
fi

log_tcp() {
  if nc -z -w 2 127.0.0.1 "$1" >/dev/null 2>&1; then
    printf 'tcp_check port=%s result=ok\n' "$1"
  else
    printf 'tcp_check port=%s result=failed\n' "$1"
  fi
}

log_health() {
  if [ "$port" = 8080 ]; then
    log_tcp 80
  fi
  log_tcp "$port"
  if status=$(curl --silent --max-time 3 --output /dev/null --write-out '%{http_code}' "http://127.0.0.1:$port/"); then
    case "$status" in
      2[0-9][0-9]|3[0-9][0-9]) printf 'http_check %s status=%s result=ok\n' "$http_target" "$status" ;;
      *) printf 'http_check %s status=%s result=failed\n' "$http_target" "$status" ;;
    esac
  else
    code=$?
    printf 'http_check %s status=%s result=failed curl_exit=%s\n' "$http_target" "${status:-000}" "$code"
  fi
}

printf '%s\n' "$MESSAGE" > /usr/share/nginx/html/index.html
printf '%s\n' "$MESSAGE"
(
  while sleep 60; do
    printf '%s\n' "$MESSAGE"
  done
) &
(
  sleep 1
  log_health
  while sleep 60; do
    log_health
  done
) &

if [ "$MESSAGE" = NoHttp ]; then
  exec socat TCP-LISTEN:80,reuseaddr,fork EXEC:/bin/true
fi

exec nginx -g 'daemon off;'
