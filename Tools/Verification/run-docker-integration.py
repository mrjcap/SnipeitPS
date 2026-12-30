#!/usr/bin/env python3
"""
Ephemeral Docker integration test runner for SnipeitPS.

Launches isolated MariaDB + snipe/snipe-it containers behind a local raw-TCP
TLS proxy signed by a temporary CA, runs run-integration-tests.ps1 over strict
HTTPS, writes a non-secret JSON summary if requested, and tears down all
containers, network, proxy threads, and certificates unconditionally.
"""

import argparse
import base64
import json
import os
import secrets
import shutil
import signal
import socket
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
SYSTEM_CA_TARGET = Path("/usr/local/share/ca-certificates/snipeit-ci-integration.crt")

BOOTSTRAP_PHP = r"""
<?php
require '/var/www/html/vendor/autoload.php';
$app = require '/var/www/html/bootstrap/app.php';
$kernel = $app->make(Illuminate\Contracts\Console\Kernel::class);
$kernel->bootstrap();

use App\Models\Setting;
use App\Models\User;
use Laravel\Passport\ClientRepository;

function must_save($model, $label) {
    if (!$model->save()) {
        $errs = method_exists($model, 'getErrors') ? $model->getErrors()->toArray() : ['save returned false'];
        fwrite(STDERR, "Failed saving {$label}: " . json_encode($errs) . "\n");
        exit(1);
    }
}

$setting = Setting::first();
if (!$setting) {
    $setting = new Setting();
    $setting->site_name = 'SnipeitPS Integration';
    $setting->brand = 1;
    $setting->pwd_secure_min = 8;
    $setting->per_page = 50;
    $setting->default_currency = 'USD';
    $setting->locale = 'en-US';
    $setting->full_multiple_companies_support = 0;
}
$setting->label2_enable = 1;
$setting->label2_template = 'DefaultLabel';
$setting->labels_per_page = 30;
$setting->labels_width = 2.625;
$setting->labels_height = 1;
$setting->labels_pmargin_left = 0.21975;
$setting->labels_pmargin_right = 0.21975;
$setting->labels_pmargin_top = 0.5;
$setting->labels_pmargin_bottom = 0.5;
$setting->labels_display_bgutter = 0.07;
$setting->labels_display_sgutter = 0.05;
$setting->labels_fontsize = 9;
$setting->labels_pagewidth = 8.5;
$setting->labels_pageheight = 11;
$setting->labels_display_name = 1;
$setting->labels_display_serial = 1;
$setting->labels_display_tag = 1;
must_save($setting, 'Setting');
Setting::$_cache = $setting;
\Illuminate\Support\Facades\Cache::flush();

$user = User::where('username', 'admin')->first();
if (!$user) {
    $user = new User();
    $user->first_name = 'Admin';
    $user->last_name = 'User';
    $user->username = 'admin';
    $user->email = 'admin@example.com';
    $user->password = bcrypt(bin2hex(random_bytes(16)));
    $user->activated = 1;
    $user->permissions = json_encode(['superuser' => '1']);
    must_save($user, 'User');
} else {
    $user->activated = 1;
    $user->permissions = json_encode(['superuser' => '1']);
    must_save($user, 'User');
}

$clients = new ClientRepository();
try {
    if (method_exists($clients, 'personalAccessClient')) {
        $clients->personalAccessClient('users');
    } elseif (\Illuminate\Support\Facades\Schema::hasTable('oauth_personal_access_clients') && \DB::table('oauth_personal_access_clients')->count() === 0) {
        $clients->createPersonalAccessClient(null, 'SnipeitPS Integration Personal Access Client', 'http://localhost');
    }
} catch (\Throwable $e) {
    if (method_exists($clients, 'createPersonalAccessGrantClient')) {
        $clients->createPersonalAccessGrantClient('SnipeitPS Integration Personal Access Client', 'users');
    } else {
        $clients->createPersonalAccessClient(null, 'SnipeitPS Integration Personal Access Client', 'http://localhost');
    }
}

$token = $user->createToken('integration-harness')->accessToken;

echo json_encode([
    'token' => $token,
    'username' => $user->username,
    'snipeit_version' => config('version.full_app_version') ?: config('version.app_version') ?: 'unknown',
]) . "\n";
"""


