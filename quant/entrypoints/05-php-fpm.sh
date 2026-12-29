#!/bin/bash
# PHP_FPM=1 runs PHP in a small PHP-FPM pool next to Apache, in the same container.
# Apache then answers static files, idle connections and /_quant/health without a PHP worker.
# Any other value keeps mod_php and changes nothing.
#
#   PHP_FPM_WORKERS  PHP processes (default: task memory / 128 MB, from 4 to 64)
[ "${PHP_FPM:-0}" = "1" ] || exit 0

if ! command -v php-fpm >/dev/null 2>&1; then
    echo "⚠️  PHP_FPM=1 ignored: this image has no php-fpm" >&2
    exit 0
fi

default_workers() {
    local mb n
    mb="$(curl -fsS -m 2 "${ECS_CONTAINER_METADATA_URI_V4:-http://127.0.0.1:9}/task" 2>/dev/null \
        | php -r 'echo (int) (json_decode(stream_get_contents(STDIN), true)["Limits"]["Memory"] ?? 0);')"
    n=$(( ${mb:-0} / 128 ))
    [ "$n" -ge 4 ] || n=4
    [ "$n" -le 64 ] || n=64
    echo "$n"
}

WORKERS="${PHP_FPM_WORKERS:-}"
[[ "$WORKERS" =~ ^[1-9][0-9]{0,2}$ ]] || WORKERS="$(default_workers)"
SPARE=$(( WORKERS < 3 ? WORKERS : 3 ))

# PHP-FPM ignores php_value lines in .htaccess. Keep the one that matters: the Wordfence firewall loader.
HTACCESS="${DOCUMENT_ROOT:-/var/www/html}/.htaccess"
PREPEND="$(sed -nE "s/^[[:space:]]*php_value[[:space:]]+auto_prepend_file[[:space:]]+['\"]?([^'\"]+)['\"]?[[:space:]]*$/\1/p" "$HTACCESS" 2>/dev/null | head -1)"
[ -f "$PREPEND" ] || PREPEND=""

cat > /usr/local/etc/php-fpm.conf <<EOF2
[global]
error_log = /proc/self/fd/2
[www]
user = www-data
group = www-data
listen = /run/php-fpm.sock
listen.owner = www-data
listen.group = www-data
pm = dynamic
pm.max_children = ${WORKERS}
pm.start_servers = $(( SPARE < 2 ? SPARE : 2 ))
pm.min_spare_servers = 1
pm.max_spare_servers = ${SPARE}
pm.max_requests = 500
clear_env = no
catch_workers_output = yes
decorate_workers_output = no
${PREPEND:+php_value[auto_prepend_file] = ${PREPEND}}
EOF2

a2dismod -q -f php mpm_prefork >/dev/null
a2enmod -q mpm_event proxy_fcgi setenvif >/dev/null
a2enconf -q quant-php-fpm >/dev/null
echo "✅ PHP-FPM: ${WORKERS} workers${PREPEND:+, firewall loader ${PREPEND}}"
