ARG PHP_VERSION=8.4
ARG DEBIAN_VERSION=trixie
# PHP 8.2+ on the official images. PHP 7.4 builds from Dockerfile.php74.
FROM php:${PHP_VERSION}-fpm-${DEBIAN_VERSION} AS fpm
RUN php -r 'echo PHP_VERSION;' > /php-fpm-version

FROM php:${PHP_VERSION}-apache-${DEBIAN_VERSION}

# Update system packages for security
RUN set -ex; \
    apt-get update && \
    # Preconfigure postfix to avoid interactive prompts
    echo "postfix postfix/main_mailer_type select Internet Site" | debconf-set-selections && \
    echo "postfix postfix/mailname string localhost" | debconf-set-selections && \
    apt-get upgrade -y && \
    apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        default-mysql-client \
        gettext \
        ghostscript \
        gosu \
        libfreetype6-dev \
        libicu-dev \
        libjpeg-dev \
        libmagickwand-dev \
        libpng-dev \
        libpq-dev \
        libsasl2-modules \
        libwebp-dev \
        libzip-dev \
        openssl \
        postfix \
        unzip \
    && \
    # Install AVIF headers only for PHP >= 8.1 where we enable AVIF in GD (allow failure on unsupported arches/repos)
    if php -r 'exit(PHP_VERSION_ID >= 80100 ? 0 : 1);'; then \
        apt-get install -y --no-install-recommends libavif-dev || echo "libavif-dev not available; continuing without AVIF"; \
    fi; \
    \
    # Configure and install PHP extensions
    if php -r 'exit(PHP_VERSION_ID >= 80100 ? 0 : 1);' && dpkg -s libavif-dev >/dev/null 2>&1; then \
        GD_CONFIGURE_OPTIONS="--with-avif --with-freetype --with-jpeg=/usr --with-webp"; \
    else \
        GD_CONFIGURE_OPTIONS="--with-freetype --with-jpeg=/usr --with-webp"; \
    fi; \
    # PHP 8.5+ compiles OPcache into the binary; installing it as an extension fails.
    if php -r 'exit(PHP_VERSION_ID >= 80500 ? 0 : 1);'; then \
        OPCACHE_EXT=""; \
    else \
        OPCACHE_EXT="opcache"; \
    fi; \
    docker-php-ext-configure gd $GD_CONFIGURE_OPTIONS \
    && \
    docker-php-ext-install -j "$(nproc)" \
        bcmath \
        exif \
        gd \
        intl \
        mysqli \
        $OPCACHE_EXT \
        pdo_mysql \
        pdo_pgsql \
        sockets \
        zip \
    && \
    # Install PECL extensions (pin imagick on older PHP). pecl.php.net can answer a download with HTTP 500
    # under load (2026-12-17, PHP security release day: apcu failed in 4 builds while imagick and redis
    # worked). pecl install does not fail the whole list for one bad download, so retry until all three
    # extension files exist, up to 5 tries with a growing pause.
    if php -r 'exit(PHP_VERSION_ID < 80000 ? 0 : 1);'; then PECL_EXTS="apcu imagick-3.7.0 redis"; else PECL_EXTS="apcu imagick redis"; fi; \
    if command -v pecl >/dev/null 2>&1; then \
        extDir="$(php -r 'echo ini_get("extension_dir");')"; \
        for try in 1 2 3 4 5; do \
            pecl install -o -f $PECL_EXTS || true; \
            if [ -f "$extDir/apcu.so" ] && [ -f "$extDir/imagick.so" ] && [ -f "$extDir/redis.so" ]; then break; fi; \
            echo "PECL extensions incomplete after try $try; retrying"; sleep $((try * 15)); \
        done; \
    else \
        # PHP 8.6+ images ship without PEAR/pecl: build the same PECL releases from source.
        docker-php-source extract; \
        for ext in apcu imagick redis; do \
            mkdir -p "/usr/src/php/ext/$ext"; \
            curl -fsSL --retry 5 --retry-all-errors --retry-delay 15 "https://pecl.php.net/get/$ext" | tar -xz --strip-components=1 -C "/usr/src/php/ext/$ext"; \
        done; \
        docker-php-ext-install -j "$(nproc)" apcu imagick redis; \
        docker-php-source delete; \
    fi; \
    docker-php-ext-enable apcu imagick redis && \
    rm -rf /tmp/pear && \
    # Install managed database CA certificates
    mkdir -p /tmp/rds-certs && \
    curl -fsSL "https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem" \
         -o /tmp/rds-certs/rds-ca-cert-bundle.pem && \
    mkdir -p /opt/rds-ca-certs && \
    cp /tmp/rds-certs/rds-ca-cert-bundle.pem /opt/rds-ca-certs/rds-ca-cert-bundle.pem && \
    cp /tmp/rds-certs/rds-ca-cert-bundle.pem /usr/local/share/ca-certificates/rds-ca-cert-bundle.crt && \
    update-ca-certificates && \
    rm -rf /tmp/rds-certs && \
    echo "Managed database CA certificates installed successfully" && \
    # Clean up
    rm -rf /var/lib/apt/lists/* && \
    # Enable Apache modules
    a2enmod expires headers remoteip rewrite && \
    # Add Quant-Client-IP header to existing remoteip configuration
    echo 'RemoteIPHeader Quant-Client-IP' >> /etc/apache2/conf-available/remoteip.conf && \
    a2enconf remoteip && \
    # Verify extensions work correctly
    out="$(php -r 'exit(0);')"; \
    [ -z "$out" ]; \
    err="$(php -r 'exit(0);' 3>&1 1>&2 2>&3)"; \
    [ -z "$err" ]; \
    \
    extDir="$(php -r 'echo ini_get("extension_dir");')"; \
    [ -d "$extDir" ]; \
    # Clean up build dependencies
    savedAptMark="$(apt-mark showmanual)"; \
    apt-mark auto '.*' > /dev/null; \
    if [ -n "$savedAptMark" ]; then apt-mark manual $savedAptMark; fi; \
    ldd "$extDir"/*.so \
      | awk '/=>/ { so = $(NF-1); if (index(so, "/usr/local/") == 1) { next }; gsub("^/(usr/)?", "", so); printf "*%s\n", so }' \
      | sort -u \
      | xargs -r dpkg-query --search \
      | cut -d: -f1 \
      | sort -u \
      | xargs -rt apt-mark manual; \
    \
    apt-get purge -y --auto-remove -o APT::AutoRemove::RecommendsImportant=false || true; \
    rm -rf /var/lib/apt/lists/*; \
    \
    ! { ldd "$extDir"/*.so | grep 'not found'; }; \
    # Check for PHP extension loading errors
    err="$(php --version 3>&1 1>&2 2>&3)"; \
    [ -z "$err" ] && \
    # Fail the build if any critical component is missing. A failure earlier in
    # the && chain (e.g. a pecl.php.net outage) can short-circuit it WITHOUT
    # aborting under set -e (bash does not exit on a non-final command in a &&
    # list), after which the ;-separated checks above can still exit 0 and
    # publish a partial image. This guard makes any such partial build fail.
    test -e /etc/apache2/mods-enabled/rewrite.load && \
    php -m | grep -qix apcu && php -m | grep -qix imagick && php -m | grep -qix redis && \
    test -f /opt/rds-ca-certs/rds-ca-cert-bundle.pem

# Re-apply Debian security updates on every build so the image never ships
# with pending updates (the same pattern as Dockerfile.php74). Without this,
# the install layer above is served from the CI layer cache whenever its key
# is unchanged, its apt-get update/upgrade never re-runs, and published tags
# keep shipping package versions that Debian has already fixed (2026-12-02:
# :latest shipped libzstd1 1.5.7+dfsg-1 while deb13u1 was available).
# CACHEBUST changes per CI run (already passed as a build-arg by ci.yml) to
# invalidate just this layer; the install layer stays cached.
ARG CACHEBUST=unset
RUN set -eux; \
    echo "cachebust=${CACHEBUST}"; \
    apt-get update; \
    apt-get upgrade -y; \
    rm -rf /var/lib/apt/lists/*

# Remap www-data to UID/GID 1000 to match shared filesystem access points
RUN groupmod -g 1000 www-data && \
    usermod -u 1000 -g 1000 www-data && \
    # Fix ownership of existing www-data files after UID/GID change
    find / -user 33 -exec chown www-data {} \; 2>/dev/null || true && \
    find / -group 33 -exec chgrp www-data {} \; 2>/dev/null || true && \
    # Configure Apache to log to stdout/stderr 
    sed -i 's/ErrorLog .*/ErrorLog \/dev\/stderr/' /etc/apache2/apache2.conf && \
    sed -i 's/CustomLog .*/CustomLog \/dev\/stdout combined/' /etc/apache2/sites-available/000-default.conf && \
    sed -i 's!ErrorLog.*!ErrorLog /dev/stderr!' /etc/apache2/sites-available/000-default.conf && \
    # Create symlinks for log files to ensure they work even if config is reset at runtime
    rm -f /var/log/apache2/error.log /var/log/apache2/access.log && \
    ln -s /dev/stderr /var/log/apache2/error.log && \
    ln -s /dev/stdout /var/log/apache2/access.log && \
    # Disable the other-vhosts-access-log configuration that causes permission issues
    a2disconf other-vhosts-access-log || true && \
    # Ensure Apache run directory exists and has correct permissions
    mkdir -p /var/run/apache2 && \
    chown -R www-data:www-data /var/run/apache2