class _NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def pick_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def _run_openssl(args: list[str]):
    proc = subprocess.run(["openssl", *args], capture_output=True, text=True)
    if proc.returncode != 0:
        raise RuntimeError(
            f"openssl {' '.join(args)} failed (rc={proc.returncode}).\nSTDERR:\n{proc.stderr}"
        )


def generate_temp_ca_and_cert(cert_dir: Path) -> tuple[Path, Path, Path]:
    ca_key = cert_dir / "ca.key"
    ca_crt = cert_dir / "ca.crt"
    leaf_key = cert_dir / "server.key"
    leaf_csr = cert_dir / "server.csr"
    leaf_crt = cert_dir / "server.crt"
    leaf_ext = cert_dir / "server.ext"

    leaf_ext.write_text(
        "basicConstraints=CA:FALSE\n"
        "keyUsage=digitalSignature,keyEncipherment\n"
        "extendedKeyUsage=serverAuth\n"
        "subjectAltName=IP:127.0.0.1,DNS:localhost\n",
        encoding="utf-8",
    )

    _run_openssl(["genrsa", "-out", str(ca_key), "2048"])
    _run_openssl([
        "req", "-x509", "-new", "-nodes",
        "-key", str(ca_key), "-sha256", "-days", "2",
        "-subj", "/CN=SnipeitPS-CI-Temp-CA",
        "-addext", "basicConstraints=critical,CA:TRUE",
        "-addext", "keyUsage=critical,keyCertSign,cRLSign",
        "-addext", "subjectKeyIdentifier=hash",
        "-out", str(ca_crt),
    ])
    _run_openssl(["genrsa", "-out", str(leaf_key), "2048"])
    _run_openssl([
        "req", "-new",
        "-key", str(leaf_key),
        "-subj", "/CN=127.0.0.1",
        "-out", str(leaf_csr),
    ])
    _run_openssl([
        "x509", "-req",
        "-in", str(leaf_csr),
        "-CA", str(ca_crt), "-CAkey", str(ca_key), "-CAcreateserial",
        "-out", str(leaf_crt), "-days", "2", "-sha256",
        "-extfile", str(leaf_ext),
    ])
    return ca_crt, leaf_crt, leaf_key


class RawTlsProxy:
    def __init__(self, listen_port: int, backend_port: int, cert_file: Path, key_file: Path):
        self.listen_port = listen_port
        self.backend_port = backend_port
        self._stop = threading.Event()
        self._ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        self._ctx.minimum_version = ssl.TLSVersion.TLSv1_2
        self._ctx.load_cert_chain(certfile=str(cert_file), keyfile=str(key_file))
        self._sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self._sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self._sock.bind(("127.0.0.1", self.listen_port))
        self._sock.listen(64)
        self._sock.settimeout(0.5)
        self._accept_thread = threading.Thread(target=self._serve, daemon=True)

    def start(self):
        self._accept_thread.start()

    def stop(self):
        self._stop.set()
        try:
            self._sock.close()
        except OSError:
            pass
        self._accept_thread.join(timeout=3)

    def _serve(self):
        while not self._stop.is_set():
            try:
                raw_client, _ = self._sock.accept()
            except socket.timeout:
                continue
            except OSError:
                break
            t = threading.Thread(target=self._handle_client, args=(raw_client,), daemon=True)
            t.start()

    @staticmethod
    def _pipe(src: socket.socket, dst: socket.socket):
        try:
            while True:
                data = src.recv(65536)
                if not data:
                    break
                dst.sendall(data)
        except OSError:
            pass
        finally:
            try:
                dst.shutdown(socket.SHUT_WR)
            except OSError:
                pass

    def _handle_client(self, raw_client: socket.socket):
        tls_client = None
        backend = None
        try:
            raw_client.settimeout(30)
            tls_client = self._ctx.wrap_socket(raw_client, server_side=True)
            backend = socket.create_connection(("127.0.0.1", self.backend_port), timeout=15)
            backend.settimeout(30)
            t1 = threading.Thread(target=self._pipe, args=(tls_client, backend), daemon=True)
            t2 = threading.Thread(target=self._pipe, args=(backend, tls_client), daemon=True)
            t1.start()
            t2.start()
            t1.join()
            t2.join()
        except (OSError, ssl.SSLError):
            pass
        finally:
            for s in (tls_client, backend, raw_client):
                if s is not None:
                    try:
                        s.close()
                    except OSError:
                        pass


