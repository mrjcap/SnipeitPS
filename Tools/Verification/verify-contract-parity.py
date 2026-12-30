#!/usr/bin/env python3
"""
Contract-parity verification harness for SnipeitPS.

Compares Snipe-IT v1 REST API contract responses between the local HTTPS test
double (.agents/skills/verify-snipeitps/scripts/snipeit-verify) and a real
Snipe-IT instance (either an ephemeral Docker snipe/snipe-it + MariaDB stack via
--docker or an external test server via --real-url / --real-token).
"""

import argparse
import base64
import json
import os
import secrets
import shutil
import signal
import ssl
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[2]
VERIFY_BIN = REPO_ROOT / ".agents" / "skills" / "verify-snipeitps" / "scripts" / "snipeit-verify"

BOOTSTRAP_PHP = r"""
<?php
require '/var/www/html/vendor/autoload.php';
$app = require '/var/www/html/bootstrap/app.php';
$kernel = $app->make(Illuminate\Contracts\Console\Kernel::class);
$kernel->bootstrap();

use App\Models\Setting;
use App\Models\User;
use App\Models\Statuslabel;
use App\Models\Category;
use App\Models\AssetModel;
use App\Models\Location;
use App\Models\Company;
use App\Models\Asset;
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
    $setting->site_name = 'SnipeitPS Parity';
    $setting->brand = 1;
    $setting->pwd_secure_min = 8;
    $setting->per_page = 50;
    $setting->default_currency = 'USD';
    $setting->locale = 'en-US';
    $setting->full_multiple_companies_support = 0;
    must_save($setting, 'Setting');
}
Setting::$_cache = $setting;
\Illuminate\Support\Facades\Cache::flush();

$user = User::where('username', 'alovelace')->first();
if (!$user) {
    $user = new User();
    $user->first_name = 'Ada';
    $user->last_name = 'Lovelace';
    $user->username = 'alovelace';
    $user->email = 'ada@example.com';
    $user->password = bcrypt(bin2hex(random_bytes(16)));
    $user->activated = 1;
    $user->permissions = json_encode(['superuser' => '1']);
    must_save($user, 'User');
}

$clients = new ClientRepository();
try {
    if (method_exists($clients, 'personalAccessClient')) {
        $clients->personalAccessClient('users');
    } elseif (\Illuminate\Support\Facades\Schema::hasTable('oauth_personal_access_clients') && \DB::table('oauth_personal_access_clients')->count() === 0) {
        $clients->createPersonalAccessClient(null, 'SnipeitPS Parity Personal Access Client', 'http://localhost');
    }
} catch (\Throwable $e) {
    if (method_exists($clients, 'createPersonalAccessGrantClient')) {
        $clients->createPersonalAccessGrantClient('SnipeitPS Parity Personal Access Client', 'users');
    } else {
        $clients->createPersonalAccessClient(null, 'SnipeitPS Parity Personal Access Client', 'http://localhost');
    }
}

$token = $user->createToken('parity-harness')->accessToken;

$status = Statuslabel::where('name', 'Ready to Deploy')->first();
if (!$status) {
    $status = new Statuslabel();
    $status->name = 'Ready to Deploy';
    $status->deployable = 1;
    $status->pending = 0;
    $status->archived = 0;
    $status->created_by = $user->id;
    must_save($status, 'Statuslabel');
}

$category = Category::where('name', 'Laptops')->first();
if (!$category) {
    $category = new Category();
    $category->name = 'Laptops';
    $category->category_type = 'asset';
    $category->created_by = $user->id;
    must_save($category, 'Category');
}

$model = AssetModel::where('name', 'ThinkPad X1 Carbon')->first();
if (!$model) {
    $model = new AssetModel();
    $model->name = 'ThinkPad X1 Carbon';
    $model->category_id = $category->id;
    $model->created_by = $user->id;
    must_save($model, 'AssetModel');
}

$location = Location::where('name', 'Athens HQ')->first();
if (!$location) {
    $location = new Location();
    $location->name = 'Athens HQ';
    $location->created_by = $user->id;
    must_save($location, 'Location');
}

$company = Company::where('name', 'Acme Corp')->first();
if (!$company) {
    $company = new Company();
    $company->name = 'Acme Corp';
    must_save($company, 'Company');
}

$asset = Asset::where('asset_tag', 'AST-SEED-001')->first();
if (!$asset) {
    $asset = new Asset();
    $asset->asset_tag = 'AST-SEED-001';
    $asset->name = 'Seed Workstation';
    $asset->serial = 'SN-SEED-001';
    $asset->model_id = $model->id;
    $asset->status_id = $status->id;
    $asset->rtd_location_id = $location->id;
    $asset->location_id = $location->id;
    $asset->company_id = $company->id;
    $asset->created_by = $user->id;
    must_save($asset, 'Asset');
}

echo json_encode([
    'token' => $token,
    'user_id' => $user->id,
    'status_id' => $status->id,
    'model_id' => $model->id,
    'location_id' => $location->id,
    'seed_asset_id' => $asset->id,
    'snipeit_version' => config('version.full_app_version') ?: config('version.app_version') ?: 'unknown',
]) . "\n";
"""


