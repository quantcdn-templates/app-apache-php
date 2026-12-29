# Apache + PHP Application Template for Quant Cloud

A production-ready Apache HTTP Server with PHP 8.4 template featuring common extensions, MySQL database support, and Quant integration.

## Features

- **Apache HTTP Server** with mod_php for simple single-container deployment
- **PHP 8.4** (default) with versions 7.4, 8.2, 8.3, 8.4 and 8.5 available
- **MySQL 8.4** database with optional integration
- **Quant integration** ready out of the box:
  - Client IP handling via `Quant-Client-IP` header
  - Host header override for `Quant-Orig-Host`
  - SMTP relay support for email delivery
  - UID/GID 1000 mapping for shared filesystem compatibility
- **Logging to stdout/stderr** for Docker best practices
- **Composer** included for PHP dependency management
- **Docker & Docker Compose** for containerization

## Quick Start

### Prerequisites

- Docker and Docker Compose
- Git

### Local Development

For both deployment options, you can develop locally using either Docker Compose or DDEV:

### Option 1: Docker Compose

1. Clone this template:
   ```bash
   git clone <your-repo-url> my-php-app
   cd my-php-app
   ```

2. **Choose PHP version (optional)**
   
   The template uses PHP 8.4 by default. To use a different version, update your docker-compose.yml:
   ```yaml
   services:
     apache-php:
       image: ghcr.io/quantcdn-templates/app-apache-php:7.4  # or 8.2, 8.3, 8.4, 8.5
   ```
   
   **Available versions:**
   - `:7.4` - For legacy applications only (PHP 7.4 is EOL). Built from `Dockerfile.php74`; see [PHP 7.4 (legacy) image](#php-74-legacy-image)
   - `:8.2` - Stable, widely supported
   - `:8.3` - Current stable  
   - `:8.4` - Default
   - `:8.5` - Latest stable
   - `:latest` - Points to PHP 8.4

3. **Add your PHP application**
   
   Place your PHP application files in the `src/` directory. The template includes a simple demo page that shows system information and tests database connectivity.

4. Copy and configure environment variables:
   ```bash
   cp docker-compose.override.yml.example docker-compose.override.yml
   ```
   
   Edit `docker-compose.override.yml` to set your local environment variables.

5. Start the application:
   ```bash
   docker-compose up -d
   ```

6. Access your application at `http://localhost`

7. Rebuild the application:
   ```bash
   docker-compose build --no-cache
   docker-compose up -d
   ```

8. Rebuild the application with a specific PHP 8 version:
   ```bash
   docker-compose build --no-cache --progress=plain --build-arg PHP_VERSION=8.3
   docker-compose up -d
   docker-compose exec apache-php php -v
   ```

   PHP 7.4 builds from its own Dockerfile:
   ```bash
   docker build -f Dockerfile.php74 -t app-apache-php:7.4 .
   ```

### Option 2: DDEV (Recommended for Developers)

1. **Install DDEV**: https://ddev.readthedocs.io/en/stable/users/install/

2. **Start DDEV**:
   ```bash
   ddev start
   ```

3. **Access Site** at the provided DDEV URL

4. **Restart Site**:

   ```bash
   ddev restart
   ```

   Or

   ```bash
   ddev delete -y && ddev start
   ```

DDEV provides additional developer tools. See `.ddev/README.md` for details.

## Configuration

### Environment Variables

Key environment variables you can configure:

#### Database Configuration
- `DB_HOST` - Database host (default: db)
- `DB_PORT` - Database port (default: 3306)
- `DB_DATABASE` - Database name (default: apache_php)
- `DB_USERNAME` - Database username (default: apache_php)
- `DB_PASSWORD` - Database password (default: apache_php)

#### SMTP Configuration
- `QUANT_SMTP_RELAY_ENABLED` - Enable Postfix SMTP relay (default: false)
- `QUANT_SMTP_HOST` - SMTP server hostname
- `QUANT_SMTP_PORT` - SMTP server port (default: 587)
- `QUANT_SMTP_USERNAME` - SMTP authentication username
- `QUANT_SMTP_PASSWORD` - SMTP authentication password
- `QUANT_SMTP_FROM` - From email address
- `QUANT_SMTP_FROM_NAME` - From display name
- `QUANT_SMTP_FROM_DOMAIN` - SMTP domain for configuration
- `QUANT_SMTP_HOSTNAME` - SMTP hostname override

#### PHP Configuration
- `PHP_MEMORY_LIMIT` - Memory limit per script (default: 256M)
- `PHP_UPLOAD_MAX_FILESIZE` - Max upload file size (default: 128M)
- `PHP_POST_MAX_SIZE` - Max POST body size (default: 150M)
- `PHP_MAX_FILE_UPLOADS` - Max simultaneous file uploads (default: 50)
- `PHP_MAX_INPUT_VARS` - Max input variables (default: 3000)
- `PHP_MAX_EXECUTION_TIME` - Max script execution time in seconds (default: 300)
- `PHP_MAX_INPUT_TIME` - Max input parsing time in seconds (default: 300)

#### PHP-FPM (optional, for small containers)
- `PHP_FPM` - Set to 1 to run PHP in a small PHP-FPM pool next to Apache, in the same container (default: 0, mod_php). Static files, idle connections and `/_quant/health` then never wait for a PHP process. Not available in the PHP 7.4 image.
- `PHP_FPM_WORKERS` - Number of PHP processes (default: task memory / 128 MB, from 4 to 64)
- `QUANT_WARMUP` - Load the home page once before the container reports healthy, so that a deploy does not send visitors to a cold PHP cache (default: on with `PHP_FPM=1`, else off; 1 or 0 sets it)
- `QUANT_WARMUP_PATH`, `QUANT_WARMUP_MAX` - Page to load (default: /) and the time limit in seconds (default: 60). After the limit the container reports healthy anyway.

With PHP-FPM, `php_value` and `php_flag` lines in `.htaccess` have no effect. The start script carries over `auto_prepend_file` (the Wordfence firewall loader), and Apache denies PHP files in `wp-content/uploads`. `.user.ini` files are ignored, as with mod_php. If the `.htaccess` in the document root has a `php_value` or `php_flag` line outside an `<IfModule mod_php.c>` block, the container logs a warning and stays on mod_php, because such a line gives a 500 error without it. Check `.htaccess` files in subfolders yourself.

#### OPcache (shared filesystem/network-storage I/O tuning)
- `PHP_OPCACHE_VALIDATE_TIMESTAMPS` - Re-stat cached files for changes (default: 1). Set to 0 on billed network storage (shared filesystem) to eliminate stat traffic; code changes then require an opcache reset — provided by the WordPress reset mu-plugin (see below) for admin-driven changes, or a force-new-deployment.
- `PHP_OPCACHE_REVALIDATE_FREQ` - Seconds between re-stats when validation is on (default: 3600)
- `PHP_OPCACHE_MEMORY` - OPcache shared memory in MB (default: 300)
- `PHP_OPCACHE_MAX_FILES` - Max cached scripts (default: 30000)

`/usr/local/etc/php/opcache-blacklist.txt` lists paths excluded from OPcache (empty in this base image). Stack images that generate PHP at runtime overwrite it — e.g. app-wordpress excludes Wordfence `wflogs` and cache directories — so those files stay correct with validation off.

#### Static asset caching
- `QUANT_STATIC_CACHE` - Emit default Cache-Control/Expires headers for static assets (images/CSS/JS/fonts) so CDN and browsers cache them (default: 1). Only applies when the app doesn't set its own Expires header.
- `QUANT_STATIC_CACHE_TTL` - TTL in seconds for those headers (default: 604800 = 7 days)

WordPress-specific tuning (Wordfence wflogs relocation, the OPcache reset mu-plugin, WordPress OPcache exclusions) lives in the app-wordpress image, not here.

#### Apache
- `DOCUMENT_ROOT` - Override the Apache document root (default: /var/www/html)

### File Storage

The application mounts your local `src/` directory to `/var/www/html` for development. A persistent volume is available at `/var/www/html/data` for application data.

## Development

### PHP Extensions

The following common PHP extensions are pre-installed. Review the "Checking PHP Configuration" section to see all extensions.

- **APCu** - User cache for application-level caching
- **BCMath** - Arbitrary precision mathematics
- **Exif** - Read image metadata (EXIF) from photos
- **GD** - Image processing and manipulation
- **Imagick** - ImageMagick bindings for advanced image processing
- **Intl** - Internationalization utilities for locales, formatting, collation
- **OPcache** - PHP bytecode caching for performance
- **PDO MySQL** - MySQL database connectivity
- **PDO PostgreSQL** - PostgreSQL database connectivity
- **Redis** - Redis client (extension available, no server included)
- **Sockets** - Network socket operations
- **ZIP** - Archive handling

### PHP 7.4 (legacy) image

PHP 7.4 reached end of life in November 2022, and Debian 11, the last Debian release that shipped it, reached end of life in August 2026. The official `php:7.4-apache` image is frozen on Debian 11 with a PHP binary built in 2022, so it no longer receives security fixes of any kind.

The `:7.4` tag is therefore built differently from the PHP 8 tags (`Dockerfile.php74`):

- **Base:** `debian:trixie-slim`, a supported Debian release that receives Debian security updates.
- **PHP:** PHP 7.4 packages from [packages.sury.org](https://deb.sury.org/), which still receive backported security fixes. The repository signing key is pinned by SHA-256, and apt takes only the PHP packages from it (`php74/apt/sury-php.pref`); every other package comes from Debian.
- **Compatibility:** the image keeps the official image's layout, so images built `FROM` it work unchanged:
  - one ini directory for Apache and the CLI, `/usr/local/etc/php/conf.d`, and no `php.ini` unless you add one to `$PHP_INI_DIR`
  - `docker-php-ext-install`, `docker-php-ext-enable` and `docker-php-ext-configure`: these install the matching `php7.4-*` package (for example `docker-php-ext-install soap ldap`). Build flags such as `-j4` or `--with-freetype` are accepted and ignored, and an unknown extension fails the build.
  - `docker-php-entrypoint`, `apache2-foreground` and `/usr/local/bin/php`
- **Differences to be aware of:**
  - Extensions come from packages, so there are no `-dev` libraries, `phpize` or `pecl` in the image. Most `-dev` package names used for PHP 8 builds are unnecessary here; install extensions with `docker-php-ext-install <name>` instead.
  - Debian trixie has no `/etc/apt/sources.list`. Do not edit apt sources in a downstream Dockerfile.
  - `pcntl` is always available on the CLI (it is compiled into Debian's CLI binary).

`tests/php74/run-tests.sh <image>` checks this parity and runs in CI for the 7.4 build.

Use this image only for sites that cannot move to PHP 8.

### Using Composer

Install PHP packages using Composer:

**Docker Compose**
```bash
docker-compose exec apache-php composer require vendor/package
```

**DDEV**
```bash
ddev composer require vendor/package
```

### Database Access

Access the MySQL database directly:

**Docker Compose**
```bash
docker-compose exec db mysql -u apache_php -p apache_php
```

**DDEV**
```bash
ddev mysql -u apache_php -p apache_php
```

### Logs


View application logs:

**Docker Compose**
```bash
docker-compose logs -f apache-php
```

**DDEV**
```bash
ddev logs -s web -f
```

View database logs:

**Docker Compose**
```bash
docker-compose logs -f db
```

**DDEV**
```bash
ddev logs -s db -f
```

## Application Structure

```
app-apache-php/
├── src/                    # Your PHP application files (mounted at /var/www/html)
│   └── index.php          # Demo page with system info
├── quant/                 # Quant integration files
│   ├── entrypoints/       # Startup scripts
│   ├── php.ini.d/         # PHP configuration
│   ├── entrypoints.sh     # Main entrypoint script
│   └── meta.json          # Template metadata
├── Dockerfile             # Container definition
├── docker-compose.yml     # Service orchestration
└── README.md              # This file
```

## Examples

### Simple PHP Application

Create `src/hello.php`:

```php
<?php
echo "<h1>Hello from Apache + PHP!</h1>";
echo "<p>Current time: " . date('Y-m-d H:i:s') . "</p>";
```

### Database Connection

Create `src/db-test.php`:

```php
<?php
try {
    $host = $_ENV['DB_HOST'] ?? 'db';
    $dbname = $_ENV['DB_DATABASE'] ?? 'apache_php';
    $username = $_ENV['DB_USERNAME'] ?? 'apache_php';
    $password = $_ENV['DB_PASSWORD'] ?? 'apache_php';
    
    $pdo = new PDO("mysql:host=$host;dbname=$dbname", $username, $password);
    echo "Database connection successful!";
} catch (PDOException $e) {
    echo "Connection failed: " . $e->getMessage();
}
```

### Using Environment Variables

```php
<?php
// Database configuration
$dbHost = $_ENV['DB_HOST'] ?? 'localhost';
$dbName = $_ENV['DB_DATABASE'] ?? 'myapp';

// SMTP configuration  
$smtpHost = $_ENV['QUANT_SMTP_HOST'] ?? '';
$smtpFrom = $_ENV['QUANT_SMTP_FROM'] ?? '';

echo "Database: $dbHost/$dbName<br>";
echo "SMTP Host: " . ($smtpHost ?: 'Not configured');
```

## Deployment

This template is designed to work seamlessly with Quant's deployment platform. The Docker container includes all necessary configurations for production deployment.

### Deploying to Quant Cloud

When you fork this repository, you can use the included GitHub Actions workflow to automatically build and deploy your application to Quant Cloud:

1. **Fork this repository** to your GitHub account
2. **Set up GitHub secrets** in your forked repository:
   - `QUANT_API_KEY` - Your Quant Cloud API key
   - `QUANT_ORGANIZATION` - Your Quant organization ID
   - `QUANT_APPLICATION` - Your Quant application ID
3. **Push to branches**:
   - Push to `develop` → deploys to staging environment
   - Push to `main` → deploys to production environment
   - Create tags → deploys tagged versions
4. **Remove the CI pipeline** that builds public images:
   - Delete `.github/workflows/ci.yml` (only relevant for Quant built public images)
5. **Configure Quant Cloud application** to use your private images:
   - Ensure your application configuration in Quant Cloud is set to use the internal image source

The workflow will automatically build your Docker image and deploy it to your Quant Cloud application.

### Key Production Features

1. **Optimized Dockerfile**: Efficient layer caching and minimal image size
2. **Security**: Proper file permissions and security headers
3. **Performance**: OPcache enabled, optimized Apache configuration
4. **Logging**: All logs directed to stdout/stderr for container logging
5. **Health Checks**: Built-in HTTP health check endpoint

## Troubleshooting

### Database Connection Issues

1. Ensure the database container is running:

   **Docker Compose**
   ```bash
   docker-compose ps
   ```
   
   **DDEV**
   ```bash
   ddev describe
   ```

2. Check database logs:

   **Docker Compose**
   ```bash
   docker-compose logs db
   ```

   **DDEV**
   ```bash
   ddev logs -s db
   ```

3. Verify database credentials in your environment configuration.

### File Permission Issues

If you encounter file permission issues with mounted volumes:

**Docker Compose**
```bash
docker-compose exec apache-php chown -R www-data:www-data /var/www/html
```

**DDEV**
```bash
ddev exec chown -R www-data:www-data /var/www/html
```

### Checking PHP Configuration

View PHP configuration:

**Docker Compose**
```bash
docker-compose exec apache-php php -i
```
**DDEV**
```bash
ddev exec php -i
```

View loaded extensions:

**Docker Compose**
```bash
docker-compose exec apache-php php -m
```

**DDEV**
```bash
ddev exec php -m
```

## Contributing

1. Fork the repository
2. Create a feature branch
3. Make your changes
4. Test with both local development and Quant Cloud deployment
5. Submit a pull request

## Reporting a Vulnerability

Please email security@quantcdn.io with details. Do not open a public issue for security vulnerabilities.

## License

This template is released under the MIT License. See LICENSE file for details.

## Support

For issues and questions:
- GitHub Issues: [Create an issue](https://github.com/quantcdn-templates/app-apache-php/issues)
- Documentation: [Quant Cloud Documentation](https://docs.quantcdn.io/)
