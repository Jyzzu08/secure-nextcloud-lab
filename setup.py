import os
import secrets
import string
import subprocess

PROJECT_ROOT = os.path.dirname(os.path.abspath(__file__))
ENV_FILE = os.path.join(PROJECT_ROOT, ".env")
DOMAIN_NAME = "cloudlab.local"
PROJECT_NAME = "secure-nextcloud-lab"

FOLDERS_TO_CREATE = [
    "docker/ldap/config",
    "docker/ldap/data",
    "docker/nextcloud/config",
    "docker/nextcloud/data",
    "docker/nextcloud/html",
    "docker/nextcloud/db",
    "docker/nginx/conf.d",
    "docker/nginx/certs",
    "docker/backup/repo",
    "docker/backup/tmp",
    "script/logs",
    "monitoring/grafana_data",
    "monitoring/prometheus/data",
]


def generate_strong_password(length=24):
    chars = string.ascii_letters + string.digits
    return "".join(secrets.choice(chars) for _ in range(length))


def create_structure():
    print("[INFO] Verifying directory structure...")
    for folder in FOLDERS_TO_CREATE:
        path = os.path.join(PROJECT_ROOT, folder)
        os.makedirs(path, exist_ok=True)
        gitkeep = os.path.join(path, ".gitkeep")
        if not os.path.exists(gitkeep):
            try:
                open(gitkeep, "w", encoding="utf-8").close()
            except PermissionError:
                pass
    print("[OK] Directory structure is ready.")


def set_docker_permissions():
    if os.name == "nt":
        print("[INFO] Skipping ownership step on Windows host.")
        return

    print("[INFO] Applying volume ownership (may require sudo)...")
    nc_base = os.path.join(PROJECT_ROOT, "docker", "nextcloud")
    permissions_map = [
        (os.path.join(nc_base, "html"), "82:82"),
        (os.path.join(nc_base, "config"), "82:82"),
        (os.path.join(nc_base, "data"), "82:82"),
        (os.path.join(nc_base, "db"), "999:999"),
    ]

    for path, ownership in permissions_map:
        if os.path.exists(path):
            try:
                subprocess.run(["sudo", "chown", "-R", ownership, path], check=False)
            except Exception as exc:
                print(f"[WARN] Could not apply ownership to {path}: {exc}")

    print("[OK] Ownership step finished.")


def configure_local_dns():
    hosts_path = "/etc/hosts"
    entry = f"127.0.0.1       {DOMAIN_NAME}"

    print(f"[INFO] Configuring local DNS entry for {DOMAIN_NAME}...")

    if os.name == "nt":
        print("[INFO] Running on Windows host. Add this line manually if needed:")
        print(f"       {entry}")
        return

    try:
        with open(hosts_path, "r", encoding="utf-8") as handle:
            content = handle.read()

        if DOMAIN_NAME in content:
            print("[OK] DNS entry already present in /etc/hosts.")
            return

        cmd = f"echo '{entry}' | sudo tee -a {hosts_path} > /dev/null"
        subprocess.run(cmd, shell=True, check=True)
        print("[OK] DNS entry added to /etc/hosts.")
    except Exception as exc:
        print(f"[WARN] Could not auto-configure /etc/hosts: {exc}")