# PHP configuration is handled via quant/php.ini.d/ files:
# - 96-memory.ini - Memory limits
# - 97-opcache.ini - OPcache configuration
# - 98-upload-limits.ini - Upload/POST limits  
# - 99-quant-logging.ini - Error reporting and logging

# Fix LogFormat for proper client IP logging
RUN find /etc/apache2 -type f -name '*.conf' -exec sed -ri 's/([[:space:]]*LogFormat[[:space:]]+"[^"]*)%h([^"]*")/\1%a\2/g' '{}' +

# Quant Host header override (VirtualHost include approach)
RUN cat <<'EOF' > /etc/apache2/conf-available/quant-host-snippet.conf
<IfModule mod_rewrite.c>
    RewriteEngine On
    # Priority 1: Check HTTP header Quant-Orig-Host (only accept well-formed hosts)
    RewriteCond %{HTTP:Quant-Orig-Host} ^([A-Za-z0-9.-]+(?::[0-9]+)?)$ [NC]
    RewriteRule ^ - [E=QUANT_HOST:%1]
    # Priority 2: If header not set, check env var QUANT_ORIG_HOST
    RewriteCond %{ENV:QUANT_HOST} ^$
    RewriteCond %{ENV:QUANT_ORIG_HOST} ^([A-Za-z0-9.-]+(?::[0-9]+)?)$ [NC]
    RewriteRule ^ - [E=QUANT_HOST:%1]