def install_system_ca(ca_crt: Path):
    if sys.platform != "linux":
        raise RuntimeError("--install-ca is supported only on Linux runners.")
    subprocess.run(["sudo", "cp", str(ca_crt), str(SYSTEM_CA_TARGET)], check=True)
    subprocess.run(["sudo", "update-ca-certificates"], check=True)


def remove_system_ca():
    if sys.platform != "linux":
        return
    if SYSTEM_CA_TARGET.exists():
        subprocess.run(["sudo", "rm", "-f", str(SYSTEM_CA_TARGET)], check=False)
        subprocess.run(["sudo", "update-ca-certificates", "--fresh"], check=False)


def start_docker_snipeit(image: str, db_image: str, http_port: int, public_url: str):
    suffix = secrets.token_hex(4)
    net = f"snipeit-int-net-{suffix}"
    db_name = f"snipeit-int-db-{suffix}"
    app_name = f"snipeit-int-app-{suffix}"
    app_key = "base64:" + base64.b64encode(secrets.token_bytes(32)).decode("ascii")
    ephemeral_root = secrets.token_hex(12)
    ephemeral_db = secrets.token_hex(12)
    run_label = f"snipeit-int-run={suffix}"
    cleanup_info = {"net": net, "db": db_name, "app": app_name}

    docker_env = os.environ.copy()
    docker_env.update({
        "MARIADB_ROOT_PASSWORD": ephemeral_root,
        "MARIADB_DATABASE": "snipeit",
        "MARIADB_USER": "snipeit",
        "MARIADB_PASSWORD": ephemeral_db,
        "APP_KEY": app_key,
        "DB_PASSWORD": ephemeral_db,
    })

    def run_cmd(cmd, **kwargs):
        return subprocess.run(cmd, check=True, capture_output=True, text=True, **kwargs)

    try:
        print(f"[docker] Creating network {net} and launching {db_image} + {image}...", flush=True)
        run_cmd(["docker", "network", "create", "--label", run_label, net])
        run_cmd([
            "docker", "run", "-d", "--name", db_name, "--network", net,
            "--label", run_label,
            "-e", "MARIADB_ROOT_PASSWORD",
            "-e", "MARIADB_DATABASE",
            "-e", "MARIADB_USER",
            "-e", "MARIADB_PASSWORD",
            db_image,
        ], env=docker_env)

        deadline = time.time() + 120
        while time.time() < deadline:
            r = subprocess.run(
                [
                    "docker", "exec", "-e", "MYSQL_PWD", db_name,
                    "mariadb-admin", "ping", "-h", "127.0.0.1", "-usnipeit",
                ],
                env={**docker_env, "MYSQL_PWD": ephemeral_db},
                capture_output=True,
                text=True,
            )
            if r.returncode == 0:
                break
            time.sleep(2)
        else:
            raise RuntimeError("Timed out waiting for MariaDB container readiness")

        run_cmd([
            "docker", "run", "-d", "--name", app_name, "--network", net,
            "--label", run_label,
            "-p", f"127.0.0.1:{http_port}:80",
            "-e", "APP_ENV=production",
            "-e", "APP_DEBUG=false",
            "-e", "APP_FORCE_TLS=false",
            "-e", "APP_TRUSTED_PROXIES=*",
            "-e", "SESSION_SECURE_COOKIE=false",
            "-e", "APP_KEY",
            "-e", f"APP_URL={public_url}",
            "-e", "APP_TIMEZONE=UTC",
            "-e", "APP_LOCALE=en-US",
            "-e", "DB_CONNECTION=mysql",
            "-e", f"DB_HOST={db_name}",
            "-e", "DB_PORT=3306",
            "-e", "DB_DATABASE=snipeit",
            "-e", "DB_USERNAME=snipeit",
            "-e", "DB_PASSWORD",
            "-e", "MAIL_MAILER=log",
            "-e", "SESSION_DRIVER=file",
            "-e", "CACHE_DRIVER=file",
            "-e", "PRIVATE_FILESYSTEM_DISK=local",
            "-e", "PUBLIC_FILESYSTEM_DISK=local_public",
            "-e", "API_THROTTLE_PER_MINUTE=10000",
            image,
        ], env=docker_env)

        no_redir_opener = urllib.request.build_opener(_NoRedirectHandler())
        backend_url = f"http://127.0.0.1:{http_port}"
        print(f"[docker] Waiting for Snipe-IT HTTP on {backend_url}...", flush=True)
        deadline = time.time() + 180
        while time.time() < deadline:
            try:
                req = urllib.request.Request(f"{backend_url}/api/v1/statuslabels", headers={"Accept": "application/json"})
                with no_redir_opener.open(req, timeout=3) as resp:
                    if resp.status in (200, 302, 401, 403):
                        break
            except urllib.error.HTTPError as exc:
                if exc.code in (200, 301, 302, 401, 403, 500):
                    break
            except Exception:
                pass
            time.sleep(2)
        else:
            logs = subprocess.run(["docker", "logs", "--tail", "40", app_name], capture_output=True, text=True).stdout
            raise RuntimeError(f"Timed out waiting for Snipe-IT container HTTP readiness. Logs:\n{logs}")

        print("[docker] Ensuring migrations and Passport OAuth keys...", flush=True)
        run_cmd(["docker", "exec", app_name, "php", "/var/www/html/artisan", "migrate", "--force"])
        run_cmd(["docker", "exec", app_name, "php", "/var/www/html/artisan", "passport:keys", "--force"])
        subprocess.run(
            ["docker", "exec", app_name, "sh", "-c", "chown -R docker:root /var/www/html/storage /var/www/html/public/uploads /var/lib/snipeit/keys 2>/dev/null || true; chmod -R ug+rwX /var/www/html/storage /var/www/html/public/uploads 2>/dev/null || true; chmod 660 /var/www/html/storage/oauth-public.key /var/www/html/storage/oauth-private.key /var/lib/snipeit/keys/oauth-*.key 2>/dev/null || true"],
            check=True,
            capture_output=True,
            text=True,
        )

        print("[docker] Seeding superuser 'admin' and Passport personal access token...", flush=True)
        boot = subprocess.run(
            ["docker", "exec", "-i", app_name, "php"],
            input=BOOTSTRAP_PHP,
            capture_output=True,
            text=True,
        )
        json_lines = [ln.strip() for ln in boot.stdout.splitlines() if ln.strip().startswith("{")]
        if boot.returncode != 0 or not json_lines:
            raise RuntimeError(
                f"Snipe-IT PHP bootstrap failed (rc={boot.returncode}).\nSTDERR:\n{boot.stderr}"
            )
        subprocess.run(
            ["docker", "exec", app_name, "sh", "-c", "chown -R docker:root /var/www/html/storage /var/www/html/public/uploads /var/lib/snipeit/keys 2>/dev/null || true; chmod -R ug+rwX /var/www/html/storage /var/www/html/public/uploads 2>/dev/null || true"],
            check=True,
            capture_output=True,
            text=True,
        )
        seeded = json.loads(json_lines[-1])
        token = seeded.pop("token", "")
        if not token:
            raise RuntimeError("Bootstrap PHP did not return an API token.")
        print(f"[docker] Seeded user={seeded.get('username')} version={seeded.get('snipeit_version')}", flush=True)
        return token, seeded.get("snipeit_version") or "unknown", cleanup_info
    except BaseException:
        teardown_docker(cleanup_info)
        raise


