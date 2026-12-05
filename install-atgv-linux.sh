#!/usr/bin/env bash
# Install Linux build tools and optional isolated VS Code testing tools only.
set -euo pipefail
usage() {
    echo 'Usage: bash install-atgv-linux.sh [--build-only] [--test-user USER]'
    echo 'Default: install build tools and desktop test tooling; never run builds or tests.'
}
build_only=0
test_user="${SUDO_USER:-}"
args=("${@}")
while (($#)); do
    case "$1" in
        --build-only) build_only=1; shift ;;
        --test-user) [[ $# -ge 2 && -n "$2" ]] || { usage >&2; exit 2; }; test_user="$2"; shift 2 ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done
if ((EUID != 0)); then exec sudo -- bash "$0" "${args[@]}"; fi
[[ -r /etc/os-release ]] || { echo 'Linux distribution not detected.' >&2; exit 1; }
. /etc/os-release
case "${ID:-}" in ubuntu|debian) ;; *) echo 'Only Ubuntu and Debian are supported.' >&2; exit 1 ;; esac
arch=$(dpkg --print-architecture)
case "$arch" in amd64) vscode_arch=x64 ;; arm64) vscode_arch=arm64 ;; *) echo "Unsupported architecture: $arch" >&2; exit 1 ;; esac
export DEBIAN_FRONTEND=noninteractive
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
cd "$work"
apt-get update
apt-get install -y ca-certificates curl wget git unzip zip python3 python3-pip build-essential gnupg gh util-linux
# Keep an existing compatible Node runtime rather than replacing it unnecessarily.
node_ready() {
    command -v node >/dev/null && command -v npm >/dev/null && node -e 'const [a,b]=process.versions.node.split(".").map(Number); if(a<22||(a===22&&b<13))process.exit(1); new (require("node:sqlite").DatabaseSync)(":memory:").close()' >/dev/null 2>&1
}
if ! node_ready; then
    install -d -m 0755 /etc/apt/keyrings
    curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key -o "$work/nodesource.asc"
    gpg --batch --dearmor < "$work/nodesource.asc" > "$work/nodesource.gpg"
    install -m 0644 "$work/nodesource.gpg" /etc/apt/keyrings/atgv-nodesource.gpg
    # Do not add a competing repository when NodeSource is already configured.
    if ! grep -qE 'deb\.nodesource\.com/node_' /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources 2>/dev/null; then
        printf 'deb [arch=%s signed-by=/etc/apt/keyrings/atgv-nodesource.gpg] https://deb.nodesource.com/node_24.x nodistro main\n' "$arch" > /etc/apt/sources.list.d/atgv-node24.list
    fi
    apt-get update
    apt-get install -y nodejs
fi
node_ready || { echo 'Node.js 22.13+ with native SQLite and npm is required; check existing NodeSource configuration.' >&2; exit 1; }
if ! command -v codex >/dev/null; then npm install -g @openai/codex; fi
if ((build_only == 0)); then
    apt-get install -y xvfb xauth dbus-x11
    if ! command -v code >/dev/null; then
        curl -fsSL "https://update.code.visualstudio.com/latest/linux-deb-$vscode_arch/stable" -o "$work/code.deb"
        chmod 0755 "$work"
        chmod 0644 "$work/code.deb"
        apt-get install -y "$work/code.deb"
    fi
    # Root invocations default to a dedicated, unprivileged desktop test account.
    if [[ -z "$test_user" || "$test_user" == root ]]; then
        test_user=atgv-test
        if ! id "$test_user" >/dev/null 2>&1; then useradd --create-home --shell /bin/bash "$test_user"; fi
    fi
    [[ $(id -u "$test_user") -ne 0 ]] || { echo 'Desktop test user must not be root.' >&2; exit 1; }
    test_home=$(getent passwd "$test_user" | cut -d: -f6)
    [[ -n "$test_home" && -d "$test_home" ]] || { echo 'Desktop test user needs a home directory.' >&2; exit 1; }
    # Keep root-owned test tools in the dedicated server folder; do not
    # grant the unprivileged test user access to /root. Headless smoke stages
    # its own disposable source and profile outside the root home.
    server_home=$(getent passwd 0 | cut -d: -f6)
    [[ -n "$server_home" && -d "$server_home" ]] || { echo 'Cannot resolve root home.' >&2; exit 1; }
    server_base="$server_home/extension-library"
    tools="$server_base/test-tools"
    [[ ! -L "$server_base" && ! -L "$tools" ]] || { echo 'Unsafe test tools directory.' >&2; exit 1; }
    install -d -m 0700 "$server_base" "$tools"
    [[ $(stat -c %u "$server_base") == 0 && $(stat -c %u "$tools") == 0 ]] || { echo 'Unsafe test tools owner.' >&2; exit 1; }
    if [[ ! -f "$tools/node_modules/@vscode/test-electron/package.json" || ! -f "$tools/node_modules/playwright/package.json" ]]; then
        npm install --prefix "$tools" --save-exact --ignore-scripts --no-audit --no-fund @vscode/test-electron playwright
    fi
    node "$tools/node_modules/playwright/cli.js" install-deps chromium
    # Download browser files only; never launch Chromium as root.
    [[ ! -L "$tools/browsers" ]] || { echo 'Unsafe browser cache.' >&2; exit 1; }
    PLAYWRIGHT_BROWSERS_PATH="$tools/browsers" node "$tools/node_modules/playwright/cli.js" install chromium
    echo "Optional desktop tooling: $tools; test user: $test_user"
fi
printf '\nInstallation complete. Authenticate as the release user when needed: gh auth login; codex login.\n'
echo 'No repositories cloned, no ATGV tests or releases executed, and no scheduler configured.'