class _NoRedirectHandler(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def http_json(base_url: str, path: str, method: str = "GET", token: str = None, body=None, ssl_ctx=None):
    url = base_url.rstrip("/") + path
    headers = {
        "Accept": "application/json",
        "X-Requested-With": "XMLHttpRequest",
        "User-Agent": "SnipeitPS/2.0.4",
    }
    if token is not None:
        headers["Authorization"] = f"Bearer {token}"
    data = None
    if body is not None:
        headers["Content-Type"] = "application/json"
        data = json.dumps(body).encode("utf-8")
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    handlers = [_NoRedirectHandler()]
    if ssl_ctx is not None:
        handlers.append(urllib.request.HTTPSHandler(context=ssl_ctx))
    opener = urllib.request.build_opener(*handlers)
    try:
        with opener.open(req, timeout=20) as resp:
            raw = resp.read().decode("utf-8", errors="replace")
            try:
                parsed = json.loads(raw)
            except json.JSONDecodeError:
                parsed = {"_raw": raw[:300]}
            return resp.status, parsed
    except urllib.error.HTTPError as exc:
        raw = exc.read().decode("utf-8", errors="replace")
        loc = exc.headers.get("Location") if exc.headers else None
        try:
            parsed = json.loads(raw)
        except json.JSONDecodeError:
            parsed = {"_raw": raw[:300]}
            if loc:
                parsed["_location"] = loc
        return exc.code, parsed


def run_probes(name: str, base_url: str, token: str, fixtures: dict, ssl_ctx=None) -> dict:
    results = {}

    st, js = http_json(base_url, "/api/v1/statuslabels?limit=1", "GET", token="invalid-parity-token", ssl_ctx=ssl_ctx)
    has_err = isinstance(js, dict) and isinstance(js.get("error"), str) and len(js["error"]) > 0
    results["auth_401_unauthorized"] = {
        "status": st,
        "has_error_key": has_err,
        "ok": st == 401 and has_err,
        "sample": None if (st == 401 and has_err) else js,
    }

    st, js = http_json(base_url, "/api/v1/statuslabels?limit=1", "GET", token=token, ssl_ctx=ssl_ctx)
    row0 = (js.get("rows") or [{}])[0] if isinstance(js, dict) else {}
    ok_st = st == 200 and isinstance(js, dict) and isinstance(js.get("total"), int) and len(js.get("rows", [])) == 1 and "id" in row0 and "name" in row0
    results["statuslabels_list"] = {
        "status": st,
        "has_total_rows": isinstance(js, dict) and isinstance(js.get("total"), int) and isinstance(js.get("rows"), list),
        "row_has_id_name": isinstance(row0, dict) and "id" in row0 and "name" in row0,
        "ok": ok_st,
        "sample": None if ok_st else js,
    }

    st, js = http_json(base_url, "/api/v1/models", "GET", token=token, ssl_ctx=ssl_ctx)
    row0 = (js.get("rows") or [{}])[0] if isinstance(js, dict) else {}
    results["models_list"] = {
        "status": st,
        "ok": st == 200 and isinstance(js, dict) and isinstance(js.get("total"), int) and len(js.get("rows", [])) >= 1 and "id" in row0 and "name" in row0,
    }

    st, js = http_json(base_url, "/api/v1/locations", "GET", token=token, ssl_ctx=ssl_ctx)
    row0 = (js.get("rows") or [{}])[0] if isinstance(js, dict) else {}
    results["locations_list"] = {
        "status": st,
        "ok": st == 200 and isinstance(js, dict) and isinstance(js.get("total"), int) and len(js.get("rows", [])) >= 1 and "id" in row0 and "name" in row0,
    }

    st, js = http_json(base_url, "/api/v1/users?username=alovelace", "GET", token=token, ssl_ctx=ssl_ctx)
    row0 = (js.get("rows") or [{}])[0] if isinstance(js, dict) else {}
    results["users_list"] = {
        "status": st,
        "ok": st == 200 and isinstance(js, dict) and isinstance(js.get("total"), int) and len(js.get("rows", [])) >= 1 and row0.get("username") == "alovelace",
    }

    tag = f"PARITY-{secrets.token_hex(3).upper()}"
    create_body = {
        "asset_tag": tag,
        "name": "Parity Switch",
        "model_id": fixtures["model_id"],
        "status_id": fixtures["status_id"],
        "rtd_location_id": fixtures["location_id"],
        "notes": "initial-parity",
    }
    st, js = http_json(base_url, "/api/v1/hardware", "POST", token=token, body=create_body, ssl_ctx=ssl_ctx)
    payload = js.get("payload") if isinstance(js, dict) else None
    created_id = payload.get("id") if isinstance(payload, dict) else None
    results["hardware_create"] = {
        "status": st,
        "api_status": js.get("status") if isinstance(js, dict) else None,
        "has_payload_id": isinstance(created_id, int),
        "ok": st == 200 and isinstance(js, dict) and js.get("status") == "success" and isinstance(created_id, int) and payload.get("asset_tag") == tag,
    }

    st_dup, js_dup = http_json(base_url, "/api/v1/hardware", "POST", token=token, body=create_body, ssl_ctx=ssl_ctx)
    results["hardware_duplicate_error"] = {
        "status": st_dup,
        "api_status": js_dup.get("status") if isinstance(js_dup, dict) else None,
        "has_messages": isinstance(js_dup, dict) and ("messages" in js_dup),
        "ok": st_dup == 200 and isinstance(js_dup, dict) and js_dup.get("status") == "error" and "messages" in js_dup,
    }

    st, js = http_json(base_url, f"/api/v1/hardware/bytag/{urllib.parse.quote(tag)}", "GET", token=token, ssl_ctx=ssl_ctx)
    results["hardware_bytag_found"] = {
        "status": st,
        "is_direct_object": isinstance(js, dict) and "rows" not in js and js.get("asset_tag") == tag,
        "has_model_status": isinstance(js, dict) and isinstance(js.get("model"), dict) and isinstance(js.get("status_label"), dict),
        "ok": st == 200 and isinstance(js, dict) and "rows" not in js and js.get("asset_tag") == tag and isinstance(js.get("model"), dict) and isinstance(js.get("status_label"), dict),
    }

    st, js = http_json(base_url, "/api/v1/hardware/bytag/PARITY-DOES-NOT-EXIST-999", "GET", token=token, ssl_ctx=ssl_ctx)
    results["hardware_bytag_missing"] = {
        "status": st,
        "api_status": js.get("status") if isinstance(js, dict) else None,
        "has_messages": isinstance(js, dict) and "messages" in js,
        "ok": st == 200 and isinstance(js, dict) and js.get("status") == "error" and "messages" in js,
    }

    if created_id is not None:
        st, js = http_json(base_url, f"/api/v1/hardware/{created_id}", "PATCH", token=token, body={"notes": "parity-patched"}, ssl_ctx=ssl_ctx)
        p = js.get("payload") if isinstance(js, dict) else {}
        results["hardware_patch"] = {
            "status": st,
            "api_status": js.get("status") if isinstance(js, dict) else None,
            "notes_updated": isinstance(p, dict) and p.get("notes") == "parity-patched",
            "ok": st == 200 and isinstance(js, dict) and js.get("status") == "success" and isinstance(p, dict) and p.get("notes") == "parity-patched",
        }

        st_co, js_co = http_json(
            base_url,
            f"/api/v1/hardware/{created_id}/checkout",
            "POST",
            token=token,
            body={"checkout_to_type": "user", "assigned_user": fixtures["user_id"]},
            ssl_ctx=ssl_ctx,
        )
        st_ua, js_ua = http_json(base_url, f"/api/v1/users/{fixtures['user_id']}/assets", "GET", token=token, ssl_ctx=ssl_ctx)
        ua_tags = [r.get("asset_tag") for r in (js_ua.get("rows") or [])] if isinstance(js_ua, dict) else []
        st_pf, js_pf = http_json(base_url, f"/api/v1/hardware/{created_id}?components=true", "GET", token=token, ssl_ctx=ssl_ctx)
        st_ci, js_ci = http_json(base_url, f"/api/v1/hardware/{created_id}/checkin", "POST", token=token, body={}, ssl_ctx=ssl_ctx)
        results["hardware_checkout_userassets_checkin"] = {
            "checkout_status": st_co,
            "checkout_api_status": js_co.get("status") if isinstance(js_co, dict) else None,
            "user_assets_status": st_ua,
            "user_assets_contains_tag": tag in ua_tags,
            "preflight_status": st_pf,
            "preflight_has_assigned_to": isinstance(js_pf, dict) and "assigned_to" in js_pf,
            "checkin_status": st_ci,
            "checkin_api_status": js_ci.get("status") if isinstance(js_ci, dict) else None,
            "ok": (
                st_co == 200 and isinstance(js_co, dict) and js_co.get("status") == "success"
                and st_ua == 200 and tag in ua_tags
                and st_pf == 200 and isinstance(js_pf, dict) and "assigned_to" in js_pf
                and st_ci == 200 and isinstance(js_ci, dict) and js_ci.get("status") == "success"
            ),
        }

        st_del, js_del = http_json(base_url, f"/api/v1/hardware/{created_id}", "DELETE", token=token, ssl_ctx=ssl_ctx)
        results["hardware_delete"] = {
            "status": st_del,
            "api_status": js_del.get("status") if isinstance(js_del, dict) else None,
            "ok": st_del == 200 and isinstance(js_del, dict) and js_del.get("status") == "success",
        }
    else:
        for k in ("hardware_patch", "hardware_checkout_userassets_checkin", "hardware_delete"):
            results[k] = {"ok": False, "error": "skipped because hardware_create failed"}

    st, js = http_json(base_url, "/api/v1/settings/backups", "GET", token=token, ssl_ctx=ssl_ctx)
    results["settings_backups_list"] = {
        "status": st,
        "has_total_rows": isinstance(js, dict) and isinstance(js.get("total"), int) and isinstance(js.get("rows"), list),
        "ok": st == 200 and isinstance(js, dict) and isinstance(js.get("total"), int) and isinstance(js.get("rows"), list),
    }

    return results


def start_docker_snipeit(image: str, db_image: str):
    suffix = secrets.token_hex(4)
    net = f"snipeit-parity-net-{suffix}"
    db_name = f"snipeit-parity-db-{suffix}"
    app_name = f"snipeit-parity-app-{suffix}"
    app_key = "base64:" + base64.b64encode(secrets.token_bytes(32)).decode("ascii")

    cleanup_info = {"net": net, "db": db_name, "app": app_name}
    run_label = f"snipeit-parity-run={suffix}"

    def run_cmd(cmd, **kwargs):
        return subprocess.run(cmd, check=True, capture_output=True, text=True, **kwargs)

    try:
        print(f"[docker] Creating network {net} and launching {db_image} + {image}...", flush=True)
        run_cmd(["docker", "network", "create", "--label", run_label, net])
        run_cmd([
            "docker", "run", "-d", "--name", db_name, "--network", net,
            "--label", run_label,
            "-e", "MARIADB_ROOT_PASSWORD=rootparitypass",
            "-e", "MARIADB_DATABASE=snipeit",
            "-e", "MARIADB_USER=snipeit",
            "-e", "MARIADB_PASSWORD=snipeitpass",
            db_image,
        ])

        deadline = time.time() + 120
        while time.time() < deadline:
            r = subprocess.run(
                ["docker", "exec", db_name, "mariadb-admin", "ping", "-h", "127.0.0.1", "-usnipeit", "-psnipeitpass"],
                capture_output=True, text=True,
            )
            if r.returncode == 0:
                break
            time.sleep(2)
        else:
            raise RuntimeError("Timed out waiting for MariaDB container readiness")

        import socket as _sock
        with _sock.socket(_sock.AF_INET, _sock.SOCK_STREAM) as s:
            s.bind(("127.0.0.1", 0))
            host_port = s.getsockname()[1]
        real_url = f"http://127.0.0.1:{host_port}"

        run_cmd([
            "docker", "run", "-d", "--name", app_name, "--network", net,
            "--label", run_label,
            "-p", f"127.0.0.1:{host_port}:80",
            "-e", "APP_ENV=production",
            "-e", "APP_DEBUG=false",
            "-e", "APP_FORCE_TLS=false",
            "-e", "SESSION_SECURE_COOKIE=false",
            "-e", f"APP_KEY={app_key}",
            "-e", f"APP_URL={real_url}",
            "-e", "APP_TIMEZONE=UTC",
            "-e", "APP_LOCALE=en-US",
            "-e", "DB_CONNECTION=mysql",
            "-e", f"DB_HOST={db_name}",
            "-e", "DB_PORT=3306",
            "-e", "DB_DATABASE=snipeit",
            "-e", "DB_USERNAME=snipeit",
            "-e", "DB_PASSWORD=snipeitpass",
            "-e", "MAIL_MAILER=log",
            "-e", "SESSION_DRIVER=file",
            "-e", "CACHE_DRIVER=file",
            "-e", "PRIVATE_FILESYSTEM_DISK=local",
            "-e", "PUBLIC_FILESYSTEM_DISK=local_public",
            image,
        ])

        no_redir_opener = urllib.request.build_opener(_NoRedirectHandler())

        print(f"[docker] Waiting for Snipe-IT HTTP on {real_url}...", flush=True)
        deadline = time.time() + 180
        while time.time() < deadline:
            try:
                req = urllib.request.Request(f"{real_url}/api/v1/statuslabels", headers={"Accept": "application/json"})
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
            ["docker", "exec", app_name, "sh", "-c", "chown -R docker:root /var/www/html/storage /var/lib/snipeit/keys 2>/dev/null || true; chmod 660 /var/www/html/storage/oauth-public.key /var/www/html/storage/oauth-private.key /var/lib/snipeit/keys/oauth-*.key 2>/dev/null || true"],
            check=True, capture_output=True, text=True,
        )

        print("[docker] Seeding superuser, Passport personal access token, and baseline fixtures...", flush=True)
        boot = subprocess.run(
            ["docker", "exec", "-i", app_name, "php"],
            input=BOOTSTRAP_PHP,
            capture_output=True,
            text=True,
        )
        json_lines = [ln.strip() for ln in boot.stdout.splitlines() if ln.strip().startswith("{")]
        if boot.returncode != 0 or not json_lines:
            raise RuntimeError(
                f"Snipe-IT PHP bootstrap failed (rc={boot.returncode}).\nSTDOUT:\n{boot.stdout}\nSTDERR:\n{boot.stderr}"
            )
        subprocess.run(
            ["docker", "exec", app_name, "sh", "-c", "chown -R docker:root /var/www/html/storage /var/lib/snipeit/keys 2>/dev/null || true"],
            check=True, capture_output=True, text=True,
        )
        seeded = json.loads(json_lines[-1])
        version = seeded.get("snipeit_version") or "unknown"
        return real_url, seeded, version, cleanup_info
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