def generate_env_file():
    if os.path.exists(ENV_FILE):
        print("[INFO] .env already exists. Skipping generation.")
        return

    print("[INFO] Generating secure .env configuration...")

    ldap_admin_password = generate_strong_password()
    mysql_root_password = generate_strong_password()
    mysql_password = generate_strong_password()
    nextcloud_admin_password = generate_strong_password()
    restic_password = generate_strong_password()
    grafana_admin_password = generate_strong_password()

    ldap_demo_admin_password = generate_strong_password()
    ldap_demo_teacher_password = generate_strong_password()
    ldap_demo_student_password = generate_strong_password()

    env_content = f"""# --- PROJECT ---
COMPOSE_PROJECT_NAME=sclab
PROJECT_NAME={PROJECT_NAME}
TZ=Europe/Madrid
DOMAIN_NAME={DOMAIN_NAME}

# --- IMAGES (PINNED) ---
OPENLDAP_IMAGE=osixia/openldap:1.5.0
PHPLDAPADMIN_IMAGE=osixia/phpldapadmin:0.9.0
MARIADB_IMAGE=mariadb:10.11
NEXTCLOUD_IMAGE=nextcloud:28.0-fpm-alpine
NGINX_IMAGE=nginx:1.26-alpine
PROMETHEUS_IMAGE=prom/prometheus:v2.53.4
CADVISOR_IMAGE=gcr.io/cadvisor/cadvisor:v0.49.1
GRAFANA_IMAGE=grafana/grafana:10.4.6
NODE_EXPORTER_IMAGE=prom/node-exporter:v1.8.2

# --- OPENLDAP ---
LDAP_ORGANISATION="Secure Cloud Lab"
LDAP_DOMAIN={DOMAIN_NAME}
LDAP_BASE_DN=dc=cloudlab,dc=local
LDAP_ADMIN_PASSWORD={ldap_admin_password}
LDAP_HOST=sclab_openldap

# --- PHPLDAPADMIN ---
PHPLDAPADMIN_HTTPS=false
PHPLDAPADMIN_LDAP_HOSTS=sclab_openldap
PHP_LDAPADMIN_PORT=8080

# --- DATABASE ---
MYSQL_ROOT_PASSWORD={mysql_root_password}
MYSQL_USER=nextcloud
MYSQL_PASSWORD={mysql_password}
MYSQL_DATABASE=nextcloud

# --- NEXTCLOUD ---
NEXTCLOUD_ADMIN_USER=ncadmin
NEXTCLOUD_ADMIN_PASSWORD={nextcloud_admin_password}
NEXTCLOUD_TRUSTED_DOMAINS=\"{DOMAIN_NAME} localhost 127.0.0.1\"
OVERWRITEHOST={DOMAIN_NAME}

# --- BACKUP ---
RESTIC_PASSWORD={restic_password}
RESTIC_REPOSITORY=./docker/backup/repo

# --- WEB ---
HTTP_PORT=80
HTTPS_PORT=443

# --- MONITORING ---
GRAFANA_PORT=3000
GF_SECURITY_ADMIN_USER=admin
GF_SECURITY_ADMIN_PASSWORD={grafana_admin_password}

# --- LDAP DEMO USERS ---
LDAP_DEMO_ADMIN_UID=admin1
LDAP_DEMO_ADMIN_CN="Admin One"
LDAP_DEMO_ADMIN_SN=One
LDAP_DEMO_ADMIN_PASSWORD={ldap_demo_admin_password}

LDAP_DEMO_TEACHER_UID=teacher1
LDAP_DEMO_TEACHER_CN="Teacher One"
LDAP_DEMO_TEACHER_SN=One
LDAP_DEMO_TEACHER_PASSWORD={ldap_demo_teacher_password}

LDAP_DEMO_STUDENT_UID=student1
LDAP_DEMO_STUDENT_CN="Student One"
LDAP_DEMO_STUDENT_SN=One
LDAP_DEMO_STUDENT_PASSWORD={ldap_demo_student_password}
"""

    with open(ENV_FILE, "w", encoding="utf-8") as handle:
        handle.write(env_content)

    print("[OK] .env file generated.")
    print(f"      Nextcloud admin user: ncadmin")
    print(f"      Nextcloud admin password: {nextcloud_admin_password}")


def generate_self_signed_cert():
    cert_dir = os.path.join(PROJECT_ROOT, "docker/nginx/certs")
    key_file = os.path.join(cert_dir, "nextcloud.key")
    crt_file = os.path.join(cert_dir, "nextcloud.crt")

    if os.path.exists(key_file) and os.path.exists(crt_file):
        print("[INFO] SSL certificate already exists. Skipping generation.")
        return

    print("[INFO] Generating self-signed SSL certificate...")
    openssl_cmd = "openssl"
    if os.name == "nt":
        git_openssl = r"C:\Program Files\Git\usr\bin\openssl.exe"
        if os.path.exists(git_openssl):
            openssl_cmd = git_openssl

    try:
        subprocess.run(
            [
                openssl_cmd,
                "req",
                "-x509",
                "-nodes",
                "-days",
                "365",
                "-newkey",
                "rsa:2048",
                "-keyout",
                key_file,
                "-out",
                crt_file,
                "-subj",
                f"/C=ES/ST=Madrid/L=Madrid/O=Secure Cloud Lab/CN={DOMAIN_NAME}",
            ],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        print("[OK] SSL certificate generated.")
    except FileNotFoundError:
        print("[ERROR] OpenSSL not found. Please install openssl.")
    except subprocess.CalledProcessError:
        print("[ERROR] Failed to generate SSL certificate.")


def main():
    print("=" * 64)
    print(f" Secure deployment bootstrap: {PROJECT_NAME}")
    print("=" * 64)

    create_structure()
    generate_env_file()
    generate_self_signed_cert()
    set_docker_permissions()
    configure_local_dns()

    print("\n[INFO] Setup finished.")
    try:
        start_now = input("[?] Start Docker services now? (y/N): ").strip().lower()
    except EOFError:
        start_now = "n"
        print("[INFO] Non-interactive session detected. Skipping automatic startup.")
    if start_now == "y":
        try:
            print("[INFO] Starting Docker Compose...")
            subprocess.run(["docker", "compose", "--env-file", ".env", "up", "-d"], check=True)
            print("=" * 64)
            print(f"[OK] Deployment complete. Open https://{DOMAIN_NAME}")
            print("=" * 64)
        except subprocess.CalledProcessError:
            print("[ERROR] Failed to start Docker Compose.")
    else:
        print("[INFO] Run manually: docker compose --env-file .env up -d")


if __name__ == "__main__":
    main()

