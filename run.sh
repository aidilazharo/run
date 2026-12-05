#!/usr/bin/env bash
# Independent server launcher from aidilazharo/run. Install as ~/run.sh (for root: /root/run.sh).
set -euo pipefail
umask 077
export GIT_TERMINAL_PROMPT=0
export PATH="${HOME:-/nonexistent}/.local/bin:${HOME:-/nonexistent}/.npm-global/bin:${HOME:-/nonexistent}/bin:${PATH:-/usr/local/bin:/usr/bin:/bin}:/usr/local/bin:/usr/bin:/bin"
LAUNCH_HOME="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
BASE="$LAUNCH_HOME/extension-library"
REPO="$BASE/aiatech-assist"
LOCK="$BASE/.atgv-launcher.lock"
TARGET="$BASE/server-runner.sh"
LOGROOT="$LAUNCH_HOME/logs"
LAUNCH_LOG=''
LAUNCH_MODE="${1:-}"
tmp=''
launch_log(){
  local line
  line="$(date -u '+%Y-%m-%dT%H:%M:%SZ') [ATGV launcher] $*"
  printf '%s\n' "$line"
  if [[ -n "$LAUNCH_LOG" ]]; then printf '%s\n' "$line" >> "$LAUNCH_LOG"; fi
}
fail(){ launch_log "ERROR: $*" >&2; exit 1; }
finish(){
  local rc="$1"
  if [[ -n "$tmp" ]]; then rm -f -- "$tmp" || true; fi
  launch_log "Exit status: $rc" || true
}
# Capture console output without recording configured secrets. Detailed
# build/test logs remain the authoritative issue-linked evidence.
log_stream(){
  python3 -u -c '
import os,re,sys
keys=("GITHUB_PAT","GH_TOKEN","GITHUB_TOKEN","GITHUB_USER_EMAIL","ATLASSIAN_USER_EMAIL","ATLASSIAN_API_TOKEN","JIRA_API_TOKEN","OPENAI_API_KEY","CODEX_API_KEY")
values=sorted({os.environ.get(k,"") for k in keys}-{""},key=len,reverse=True)
with open(sys.argv[1],"a",encoding="utf-8") as log:
    for line in sys.stdin:
        for value in values: line=line.replace(value,"[REDACTED]")
        line=re.sub(r"(?i)\b(Bearer|Basic)\s+[A-Za-z0-9+/_=.-]+",r"\1 [REDACTED]",line)
        line=re.sub(r"\b(?:gh[pousr]_|github_pat_|sk-|ATATT)[A-Za-z0-9_-]+","[REDACTED]",line)
        line=re.sub(r"(https?://)[^\s/@]+:[^\s/@]+@",r"\1[REDACTED]@",line)
        log.write(line);log.flush()
        sys.stdout.write(line);sys.stdout.flush()
' "$LAUNCH_LOG"
}
usage(){ cat <<'EOF'
Usage: ~/run.sh [MODE]
  (none)          Check main revisions; test/build only new or unverified source
  --update-modules Refresh required build tools only (force daily maintenance)
  --clean-logs     Delete eligible completed logs from previous Malaysian days
  --consolidate-logs Move recognized legacy logs into the central log directory
  --test-projects Sync and test the three sibling projects only (no servers)
  --run-projects  Compatibility alias for --test-projects
  --projects      Check/clone esports, phd and schoolday; report remote status
  --sync-projects Check/clone and fast-forward clean main checkouts only
  --build-full    Full tests; version increment when weekday release rules permit
  --build-package Package only; no base version increment or AI source repair
  --headless      Real isolated VS Code extension-host smoke test
  --br-upload     Local BR document import and chunking test
  --health-only   Server, repositories and test module health
  --issues        Report failures and reconcile linked resolved logs
  --cleanup       Consolidate positively identified ATGV files from parent home
  --check         Validate fetched scripts without running builds
  --help          Show this menu
EOF
}
case "${1:-}" in ''|--projects|--sync-projects|--run-projects|--test-projects|--update-modules|--clean-logs|--consolidate-logs|--check|--health-only|--build-full|--build-package|--headless|--br-upload|--issues|--cleanup) ;; --help|-h) usage; exit 0 ;; *) usage >&2; exit 2 ;; esac
[[ $# -le 1 ]] || fail 'Unexpected arguments.'
for tool in git flock mktemp chmod mv bash stat python3 date mkdir timeout find; do command -v "$tool" >/dev/null || fail "Missing command: $tool"; done
[[ ! -L "$LOGROOT" ]] || fail 'Unsafe logs directory symlink.'
mkdir -p -- "$LOGROOT"
[[ -d "$LOGROOT" && -O "$LOGROOT" ]] || fail 'Logs directory must be owned by the launcher.'
chmod 700 -- "$LOGROOT"
[[ "$LAUNCH_HOME" == "$(cd -- "${HOME:?HOME required}" && pwd -P)" ]] || fail 'Install run.sh directly in the server home directory.'
# One durable server log root for all subprocesses; npm console output is
# captured by log_stream, so disable its separate persistent debug files.
export ATGV_SERVER_LOG_ROOT="$LOGROOT"
export npm_config_logs_max=0 NPM_CONFIG_LOGS_MAX=0
LAUNCH_LOG="$(mktemp "$LOGROOT/run-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXXXX.log")"
trap 'finish "$?"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
launch_log "Started mode: ${1:-scheduled}"
launch_log "Session log: $LAUNCH_LOG"
[[ -d "$BASE" && ! -L "$BASE" && -O "$BASE" ]] || fail "Missing or unsafe extension-library directory. Install run.sh in its parent directory."
[[ ! -L "$LOCK" && ( ! -e "$LOCK" || ( -f "$LOCK" && -O "$LOCK" ) ) ]] || fail 'Unsafe launcher lock.'
exec 9>>"$LOCK"
if ! flock -n 9; then launch_log 'Already running; skipped.'; exit 0; fi
# Move only recognizable completed legacy logs and their receipts, never
# application data, active/unknown logs, tracked files, links or collisions.
consolidate_logs(){
  local release_lock="$BASE/.atgv-release.lock"
  [[ ! -L "$release_lock" && ( ! -e "$release_lock" || ( -f "$release_lock" && -O "$release_lock" ) ) ]] || return 1
  (
    exec 7>>"$release_lock"
    if ! flock -n 7; then launch_log 'Legacy log consolidation deferred: release build active.'; exit 0; fi
    python3 - "$LAUNCH_HOME" "$LOGROOT" <<'CONSOLIDATE_LOGS' | log_stream
import datetime as dt
import json
import os
from pathlib import Path
import re
import stat
import subprocess
import sys

home, root = map(Path, sys.argv[1:])
base = home / 'extension-library'
projects = [home / name / name for name in ('esports', 'phd', 'schoolday')]
checkouts = [base / 'aiatech-assist', base / 'tech-stacks-skills', *projects]
sources = [base / 'logs', home / 'test-logs']
for checkout in checkouts:
    sources.extend([checkout / 'logs', checkout / 'test-logs'])
for name in ('esports', 'phd', 'schoolday'):
    sources.append(home / name / 'logs')
pattern = re.compile(r'(?:run-\d{8}T\d{6}Z-[A-Za-z0-9]+|(?:esports|phd|schoolday)-(?:test|runner)-\d{8}T\d{6}Z-[A-Za-z0-9]+|server-[A-Za-z0-9_-]+-\d{8}T\d{6}Z-[A-Za-z0-9]+|build-atgv-release-\d{8}-\d{6}-\d+-release)\.log')
today = dt.datetime.now(dt.timezone(dt.timedelta(hours=8))).date()
def regular(p):
    st = p.lstat()
    return st if stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid() and st.st_nlink == 1 else None
def safe_dir(p):
    if p == home:
        return p.is_dir() and not p.is_symlink()
    return p.is_dir() and not p.is_symlink() and p.stat().st_uid == os.getuid() and safe_dir(p.parent)
def exists(p):
    return p.exists() or p.is_symlink()
def tracked(p, checkout):
    if checkout is None:
        return False
    result = subprocess.run(['git','-C',str(checkout),'ls-files','--',str(p.relative_to(checkout))],capture_output=True,text=True,timeout=15)
    return result.returncode != 0 or bool(result.stdout.strip())
def move_pair(pair):
    # Hardlink first, then unlink originals: no overwrite, retain the original
    # on collision/error. Same filesystem required; never copy partial logs.
    linked = []
    try:
        for p in pair:
            dest = root / p.name
            os.link(p, dest, follow_symlinks=False)
            linked.append(dest)
    except OSError:
        for dest in linked:
            dest.unlink()
        raise
    # If interrupted here, both names preserve the same original bytes.
    for p in pair:
        p.unlink()
moved = retained = errors = 0
for source in sources:
    if not exists(source):
        continue
    if not safe_dir(source):
        print('REVIEW unsafe legacy log directory:', source)
        retained += 1
        continue
    checkout = next((p for p in checkouts if source.parent == p), None)
    for p in sorted(source.iterdir()):
        if not pattern.fullmatch(p.name):
            retained += 1
            continue
        try:
            st = regular(p)
            if st is None or dt.datetime.fromtimestamp(st.st_mtime,dt.timezone(dt.timedelta(hours=8))).date() >= today:
                retained += 1
                continue
            receipt = p.with_name(p.name + '.json')
            pair = [p]
            if exists(receipt):
                meta = regular(receipt)
                if meta is None or meta.st_size > 65536:
                    retained += 1
                    continue
                data = json.loads(receipt.read_text())
                if data.get('schema') != 1 or data.get('log') != p.name or type(data.get('exit')) is not int:
                    retained += 1
                    continue
                pair.append(receipt)
            else:
                with p.open('rb') as f:
                    f.seek(max(0, st.st_size - 8192))
                    last = f.read().decode('utf-8',errors='replace').strip().splitlines()
                if not last or not re.search(r'(?:\[ATGV launcher\] Exit status: |(?:esports|phd|schoolday): test exit status: )\d+$',last[-1]):
                    retained += 1
                    continue
            if any(exists(root / q.name) or tracked(q,checkout) for q in pair):
                retained += 1
                continue
            latest = regular(p)
            if latest is None or (latest.st_ino,latest.st_size,latest.st_mtime_ns) != (st.st_ino,st.st_size,st.st_mtime_ns):
                retained += 1
                continue
            move_pair(pair)
            moved += 1
            print('Consolidated legacy log:', p.name)
        except (OSError, ValueError, AttributeError, subprocess.SubprocessError):
            errors += 1
            print('WARNING: legacy log retained:', p.name)
    if not any(source.iterdir()) and (checkout is None or not tracked(source,checkout)):
        try:
            source.rmdir()
        except OSError:
            pass
print(f'Central log consolidation: moved={moved}, retained={retained}, errors={errors}')
sys.exit(1 if errors else 0)
CONSOLIDATE_LOGS
  )
}
case "${1:-}" in
  --consolidate-logs) consolidate_logs; exit $? ;;
  ''|--build-full|--build-package|--test-projects|--run-projects|--clean-logs)
    consolidate_logs || launch_log 'WARNING: legacy log consolidation incomplete; continuing.'
    ;;
