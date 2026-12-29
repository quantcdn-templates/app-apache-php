#!/usr/bin/env bash
# The single-quoted commands run inside the container (SC2016).
# shellcheck disable=SC2016
#
# Checks the PHP_FPM option: off changes nothing, on serves through PHP-FPM.
# Usage: tests/php-fpm.sh <image>
set -uo pipefail
IMAGE=${1:?usage: $0 <image>}
FAILS=0
CID=""
trap '[ -z "$CID" ] || docker rm -f "$CID" >/dev/null 2>&1' EXIT

is() { # is <name> <actual> <expected>
  if [ "$2" = "$3" ]; then echo "PASS  $1"; else echo "FAIL  $1 -> '$2', expected '$3'"; FAILS=$((FAILS + 1)); fi
}
in_c() { docker exec "$CID" sh -c "$1" 2>/dev/null; }
code() { in_c "curl -s -o /dev/null -m 10 -w '%{http_code}' http://localhost$1"; }

start() { # start <PHP_FPM value> [extra .htaccess line]
  [ -z "$CID" ] || docker rm -f "$CID" >/dev/null
  CID=$(docker run -d -e PHP_FPM="$1" -e EXTRA="${2:-}" --entrypoint bash "$IMAGE" -c '
    mkdir -p wp-content/uploads
    echo "<?php echo php_sapi_name(), \" \", \$_SERVER[\"HTTP_AUTHORIZATION\"] ?? \"none\";" > t.php
    echo "<?php sleep(3); echo \"slow ok\";" > slow.php
    echo "<?php header(\"X-Prepend: yes\");" > waf.php
    cp t.php wp-content/uploads/t.php
    printf "<IfModule mod_php.c>\nphp_value auto_prepend_file \"/var/www/html/waf.php\"\n</IfModule>\n" > .htaccess
    echo "$EXTRA" >> .htaccess
    echo "memory_limit=77M" > .user.ini
    echo "<?php echo ini_get(\"memory_limit\");" > mem.php
    for s in /quant-entrypoint.d/*.sh; do "$s" >/dev/null 2>&1; done
    exec docker-php-entrypoint apache2-foreground')
  for _ in $(seq 30); do [ "$(code /_quant/health)" = 200 ] && return; sleep 1; done
}

common() { # common <mode> <sapi> <Authorization header PHP sees without a rewrite rule>
  is "$1: PHP runs with $2" "$(in_c 'curl -s -H "Authorization: Basic abc" http://localhost/t.php')" "$2 $3"
  is "$1: auto_prepend_file from .htaccess" "$(in_c 'curl -s -D - -o /dev/null http://localhost/t.php | grep -c X-Prepend')" 1
  is "$1: missing PHP file" "$(code /missing.php)" 404
  docker exec "$CID" curl -s http://localhost/slow.php > /tmp/slow.$$ &
  local req=$!; sleep 1
  docker stop -t 20 "$CID" >/dev/null; wait "$req"
  is "$1: a stop completes the open request" "$(cat /tmp/slow.$$)" "slow ok"
  is "$1: exit code after a stop" "$(docker inspect -f '{{.State.ExitCode}}' "$CID")" 0
  rm -f /tmp/slow.$$
}

start 0
is "off: no PHP-FPM process" "$(in_c 'pgrep -c php-fpm')" 0
common off apache2handler none

start 1
is "on: PHP is blocked in wp-content/uploads" "$(code /wp-content/uploads/t.php)" 403
is "on: .user.ini files have no effect, as with mod_php" "$(in_c 'curl -s http://localhost/mem.php | grep -c 77M')" 0
common on fpm-fcgi "Basic abc"

start 1 "php_value memory_limit 99M"
is "on: an unguarded php_value line keeps mod_php" "$(in_c 'curl -s http://localhost/mem.php')" 99M

lb() { in_c "curl -s -o /dev/null -m 5 -A ELB-HealthChecker/2.0 -w '%{http_code}' http://localhost$1"; }
start 0
is "off: no warm-up" "$(lb /_quant/health)" 200
in_c 'touch /run/quant-warming'
is "warm-up: the load balancer gets 503 on the health path" "$(lb /_quant/health)" 503
is "warm-up: the load balancer gets 503 on a page" "$(lb /t.php)" 503
is "warm-up: a visitor gets the page" "$(code /t.php)" 200

start 1
for _ in $(seq 20); do [ "$(lb /_quant/health)" = 200 ] && break; sleep 0.5; done
is "on: healthy after the warm-up" "$(lb /_quant/health)" 200
is "on: the warm-up ran" "$(docker logs "$CID" 2>&1 | grep -c 'Warm-up: status')" 1

start 1
in_c 'pkill -KILL -o php-fpm'
sleep 3
is "on: the container stops when PHP-FPM stops" "$(docker inspect -f '{{.State.Status}}' "$CID")" exited

[ "$FAILS" -eq 0 ] || { echo "$FAILS check(s) failed"; exit 1; }