</IfModule>
# Only override Host header if QUANT_HOST was set by one of the rules above
RequestHeader set Host "%{QUANT_HOST}e" env=QUANT_HOST
EOF

RUN a2enconf quant-host-snippet

# Static health endpoint for load balancer checks (/_quant/health), served without PHP or the docroot
# Optional PHP-FPM (PHP_FPM=1), off by default. The build stops if its version differs from the PHP of this image.
COPY --from=fpm /usr/local/sbin/php-fpm /usr/local/sbin/php-fpm
COPY quant/apache/quant-php-fpm.conf /etc/apache2/conf-available/quant-php-fpm.conf
COPY --from=fpm /php-fpm-version /tmp/php-fpm-version
RUN [ "$(cat /tmp/php-fpm-version)" = "$(php -r 'echo PHP_VERSION;')" ] && rm /tmp/php-fpm-version && \
    mv /usr/local/bin/apache2-foreground /usr/local/bin/apache2-foreground-original
COPY quant/bin/apache2-foreground quant/bin/quant-warmup /usr/local/bin/
COPY quant/apache/quant-warmup.conf /etc/apache2/conf-available/quant-warmup.conf
RUN a2enconf quant-warmup
COPY quant/apache/quant-health.conf /etc/apache2/conf-available/quant-health.conf
RUN mkdir -p /usr/local/share/quant && echo ok > /usr/local/share/quant/health.txt && a2enconf quant-health