def teardown_docker(cleanup_info: dict):
    if not cleanup_info:
        return
    for cname in (cleanup_info.get("app"), cleanup_info.get("db")):
        if cname:
            subprocess.run(["docker", "rm", "-f", "-v", cname], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if cleanup_info.get("net"):
        subprocess.run(["docker", "network", "rm", cleanup_info["net"]], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def main() -> int:
    def _handle_sigterm(_signum, _frame):
        raise SystemExit(143)

    signal.signal(signal.SIGTERM, _handle_sigterm)

    parser = argparse.ArgumentParser(description="Run SnipeitPS live integration tests against ephemeral Docker Snipe-IT over HTTPS.")
    parser.add_argument("--image", default="snipe/snipe-it:latest", help="Snipe-IT Docker image (default: snipe/snipe-it:latest).")
    parser.add_argument("--db-image", default="mariadb:13", help="MariaDB Docker image (default: mariadb:11).")
    parser.add_argument("--path", default="./Tests/Integration/", help="Pester integration test path (default: ./Tests/Integration/).")
    parser.add_argument("--install-ca", action="store_true", help="Temporarily trust the generated CA in the Linux system store.")
    parser.add_argument("--evidence-out", default="", help="Optional path to write non-secret JSON summary.")
    args = parser.parse_args()

    started = time.time()
    cert_dir = Path(tempfile.mkdtemp(prefix="snipeit-int-tls-"))
    ca_installed = False
    proxy = None
    docker_info = None
    exit_code = 1
    version = "unknown"

    try:
        http_port = pick_free_port()
        tls_port = pick_free_port()
        while tls_port == http_port:
            tls_port = pick_free_port()

        public_url = f"https://127.0.0.1:{tls_port}"
        print(f"[tls] Generating temporary CA and leaf cert for {public_url}...", flush=True)
        ca_crt, leaf_crt, leaf_key = generate_temp_ca_and_cert(cert_dir)

        if args.install_ca:
            print("[tls] Installing temporary CA into system trust store...", flush=True)
            install_system_ca(ca_crt)
            ca_installed = True

        token, version, docker_info = start_docker_snipeit(args.image, args.db_image, http_port, public_url)

        proxy = RawTlsProxy(tls_port, http_port, leaf_crt, leaf_key)
        proxy.start()
        print(f"[tls] Raw-TCP TLS proxy listening on {public_url} -> http://127.0.0.1:{http_port}", flush=True)

        child_env = os.environ.copy()
        child_env["SNIPEIT_TEST_URL"] = public_url
        child_env["SNIPEIT_TEST_KEY"] = token
        if not args.install_ca and sys.platform == "linux":
            child_env["SSL_CERT_FILE"] = str(ca_crt)

        cmd = [
            "pwsh", "-NoProfile", "-NonInteractive",
            "-File", str(REPO_ROOT / "run-integration-tests.ps1"),
            "-Path", args.path,
            "-Verbosity", "Detailed",
        ]
        print(f"[tests] Running {args.path} against {public_url}...", flush=True)
        proc = subprocess.run(cmd, cwd=str(REPO_ROOT), env=child_env)
        exit_code = proc.returncode
        if exit_code != 0 and docker_info and docker_info.get("app"):
            log_tail = subprocess.run(
                ["docker", "exec", docker_info["app"], "sh", "-c", "tail -n 60 /var/www/html/storage/logs/laravel.log 2>/dev/null || true"],
                capture_output=True,
                text=True,
            )
            if log_tail.stdout.strip():
                print("[docker] Tail of laravel.log on failure:", flush=True)
                print(log_tail.stdout, flush=True)
        return exit_code
    finally:
        if proxy is not None:
            proxy.stop()
        if ca_installed:
            remove_system_ca()
        teardown_docker(docker_info)
        shutil.rmtree(cert_dir, ignore_errors=True)
        duration = round(time.time() - started, 2)
        summary = {
            "passed": exit_code == 0,
            "exit_code": exit_code,
            "image": args.image,
            "db_image": args.db_image,
            "path": args.path,
            "snipeit_version": version,
            "duration_seconds": duration,
        }
        if args.evidence_out:
            out_path = Path(args.evidence_out)
            out_path.parent.mkdir(parents=True, exist_ok=True)
            out_path.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        print(json.dumps(summary, indent=2), flush=True)


if __name__ == "__main__":
    sys.exit(main())