esac
# Delete only recognized, completed, successful logs from earlier MYT days.
# The current session, failed/incomplete runs and issue receipts remain intact.
clean_daily_logs(){
  local force="$1" day marker stamp
  day=$(TZ=Asia/Kuala_Lumpur date +%F)
  marker="$BASE/.atgv-logs-cleaned-day"
  [[ ! -L "$marker" && ( ! -e "$marker" || ( -f "$marker" && -O "$marker" ) ) ]] || { launch_log 'ERROR: unsafe log cleanup marker.'; return 1; }
  if [[ "$force" != 1 && -f "$marker" && "$(cat "$marker")" == "$day" ]]; then return 0; fi
  launch_log "===== DAILY LOG CLEANUP ($day MYT) ====="
  if ! python3 - "$LOGROOT" "$LAUNCH_LOG" <<'DAILY_LOG_CLEANUP' | log_stream
import datetime as dt
import json
import os
from pathlib import Path
import re
import stat
import sys

root, current = map(Path, sys.argv[1:])
tz = dt.timezone(dt.timedelta(hours=8))
today = dt.datetime.now(tz).date()
launcher = re.compile(r'run-\d{8}T\d{6}Z-[A-Za-z0-9]+\.log')
project = re.compile(r'(?:esports|phd|schoolday)-test-\d{8}T\d{6}Z-[A-Za-z0-9]+\.log')
receipt_log = re.compile(r'(?:server-(?:full|package|headless|br|auto)-\d{8}T\d{6}Z-[A-Za-z0-9]+\.log|build-atgv-release-\d{8}-\d{6}-\d+-release\.log)')

def owned_regular(path):
    st = path.lstat()
    return st if stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid() and st.st_nlink == 1 else None

def final_line(path, size):
    with path.open('rb') as f:
        f.seek(max(0, size - 8192))
        lines = f.read().decode('utf-8', errors='replace').splitlines()
    return next((line for line in reversed(lines) if line.strip()), '')

removed = retained = errors = 0
saved_bytes = 0
for path in sorted(root.iterdir()):
    if path == current or not (launcher.fullmatch(path.name) or project.fullmatch(path.name) or receipt_log.fullmatch(path.name)):
        continue
    try:
        st = owned_regular(path)
        if st is None or dt.datetime.fromtimestamp(st.st_mtime, tz).date() >= today:
            continue
        receipt = path.with_name(path.name + '.json')
        if receipt.exists() or receipt.is_symlink():
            meta = owned_regular(receipt)
            if meta is None or meta.st_size > 65536:
                retained += 1
                continue
            info = json.loads(receipt.read_text(encoding='utf-8'))
            success = (info.get('schema') == 1 and info.get('log') == path.name
                       and type(info.get('exit')) is int and info['exit'] == 0
                       and not info.get('issue'))
        elif launcher.fullmatch(path.name):
            success = bool(re.fullmatch(r'\S+ \[ATGV launcher\] Exit status: 0', final_line(path, st.st_size)))
        elif project.fullmatch(path.name):
            name = path.name.split('-', 1)[0]
            success = final_line(path, st.st_size) == name + ': test exit status: 0'
        else:
            success = False
        if not success:
            retained += 1
            continue
        # Do not remove files changed since inspection.
        latest = owned_regular(path)
        if latest is None or (latest.st_ino, latest.st_mtime_ns, latest.st_size) != (st.st_ino, st.st_mtime_ns, st.st_size):
            retained += 1
            continue
        path.unlink()
        removed += 1
        saved_bytes += st.st_size
        print('Deleted completed log: ' + path.name)
    except (OSError, ValueError, AttributeError):
        errors += 1
        print('WARNING: log cleanup deferred for ' + path.name)
print(f'Daily log cleanup: deleted={removed}, bytes_reclaimed={saved_bytes}, retained={retained}, errors={errors}')
sys.exit(1 if errors else 0)
DAILY_LOG_CLEANUP
  then return 1; fi
  stamp=$(mktemp "$BASE/.atgv-logs-cleaned-day.XXXXXXXX") || return 1
  printf '%s\n' "$day" > "$stamp" && mv -fT -- "$stamp" "$marker" || { rm -f -- "$stamp"; return 1; }
}
case "${1:-}" in
  --clean-logs) clean_daily_logs 1; exit $? ;;
  ''|--build-full|--build-package|--test-projects|--run-projects)
    clean_daily_logs 0 || launch_log 'WARNING: daily log cleanup incomplete; continuing.'
    ;;