def main():
    def _handle_sigterm(_signum, _frame):
        raise SystemExit(143)

    signal.signal(signal.SIGTERM, _handle_sigterm)

    p = argparse.ArgumentParser(description="Verify Snipe-IT v1 REST contract parity between snipeit-verify and a real Snipe-IT server.")
    p.add_argument("--docker", action="store_true", help="Launch ephemeral MariaDB + snipe/snipe-it Docker containers for parity.")
    p.add_argument("--image", default="snipe/snipe-it:latest", help="Snipe-IT Docker image (default: snipe/snipe-it:latest).")
    p.add_argument("--db-image", default="mariadb:11", help="MariaDB Docker image (default: mariadb:11).")
    p.add_argument("--real-url", default="", help="Base URL of an existing real Snipe-IT test instance.")
    p.add_argument("--real-token", default="", help="Bearer API token for --real-url.")
    p.add_argument("--insecure", action="store_true", help="Skip TLS verification for --real-url (self-signed test instances only).")
    p.add_argument("--evidence-out", default="", help="Write full JSON parity report to this path.")
    args = p.parse_args()

    if not args.docker and (not args.real_url or not args.real_token):
        p.error("Specify either --docker or both --real-url and --real-token.")

    run_dir = Path(tempfile.mkdtemp(prefix="snipeit-parity-double-"))
    docker_info = None
    try:
        subprocess.run([str(VERIFY_BIN), "launch", "--run-dir", str(run_dir)], check=True, stdout=subprocess.DEVNULL)
        meta = json.loads((run_dir / "meta.json").read_text(encoding="utf-8"))
        double_ctx = ssl.create_default_context(cafile=meta["cert"])
        double_fixtures = {"user_id": 100, "status_id": 1, "model_id": 10, "location_id": 20}

        if args.docker:
            real_url, seeded, real_version, docker_info = start_docker_snipeit(args.image, args.db_image)
            real_token = seeded["token"]
            real_fixtures = seeded
            real_ctx = None
        else:
            real_url = args.real_url
            real_token = args.real_token
            real_version = "external"
            real_ctx = ssl._create_unverified_context() if args.insecure else ssl.create_default_context()
            def _require_first_row_id(endpoint: str, status: int, body) -> int:
                if status != 200:
                    raise RuntimeError(f"External fixture lookup {endpoint} returned HTTP {status}: {body!r}")
                rows = body.get("rows") if isinstance(body, dict) else None
                if not isinstance(rows, list) or not rows or not isinstance(rows[0], dict) or "id" not in rows[0]:
                    raise RuntimeError(f"External fixture lookup {endpoint} returned empty or malformed rows: {body!r}")
                return rows[0]["id"]

            st_code, st_rows = http_json(real_url, "/api/v1/statuslabels?limit=1", "GET", token=real_token, ssl_ctx=real_ctx)
            md_code, md_rows = http_json(real_url, "/api/v1/models?limit=1", "GET", token=real_token, ssl_ctx=real_ctx)
            lc_code, lc_rows = http_json(real_url, "/api/v1/locations?limit=1", "GET", token=real_token, ssl_ctx=real_ctx)
            us_code, us_rows = http_json(real_url, "/api/v1/users?limit=1", "GET", token=real_token, ssl_ctx=real_ctx)
            real_fixtures = {
                "status_id": _require_first_row_id("/api/v1/statuslabels?limit=1", st_code, st_rows),
                "model_id": _require_first_row_id("/api/v1/models?limit=1", md_code, md_rows),
                "location_id": _require_first_row_id("/api/v1/locations?limit=1", lc_code, lc_rows),
                "user_id": _require_first_row_id("/api/v1/users?limit=1", us_code, us_rows),
            }

        print("[parity] Running 13 Snipe-IT v1 REST contract probes against snipeit-verify...", flush=True)
        double_res = run_probes("snipeit-verify", meta["url"], meta["primary_token"], double_fixtures, ssl_ctx=double_ctx)
        print(f"[parity] Running 13 Snipe-IT v1 REST contract probes against real Snipe-IT ({real_url})...", flush=True)
        real_res = run_probes("real-snipeit", real_url, real_token, real_fixtures, ssl_ctx=real_ctx)

        comparisons = {}
        all_ok = True
        for probe in double_res:
            d = double_res[probe]
            r = real_res[probe]
            status_match = d.get("status") == r.get("status")
            parity_ok = bool(d.get("ok")) and bool(r.get("ok")) and status_match
            if not parity_ok:
                all_ok = False
            comparisons[probe] = {
                "parity_ok": parity_ok,
                "status_match": status_match,
                "double": d,
                "real": r,
            }
            mark = "PASS" if parity_ok else "FAIL"
            print(f"  [{mark}] {probe}: double_status={d.get('status')} real_status={r.get('status')}")

        report = {
            "parity_passed": all_ok,
            "probes_total": len(comparisons),
            "probes_passed": sum(1 for c in comparisons.values() if c["parity_ok"]),
            "mode": "docker" if args.docker else "external",
            "real_image": args.image if args.docker else None,
            "real_version": real_version,
            "comparisons": comparisons,
        }

        if args.evidence_out:
            out_path = Path(args.evidence_out)
            out_path.parent.mkdir(parents=True, exist_ok=True)
            out_path.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")

        print(json.dumps({
            "parity_passed": report["parity_passed"],
            "probes_passed": report["probes_passed"],
            "probes_total": report["probes_total"],
            "real_version": report["real_version"],
        }, indent=2))
        return 0 if all_ok else 1
    finally:
        subprocess.run([str(VERIFY_BIN), "cleanup", "--run-dir", str(run_dir)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        shutil.rmtree(run_dir, ignore_errors=True)
        teardown_docker(docker_info)


if __name__ == "__main__":
    sys.exit(main())