RUN sed -i '/DocumentRoot \/var\/www\/html/a\\n\t# Quant Host header override\n\tIncludeOptional /etc/apache2/conf-enabled/quant-host-snippet.conf' /etc/apache2/sites-available/000-default.conf

# Install Composer for PHP dependency management
COPY --from=composer:2 /usr/bin/composer /usr/local/bin/

# Strip SUID/SGID bits from all binaries (CIS 4.8)
# Exception: /usr/sbin/postdrop keeps its setgid(postdrop) bit — it is Postfix's
# required submission path. Without it, PHP mail() fails with
# "mail_queue_enter: create file maildrop/...: No such file or directory" and
# callers that retry (e.g. Drupal cron queue workers) hang indefinitely.
# This must be baked into the image: cron/exec tasks skip /quant-entrypoint.d
# (the platform wrapper sets QUANT_EXEC_ENV for one-off commands), so a runtime
# entrypoint script cannot repair it in those paths.
RUN find / -perm /6000 -type f ! -path /usr/sbin/postdrop -exec chmod a-s {} + 2>/dev/null || true && \
    # Ensure the Postfix queue dirs exist with correct ownership/modes so mail()
    # works in every execution path (web, cron, exec) with no runtime setup.
    mkdir -p /var/spool/postfix/maildrop /var/spool/postfix/public /var/spool/postfix/pid && \
    chown -R postfix:postdrop /var/spool/postfix/maildrop /var/spool/postfix/public && \
    chown -R root:root /var/spool/postfix/pid && \
    chmod 730 /var/spool/postfix/maildrop && \
    chmod 710 /var/spool/postfix/public && \
    chmod 755 /var/spool/postfix/pid && \
    chgrp postdrop /usr/sbin/postdrop && \
    chmod 2755 /usr/sbin/postdrop

# Include Quant config include (includes document root configuration)
COPY quant/entrypoints/ /quant-entrypoint.d/
RUN chmod +x /quant-entrypoint.d/*

# Copy custom entrypoint for local development testing
COPY quant/docker-entrypoint.sh /usr/local/bin/docker-entrypoint.sh
RUN chmod +x /usr/local/bin/docker-entrypoint.sh

# Copy Quant PHP configuration files (allows users to add custom PHP configs)
COPY quant/php.ini.d/* /usr/local/etc/php/conf.d/

# OPcache exclusion list hook: empty here; stack images (e.g. app-wordpress)
# overwrite it with their runtime-generated-PHP paths
COPY quant/opcache-blacklist.txt /usr/local/etc/php/opcache-blacklist.txt

# Set working directory
WORKDIR /var/www/html

# Copy default source files to template location (for copying when /var/www/html is mounted)
COPY src/ /opt/default-src/

# Copy application source code
COPY src/ /var/www/html/

# Set proper permissions
RUN chown -R www-data:www-data /var/www/html

# Health check for container orchestration (CIS 4.6)
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  CMD curl -fsS -o /dev/null http://localhost:80/ || exit 1

# Expose port
EXPOSE 80

# Use Quant entrypoints with standard Apache entrypoint
ENTRYPOINT ["docker-php-entrypoint"]
CMD ["apache2-foreground"] 