esac
# Daily, narrowly scoped maintenance under the launcher lock. Never upgrade
# the whole OS or mutate project manifests/lockfiles. A failure is visible but
# must not prevent independent source tests or the ATGV release pipeline.
maintain_modules(){
  local force="$1" day marker managed stage backup npm_major rc=0
  day=$(TZ=Asia/Kuala_Lumpur date +%F)
  marker="$BASE/.atgv-modules-day"
  managed="$BASE/managed-build-tools"
  [[ ! -L "$marker" && ( ! -e "$marker" || ( -f "$marker" && -O "$marker" ) ) ]] || { launch_log 'ERROR: unsafe module maintenance marker.'; return 1; }
  [[ ! -L "$managed" && ( ! -e "$managed" || ( -d "$managed" && -O "$managed" && -f "$managed/.atgv-managed" && ! -L "$managed/.atgv-managed" ) ) ]] || { launch_log 'ERROR: unsafe managed tool directory.'; return 1; }
  if [[ -d "$managed" ]]; then export PATH="$managed/node_modules/.bin:$PATH"; fi
  if [[ "$force" != 1 && -f "$marker" && "$(cat "$marker")" == "$day" ]] &&
     command -v php >/dev/null && command -v npm >/dev/null && command -v codex >/dev/null &&
     node -e 'const [a,b]=process.versions.node.split(".").map(Number);if(a<22||(a===22&&b<13))process.exit(1);new(require("node:sqlite").DatabaseSync)(":memory:").close()' >/dev/null 2>&1; then
    launch_log "Required modules already maintained for $day; skip repeated updates."
    return 0
  fi
  launch_log '===== REQUIRED MODULE MAINTENANCE ====='
  if (( EUID == 0 )) && command -v apt-get >/dev/null && command -v apt-cache >/dev/null; then
    # Only build/test utilities; do not apt upgrade, dist-upgrade, autoremove or reboot.
    local packages=(ca-certificates curl git unzip zip python3 python3-pip python3-venv build-essential util-linux gh php-cli php-mysql php-curl php-mbstring php-xml php-zip composer)
    if timeout --kill-after=30s 300s env DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=30 update 9>&- 2>&1 | log_stream; then
      local candidate current major minor
      candidate=$(apt-cache policy nodejs | awk '/Candidate:/{print $2;exit}')
      current=$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || true)
      if [[ "$candidate" =~ ^([0-9]+:)?([0-9]+)\.([0-9]+) ]]; then
        major=$((10#${BASH_REMATCH[2]})); minor=$((10#${BASH_REMATCH[3]}))
        # Install a compatible candidate if missing; otherwise stay on the active major.
        if (( major > 22 || (major == 22 && minor >= 13) )) && [[ -z "$current" || "$current" == "$major" ]]; then
          packages+=(nodejs)
        else
          launch_log "Node.js candidate $candidate not selected (compatibility/major policy)."
        fi
      fi
      timeout --kill-after=30s 600s env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l apt-get -o DPkg::Lock::Timeout=30 install -y --no-remove --no-install-recommends "${packages[@]}" 9>&- 2>&1 | log_stream || rc=1
    else
      launch_log 'WARNING: apt metadata update failed; existing tools retained.'
      rc=1
    fi
  else
    launch_log 'WARNING: OS module update requires root and apt; retaining installed system tools.'
    rc=1
  fi
  if ! node -e 'const [a,b]=process.versions.node.split(".").map(Number);if(a<22||(a===22&&b<13))process.exit(1);new(require("node:sqlite").DatabaseSync)(":memory:").close()' >/dev/null 2>&1 || ! command -v npm >/dev/null; then
    launch_log 'ERROR: Node.js 22.13+ with SQLite and npm required; run the dedicated install-atgv-linux.sh --build-only from https://github.com/aidilazharo/run to provision a compatible runtime.'
    return 1
  fi
  npm_major=$(npm --version | cut -d. -f1) || return 1
  [[ "$npm_major" =~ ^[0-9]+$ ]] || return 1
  # Stage npm (same major) and the official Codex CLI separately; activate only
  # after both executable checks succeed. Do not overwrite system/global npm.
  stage=$(mktemp -d "$BASE/.atgv-tools-stage.XXXXXXXX") || return 1
  if (unset GITHUB_PAT GH_TOKEN GITHUB_TOKEN ATLASSIAN_API_TOKEN JIRA_API_TOKEN OPENAI_API_KEY CODEX_API_KEY GITHUB_USER_EMAIL ATLASSIAN_USER_EMAIL
      cd "$stage" && timeout --kill-after=15s 600s npm install --prefix "$stage" --no-save --package-lock=false --ignore-scripts --engine-strict --no-audit --no-fund "npm@$npm_major" @openai/codex@latest 9>&-
     ) 2>&1 | log_stream &&
     timeout 15s "$stage/node_modules/.bin/npm" --version 9>&- 2>&1 | log_stream &&
     timeout 15s "$stage/node_modules/.bin/codex" --version 9>&- 2>&1 | log_stream; then
    printf '%s\n' 'ATGV managed tools' > "$stage/.atgv-managed"
    backup=''
    if [[ -d "$managed" ]]; then
      backup=$(mktemp -d "$BASE/.atgv-tools-previous.XXXXXXXX") || return 1
      if ! mv -T -- "$managed" "$backup/tools"; then rm -rf -- "$stage" "$backup"; return 1; fi
    fi
    if mv -T -- "$stage" "$managed"; then
      [[ -z "$backup" ]] || rm -rf -- "$backup"
      export PATH="$managed/node_modules/.bin:$PATH"
      launch_log 'Compatible npm and Codex CLI refreshed and verified.'
    else
      [[ -z "$backup" ]] || mv -T -- "$backup/tools" "$managed"
      rm -rf -- "$stage"
      return 1
    fi
  else
    launch_log 'WARNING: managed npm/Codex update failed; previous tools retained.'
    rm -rf -- "$stage"
    rc=1
  fi
  for tool in node npm python3 php git gh codex composer; do
    if command -v "$tool" >/dev/null; then
      launch_log "$tool: $(timeout 10s "$tool" --version 9>&- 2>/dev/null | head -n 1 || true)"
    else
      launch_log "ERROR: required tool missing: $tool"
      rc=1
    fi
  done
  if (( rc == 0 )); then
    local stamp
    stamp=$(mktemp "$BASE/.atgv-modules-day.XXXXXXXX") || return 1
    printf '%s\n' "$day" > "$stamp" && mv -fT -- "$stamp" "$marker" || { rm -f -- "$stamp"; return 1; }
    launch_log "Required module maintenance complete: $day"
  fi
  return "$rc"
}
module_rc=0
modules_checked=0
# Defer expensive tool maintenance until there is real work (or explicit request).
ensure_modules_for_work(){
  if (( modules_checked )); then return 0; fi
  modules_checked=1
  maintain_modules 0 || { module_rc=$?; launch_log 'WARNING: module maintenance incomplete; continue independent tests/build with available tools.'; }
}
managed_tools="$BASE/managed-build-tools"
if [[ -d "$managed_tools" && ! -L "$managed_tools" && -O "$managed_tools" && -f "$managed_tools/.atgv-managed" && ! -L "$managed_tools/.atgv-managed" ]]; then
  export PATH="$managed_tools/node_modules/.bin:$PATH"
fi
if [[ "$LAUNCH_MODE" == --update-modules ]]; then maintain_modules 1 || module_rc=$?; exit "$module_rc"; fi
# Load dotenv only within a retry subprocess after a remote authentication error.
load_credentials(){
  local cred="$LAUNCH_HOME/credentials/.env" line key value
  [[ -d "$LAUNCH_HOME/credentials" && ! -L "$LAUNCH_HOME/credentials" && -O "$LAUNCH_HOME/credentials" && -f "$cred" && ! -L "$cred" && -O "$cred" ]] || { launch_log 'ERROR: credentials/.env missing or unsafe.'; return 1; }
  [[ "$(stat -c %a "$LAUNCH_HOME/credentials")" == 700 && "$(stat -c %a "$cred")" =~ ^[46]00$ ]] || { launch_log 'ERROR: credentials require directory mode 700 and file mode 600 or 400.'; return 1; }
  while IFS= read -r line || [[ -n "$line" ]]; do
    line=${line%$'\r'}
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    [[ "$line" =~ ^(GITHUB_USER_EMAIL|GITHUB_PAT|ATLASSIAN_USER_EMAIL|ATLASSIAN_API_TOKEN)=(.*)$ ]] || { launch_log 'ERROR: invalid dotenv syntax.'; return 1; }
    key=${BASH_REMATCH[1]}; value=${BASH_REMATCH[2]}
    if [[ "$value" == \"*\" || "$value" == \'*\' ]]; then value=${value:1:${#value}-2}; fi
    [[ -n "$value" && ! "$value" =~ [[:space:]] ]] || { launch_log 'ERROR: invalid dotenv value.'; return 1; }
    printf -v "$key" '%s' "$value"; export "$key"
  done < "$cred"
  if [[ -n "${GITHUB_PAT:-}" ]]; then
    command -v gh >/dev/null || { launch_log 'ERROR: GitHub CLI required for PAT fallback.'; return 1; }
    export GH_TOKEN="$GITHUB_PAT"
    export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=credential.https://github.com.helper GIT_CONFIG_VALUE_0='' GIT_CONFIG_KEY_1=credential.https://github.com.helper GIT_CONFIG_VALUE_1='!gh auth git-credential'
  fi
  launch_log 'Authentication fallback: protected credentials loaded for this operation only.'
}
auth_error(){
  grep -Eiq 'HTTP[^[:digit:]]*(401|403)([^[:digit:]]|$)|returned error: (401|403)([^[:digit:]]|$)|(^|[[:space:]])403[[:space:]]+Forbidden|remote:.*(permission.*denied|access.*denied|not authorized|authentication failed|write access.*not granted)|permission denied \(publickey|authentication failed for|could not read Username|not logged into any GitHub hosts|not authenticated|GH_TOKEN environment variable|bad credentials' "$1"
}
# Retry read-only/network preparation once, never on local filesystem errors.
# Captured output is redacted before it reaches the persistent transcript.
AUTH_FALLBACK_USED=0
auth_retry(){
  local output rc=0
  output=$(mktemp "$LOGROOT/.auth-attempt.XXXXXXXX") || return 1
  "$@" > "$output" 2>&1 || rc=$?
  if ! log_stream < "$output"; then rm -f -- "$output"; return 1; fi
  if (( rc != 0 )) && auth_error "$output"; then
    rm -f -- "$output"
    launch_log 'Remote authentication/permission error; retrying once with credentials/.env.'
    if (load_credentials && "$@" 2>&1 | log_stream); then AUTH_FALLBACK_USED=1; return 0; fi
    return 1
  fi
  rm -f -- "$output"
  return "$rc"
}
project_git(){
  timeout --kill-after=10s 300s git -c core.hooksPath=/dev/null -c core.fsmonitor=false "$@"
}
# Finite CI-style checks only. Development server-runner.sh scripts intentionally
# start long-lived servers and are never invoked by this scheduled launcher.
run_project(){
  local name="$1" dir="$2" output rc=0
  output=$(mktemp "$LOGROOT/$name-test-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXXXX.log") || return 1
  launch_log "$name: testing synchronized source (no persistent servers); log: $output"
  # The timeout owns the test process group; the children cannot inherit the
  # launcher lock. Never pass fallback GitHub/Atlassian credentials to tests.
  timeout --kill-after=15s 1800s bash -s -- "$name" "$dir" 9>&- 2>&1 <<'PROJECT_TESTS' | log_stream | tee "$output" || rc=$?
set -euo pipefail
name="$1"
cd -- "$2"
unset GITHUB_PAT GH_TOKEN GITHUB_TOKEN ATLASSIAN_API_TOKEN JIRA_API_TOKEN OPENAI_API_KEY CODEX_API_KEY GITHUB_USER_EMAIL ATLASSIAN_USER_EMAIL
require(){ command -v "$1" >/dev/null || { echo "ERROR: $1 is required for $name tests." >&2; exit 1; }; }
case "$name" in
  esports)
    require php
    require node
    php -r 'exit(PHP_VERSION_ID >= 80100 ? 0 : 1);'
    git ls-files -z -- '*.php' | xargs -0 -r -n1 php -l
    git ls-files -z -- 'assets/js/*.js' 'api/*.js' | xargs -0 -r -n1 node --check
    shopt -s nullglob
    tests=(tests/*_test.php)
    (( ${#tests[@]} > 0 )) || { echo 'ERROR: no esports regression tests found' >&2; exit 1; }
    for test in "${tests[@]}"; do php "$test"; done
    if git grep -nE 'transactionalSMS/send|BREVO_SMS_SENDER|registrationSendSmsCode|sendBrevoSmsVerification|registrationRequestSmsCodeWithEmailFallback' -- '*.php'; then
      echo 'ERROR: Registration SMS transport unexpectedly remains' >&2; exit 1
    else
      status=$?; [[ "$status" == 1 ]] || exit "$status"
    fi
    ;;
  phd)
    require python3
    require node
    test -s docs/index.html
    test -s docs/assets/site.css
    node --check docs/assets/site.js
    python3 scripts/validate_site.py
    python3 -c "import xml.etree.ElementTree as E; E.parse('docs/sitemap.xml')"
    ;;
  schoolday)
    require node
    require npm
    require python3
    node -e 'if (Number(process.versions.node.split(".")[0]) < 22) process.exit(1)'
    # Use the ignored dependency location already used by the project runner.
    venv="$PWD/node_modules/.schoolday-logos"
    [[ -x "$venv/bin/python" ]] || python3 -m venv "$venv"
    "$venv/bin/python" -m pip install --upgrade --disable-pip-version-check -r scripts/logo-requirements.txt
    "$venv/bin/python" scripts/generate-logos.py
    for app in web api signalling; do
      (
        cd "apps/$app"
        if [[ -f package-lock.json ]]; then
          npm ci --no-audit --no-fund --include=dev
        else
          npm install --no-package-lock --no-audit --no-fund --include=dev
        fi
        npm test
        if [[ "$app" != signalling ]]; then npm run build; fi
      )
    done
    ;;
  *) echo "ERROR: unknown project $name" >&2; exit 2 ;;
esac
echo "$name: finite tests completed successfully."
PROJECT_TESTS
  if (( rc == 124 || rc == 137 )); then launch_log "$name: test deadline exceeded; continue independent work."; fi
  printf '%s: test exit status: %s\n' "$name" "$rc" >> "$output" || { launch_log "$name: ERROR writing test completion marker."; return 1; }
  launch_log "$name: test exit status: $rc"
  return "$rc"
}
check_project(){
  local name="$1" action="$2" parent="$LAUNCH_HOME/$1" dir="$LAUNCH_HOME/$1/$1" url="https://github.com/aidilazharo/$1.git"
  local origin root dirty branch counts ahead behind source marker stamp
  AUTH_FALLBACK_USED=0
  launch_log "===== Project: $name ($dir) ====="
  if [[ -L "$parent" || ( -e "$parent" && ( ! -d "$parent" || ! -O "$parent" ) ) ]]; then
    launch_log "$name: ERROR unsafe parent; untouched."; return 1
  fi
  if [[ -e "$parent/.git" || -L "$parent/.git" ]]; then
    launch_log "$name: ERROR legacy flat checkout; migrate it to $dir before running. Nothing moved."; return 1
  fi
  if [[ -L "$dir" || ( -e "$dir" && ( ! -d "$dir" || ! -O "$dir" ) ) ]]; then
    launch_log "$name: ERROR unsafe nested folder; untouched."; return 1
  fi
  if [[ ! -d "$dir" || -z "$(find "$dir" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
    if [[ "$action" == audit ]]; then launch_log "$name: nested checkout missing or empty; use --projects to clone."; return 1; fi
    mkdir -p -- "$parent" || return 1
    if ! auth_retry project_git clone --branch main --single-branch -- "$url" "$dir"; then
      launch_log "$name: ERROR clone failed."; return 1
    fi
    launch_log "$name: cloned main."
  fi
  if [[ -L "$dir/.git" ]] || ! root=$(project_git -C "$dir" rev-parse --show-toplevel 2>/dev/null) || [[ "$root" != "$dir" ]]; then
    launch_log "$name: ERROR not its own Git checkout; existing files preserved."; return 1
  fi
  origin=$(project_git -C "$dir" config --get-all remote.origin.url) || { launch_log "$name: ERROR no origin."; return 1; }
  case "$origin" in
    "https://github.com/aidilazharo/$name"|"$url"|"git@github.com:aidilazharo/$name.git"|"ssh://git@github.com/aidilazharo/$name.git") ;;
    *) launch_log "$name: ERROR unexpected origin; untouched."; return 1 ;;
  esac
  # Fetch using the allowlisted HTTPS URL, so PAT fallback can also work for SSH clones.
  if ! auth_retry project_git -C "$dir" fetch --no-tags "$url" '+refs/heads/main:refs/remotes/origin/main'; then
    launch_log "$name: ERROR fetch failed; local files preserved."; return 1
  fi
  if ! dirty=$(project_git -C "$dir" status --porcelain --untracked-files=normal) ||
     ! branch=$(project_git -C "$dir" branch --show-current) ||
     ! counts=$(project_git -C "$dir" rev-list --left-right --count HEAD...refs/remotes/origin/main); then
    launch_log "$name: ERROR unable to inspect checkout."; return 1
  fi
  read -r ahead behind <<< "$counts"
  launch_log "$name: branch=${branch:-detached}; ahead=$ahead; behind=$behind; local changes=$([[ -n "$dirty" ]] && echo yes || echo no)."
  if [[ "$action" == sync || "$action" == run ]]; then
    if [[ "$branch" != main || -n "$dirty" || "$ahead" != 0 ]]; then
      launch_log "$name: UPDATE/RUN SKIPPED (local changes, non-main branch or local commits); untouched."; return 1
    fi
    if [[ "$behind" != 0 ]]; then
      if ! project_git -C "$dir" merge --ff-only --no-overwrite-ignore refs/remotes/origin/main 2>&1 | log_stream; then
        launch_log "$name: ERROR fast-forward refused."; return 1
      fi
    fi
    [[ "$(project_git -C "$dir" rev-parse HEAD)" == "$(project_git -C "$dir" rev-parse refs/remotes/origin/main)" ]] || return 1
    launch_log "$name: synchronized main at $(project_git -C "$dir" rev-parse --short HEAD)."
    if [[ "$action" == run ]]; then
      source=$(project_git -C "$dir" rev-parse HEAD) || return 1
      [[ "$source" =~ ^[a-f0-9]{40}$ ]] || return 1
      marker="$BASE/.atgv-project-$name-tested"
      [[ ! -L "$marker" && ( ! -e "$marker" || ( -f "$marker" && -O "$marker" ) ) ]] || { launch_log "$name: ERROR unsafe test checkpoint."; return 1; }
      if [[ -z "$LAUNCH_MODE" && -f "$marker" && "$(cat "$marker")" == "$source" ]]; then
        launch_log "$name: NO NEW CODE; tests already passed for $source; skipped."
        return 0
      fi
      ensure_modules_for_work
      run_project "$name" "$dir" || return $?
      [[ "$(project_git -C "$dir" rev-parse HEAD)" == "$source" && -z "$(project_git -C "$dir" status --porcelain --untracked-files=normal)" ]] || { launch_log "$name: ERROR checkout changed during tests; checkpoint not saved."; return 1; }
      stamp=$(mktemp "$BASE/.atgv-project-$name.XXXXXXXX") || return 1
      printf '%s\n' "$source" > "$stamp" && mv -fT -- "$stamp" "$marker" || { rm -f -- "$stamp"; return 1; }
      launch_log "$name: successful test checkpoint saved for $source."
    fi
  elif [[ "$behind" != 0 ]]; then
    launch_log "$name: remote updates available; use --sync-projects to apply safely."
  fi
  return 0
}
project_rc=$module_rc
case "${1:-}" in
  ''|--projects|--sync-projects|--run-projects|--test-projects|--health-only)
    action=check
    case "${1:-}" in ''|--run-projects|--test-projects) action=run ;; --sync-projects) action=sync ;; --health-only) action=audit ;; esac
    for name in esports phd schoolday; do
      check_project "$name" "$action" || project_rc=1
    done
    if (( module_rc != 0 )); then project_rc=1; fi
    launch_log "Project checks exit status: $project_rc"
    case "${1:-}" in --projects|--sync-projects|--run-projects|--test-projects) exit "$project_rc" ;; esac
    ;;
esac
AUTH_FALLBACK_USED=0
[[ -d "$REPO" && ! -L "$REPO" ]] || fail 'Missing or unsafe extension checkout.'
[[ "$(git -C "$REPO" rev-parse --show-toplevel)" == "$REPO" ]] || fail 'Invalid extension checkout root.'
if git -C "$BASE" rev-parse --is-inside-work-tree >/dev/null 2>&1; then fail 'Install outside Git checkouts.'; fi
origin="$(git -C "$REPO" remote get-url --all origin)" || fail 'Missing origin.'
case "$origin" in https://github.com/aidilazharo/aiatech-assist|https://github.com/aidilazharo/aiatech-assist.git|git@github.com:aidilazharo/aiatech-assist.git|ssh://git@github.com/aidilazharo/aiatech-assist.git) ;; *) fail 'Unexpected origin.';; esac
[[ ! -L "$TARGET" && ( ! -e "$TARGET" || ( -f "$TARGET" && -O "$TARGET" ) ) ]] || fail 'Unsafe runner destination.'
auth_retry project_git -C "$REPO" fetch --no-tags https://github.com/aidilazharo/aiatech-assist.git '+refs/heads/main:refs/remotes/origin/main' || fail 'Fetch failed; existing runner preserved, not executed.'
revision="$(git -C "$REPO" rev-parse --verify 'refs/remotes/origin/main^{commit}')" || fail 'Cannot resolve trusted main.'
[[ "$revision" =~ ^[a-f0-9]{40}$ ]] || fail 'Invalid revision.'
# A successful release records both exact source revisions (after any version
# increment). No build, test, AI repair or optional pipeline on unchanged code.
if [[ -z "$LAUNCH_MODE" ]]; then
  released_pair="$BASE/.atgv-last-published-sources"
  [[ ! -L "$released_pair" && ( ! -e "$released_pair" || ( -f "$released_pair" && -O "$released_pair" ) ) ]] || fail 'Unsafe release checkpoint.'
  if [[ -f "$released_pair" ]]; then
    lib_remote=$(auth_retry project_git ls-remote --exit-code https://github.com/aidilazharo/tech-stacks-skills.git refs/heads/main) || fail 'Cannot check library main; no build started.'
    lib_revision=$(printf '%s\n' "$lib_remote" | awk '$2=="refs/heads/main" && NF==2 {print $1}')
    [[ "$lib_revision" =~ ^[a-f0-9]{40}$ ]] || fail 'Invalid library main revision.'
    if [[ "$(cat "$released_pair")" == "$revision $lib_revision" ]]; then
      launch_log 'ATGV Extension and Library: NO NEW CODE; both sources already published. No build, tests or AI repair started.'
      exit "$project_rc"
    fi
  fi
fi
case "$LAUNCH_MODE" in
  ''|--build-full|--build-package) ensure_modules_for_work; if (( module_rc != 0 )); then project_rc=1; fi ;;
esac
entry="$(git -C "$REPO" ls-tree "$revision" -- scripts/server-runner.sh)" || fail 'Cannot inspect runner.'
[[ "$entry" =~ ^100(644|755)[[:space:]]blob[[:space:]] ]] || fail 'Runner is not a tracked regular file.'
tmp="$(mktemp "$BASE/.atgv-runner.XXXXXXXX.sh")" || fail 'Cannot create temporary runner.'
git -C "$REPO" show "$revision:scripts/server-runner.sh" > "$tmp" || fail 'Cannot retrieve runner.'
[[ -s "$tmp" ]] && bash -n "$tmp" || fail 'Runner validation failed; existing copy preserved.'
chmod +x -- "$tmp" || fail 'Cannot make runner executable.'
mv -fT -- "$tmp" "$TARGET" || fail 'Atomic replacement failed.'
tmp=''
launch_log "Runner updated from $revision"
export ATGV_RUNNER_REVISION="$revision"
export ATGV_LAUNCH_HOME="$LAUNCH_HOME"
export ATGV_SERVER_LOG_ROOT="$LOGROOT"
# GitHub CLI preflight is read-only. Only a remote authentication failure can
# enable fallback credentials for the ATGV release/issue runner.
case "${1:-}" in
  ''|--build-full|--build-package|--issues)
    if command -v gh >/dev/null; then auth_retry gh auth status --hostname github.com || fail 'GitHub authentication preflight failed.'; fi ;;
esac
# Never automatically replay a potentially side-effecting release pipeline.
rc=0
if (( AUTH_FALLBACK_USED )); then
  (load_credentials && /bin/bash "$TARGET" "$@" 2>&1 | log_stream) || rc=$?
else
  /bin/bash "$TARGET" "$@" 2>&1 | log_stream || rc=$?
fi
if (( rc != 0 )); then exit "$rc"; fi
exit "$project_rc"
