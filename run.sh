#!/usr/bin/env bash
# Independent server launcher from aidilazharo/run. Run from ~/run/run.sh or ~/run.sh.
set -Eeuo pipefail
umask 077
export GIT_TERMINAL_PROMPT=0
export PATH="${HOME:-/nonexistent}/.local/bin:${HOME:-/nonexistent}/.npm-global/bin:${HOME:-/nonexistent}/bin:${PATH:-/usr/local/bin:/usr/bin:/bin}:/usr/local/bin:/usr/bin:/bin"
LAUNCH_HOME="$(cd -- "${HOME:?HOME required}" && pwd -P)"
BASE="$LAUNCH_HOME/extension-library"
REPO="$BASE/aiatech-assist"
LOCK="$BASE/.atgv-launcher.lock"
TARGET="$REPO/scripts/server-runner.sh"
LOGROOT="$LAUNCH_HOME/logs"
LAUNCH_LOG=''
LAUNCH_MODE="${1:-}"
tmp=''
ACTIVE_REPO=run
ACTIVE_PHASE=startup
ACTIVE_SOURCE=unknown
ACTIVE_OFFSET=0
FINAL_RECORDED=0
REPORT_RC=0
HAVE_LOCK=0
SKIPPED=0
SESSION_ERRORS=()
PROJECT_WORK=0
IDLE_RELEASE=0
launch_log(){
  local line
  line="$(date -u '+%Y-%m-%dT%H:%M:%SZ') [ATGV launcher] $*"
  printf '%s\n' "$line"
  if [[ -n "$LAUNCH_LOG" ]]; then printf '%s\n' "$line" >> "$LAUNCH_LOG" || return 1; fi
}
fail(){ launch_log "ERROR: $*" >&2 || true; exit 1; }
# Record unexpected Bash failures without logging command arguments (which
# could contain secrets). Normal handled failures use their stage transcript.
unexpected_error(){
  local code="$1" line="$2"
  launch_log "ERROR: command failed at line $line (exit $code)" >&2 || true
  return 0
}
# One error file per failing repository/phase. The filename is controlled
# metadata; the private diagnostic content never goes to GitHub.
begin_stage(){
  ACTIVE_REPO="$1"; ACTIVE_PHASE="$2"; ACTIVE_SOURCE="${3:-unknown}"
  ACTIVE_OFFSET=$(stat -c %s "$LAUNCH_LOG") || ACTIVE_OFFSET=0
}
project_log_label(){
  case "$1" in aiatech-assist) echo ATGV;; tech-stacks-skills) echo LIBRARY;; schoolday) echo SCHOOLDAY;; esports) echo ESPORTS;; phd) echo PHD;; run) echo RUN;; *) return 1;; esac
}
allocate_outcome_log(){
  local prefix="$1" stamp out n=1
  [[ "$prefix" =~ ^(SUCCESS|ERROR)-[A-Z]+(-[A-Z]+)?(-v[0-9]+(\.[0-9]+){1,3}(\.[A-Z]{1,12})?)?$ ]] || return 1
  stamp=$(LC_ALL=C date '+%-d.%-m.%y-%-I:%M%p') || return 1
  while (( n <= 1000 )); do
    out="$LOGROOT/$prefix-$stamp"
    if (( n > 1 )); then out="$out-$n"; fi
    out="$out.log"
    if (set -o noclobber; : > "$out") 2>/dev/null; then printf '%s\n' "$out"; return 0; fi
    [[ -e "$out" || -L "$out" ]] || return 1
    n=$((n+1))
  done
  return 1
}
error_project(){
  local header
  [[ -f "$1" && ! -L "$1" && -O "$1" ]] || return 1
  IFS= read -r header < "$1" || return 1
  case "$header" in
    'Repository: aidilazharo/run') echo run;;
    'Repository: aidilazharo/aiatech-assist') echo aiatech-assist;;
    'Repository: aidilazharo/tech-stacks-skills') echo tech-stacks-skills;;
    'Repository: aidilazharo/schoolday') echo schoolday;;
    'Repository: aidilazharo/esports') echo esports;;
    'Repository: aidilazharo/phd') echo phd;;
    *) return 1;;
  esac
}
save_success(){
  local project="$1" version="$2" scope="$3" offset="$4" label prefix out
  label=$(project_log_label "$project") || return 1
  prefix="SUCCESS-$label"
  if [[ "$version" =~ ^[0-9]+(\.[0-9]+){1,3}(\.[A-Z]{1,12})?$ ]]; then prefix="$prefix-v$version"; else version=unknown; fi
  out=$(allocate_outcome_log "$prefix") || return 1
  if ! { printf 'Repository: aidilazharo/%s\nResult: SUCCESS\nVersion: %s\nScope: %s\n' "$project" "$version" "$scope"; tail -c "+$((offset+1))" -- "$LAUNCH_LOG"; } > "$out"; then rm -f -- "$out"; return 1; fi
  printf 'Success log: %s\n' "$out"
}
project_log_version(){
  python3 - "$1" <<'PROJECT_LOG_VERSION'
import json,re,subprocess,sys
for path in ('VERSION','package.json','app.json','apps/mobile/package.json','apps/mobile/app.json','apps/web/package.json'):
    p=subprocess.run(['git','-C',sys.argv[1],'show','HEAD:'+path],capture_output=True,text=True,timeout=15)
    if p.returncode or len(p.stdout)>1024*1024: continue
    try:
        if path=='VERSION': value=p.stdout.strip()
        else:
            data=json.loads(p.stdout);value=data.get('version') or data.get('expo',{}).get('version')
        if isinstance(value,str) and re.fullmatch(r'\d+(?:\.\d+){1,3}',value): print(value);break
    except (ValueError,AttributeError): continue
PROJECT_LOG_VERSION
}
record_atgv_publication(){
  local version
  version=$(python3 - "$LAUNCH_LOG" "$ACTIVE_OFFSET" <<'ATGV_PUBLICATION'
import re,sys
with open(sys.argv[1],'rb') as f:
    f.seek(int(sys.argv[2]));local=None;published=None
    for raw in f:
        line=raw.decode('utf-8','replace')
        m=re.search(r'Local verified extension: v(\d+\.\d+\.\d+(?:\.[A-Z]{1,12})?) \| [a-f0-9]{40}',line)
        if m: local=m[1]
        p=re.search(r'Published verified (?:package-only|stable) release: https://github\.com/aidilazharo/aiatech-assist/releases/tag/v(\d+\.\d+\.\d+)(?:[-.]\S+)?\s*$',line)
        if p and local and (local==p[1] or local.startswith(p[1]+'.')): published=local
    if published: print(published)
ATGV_PUBLICATION
) || return 1
  if [[ -n "$version" ]]; then
    save_success aiatech-assist "$version" 'Verified GitHub VSIX publication; regression status is independent' "$ACTIVE_OFFSET"
    return $?
  fi
  if tail -c "+$((ACTIVE_OFFSET+1))" -- "$LAUNCH_LOG" | grep -E 'REMOTE_RELEASE_VERIFIED: aidilazharo/aiatech-assist v[0-9]+\.[0-9]+\.[0-9]+' >/dev/null; then
    version=$(project_log_version "$REPO") || version=unknown
    save_success aiatech-assist "$version" 'Existing GitHub VSIX verified; no new publication claimed' "$ACTIVE_OFFSET"
  fi
}
save_error(){
  local project="$1" phase="$2" code="$3" source="$4" offset="${5:-0}" out
  case "$project" in run|esports|phd|schoolday|aiatech-assist|tech-stacks-skills) ;; *) project=run ;; esac
  [[ "$phase" =~ ^[a-z][a-z-]{0,30}$ ]] || phase=process
  [[ "$source" =~ ^[a-f0-9]{40}$ ]] || source=unknown
  [[ "$code" =~ ^[1-9][0-9]{0,2}$ ]] || code=1
  if (( code == 130 || code == 143 )); then return 0; fi
  local label
  label=$(project_log_label "$project") || return 1
  if [[ "$project" == schoolday ]]; then label=ATGV-SCHOOLDAY; fi
  out=$(allocate_outcome_log "ERROR-$label") || return 1
  if ! { printf 'Repository: aidilazharo/%s\nPhase: %s\nExit: %s\nSource: %s\n' "$project" "$phase" "$code" "$source"; tail -c "+$((offset+1))" -- "$LAUNCH_LOG"; } > "$out"; then
    rm -f -- "$out"; return 1
  fi
  SESSION_ERRORS+=("$out")
  printf 'Error log: %s\n' "$out"
}
# A separate per-execution report groups only this run's recorded errors.
# The original per-project records remain the durable GitHub issue queue.
render_sectioned_log(){
  local section project file found
  printf 'Server error report (current execution only)\n' || return 1
  for file in "${SESSION_ERRORS[@]}"; do
    [[ "$(error_project "$file")" == run ]] || continue
    printf '\nLauncher error (aidilazharo/run):\n' || return 1
    sed 's/^/  /' -- "$file" || return 1
  done
  for section in Extension Library Schoolday Esports Phd; do
    case "$section" in
      Extension) project=aiatech-assist ;;
      Library) project=tech-stacks-skills ;;
      Schoolday) project=schoolday ;;
      Esports) project=esports ;;
      Phd) project=phd ;;
    esac
    printf '\n#%s\n' "$section" || return 1
    found=0
    for file in "${SESSION_ERRORS[@]}"; do
      [[ "$(error_project "$file")" == "$project" ]] || continue
      found=1
      # Indent diagnostic lines so they cannot mimic section delimiters.
      sed 's/^/  /' -- "$file" || return 1
      printf '\n' || return 1
    done
    if (( ! found )); then printf 'No error captured in this execution.\n' || return 1; fi
  done
  printf '\n##END##\n'
}
write_sectioned_log(){
  local out
  (( ${#SESSION_ERRORS[@]} > 0 )) || return 0
  out=$(allocate_outcome_log ERROR-RUN-SUMMARY) || return 1
  if ! render_sectioned_log > "$out"; then rm -f -- "$out"; return 1; fi
  printf 'Sectioned error log: %s\n' "$out"
}
report_once(){
  python3 - "$1" <<'REPORT_ERROR'
import datetime as dt,hashlib,json,os,re,stat,subprocess,sys
from pathlib import Path
p=Path(sys.argv[1])
pattern=r'error-(run|esports|phd|schoolday|aiatech-assist|tech-stacks-skills)--([a-z][a-z-]{0,30})--([1-9]\d{0,2})--([a-f0-9]{40}|unknown)--(\d{8}T\d{6}Z)-[A-Za-z0-9]+\.log'
try:
    match=re.fullmatch(pattern,p.name)
    friendly=re.fullmatch(r'ERROR-(ATGV|LIBRARY|ATGV-SCHOOLDAY|SCHOOLDAY|ESPORTS|PHD|RUN)-(\d{1,2}\.\d{1,2}\.\d{2}-\d{1,2}:\d{2}(?:AM|PM))(?:-\d+)?\.log',p.name)
    if not match and not friendly: sys.exit(1)
    fd=os.open(p,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
    with os.fdopen(fd,'rb') as f:
        st=os.fstat(f.fileno())
        if not stat.S_ISREG(st.st_mode) or st.st_uid!=os.getuid(): sys.exit(1)
        header=[f.readline(256).decode('utf-8','replace').rstrip('\r\n') for _ in range(4)]
        f.seek(0)
        limit=2*1024*1024
        truncated=st.st_size>limit
        if truncated: f.seek(st.st_size-limit)
        raw=f.read(limit)
    lines=raw.decode('utf-8','replace').splitlines()
    if match:
        project,phase,code,source,stamp=match.groups()
    else:
        label,date=friendly.groups()
        project={'ATGV':'aiatech-assist','LIBRARY':'tech-stacks-skills','ATGV-SCHOOLDAY':'schoolday','SCHOOLDAY':'schoolday','ESPORTS':'esports','PHD':'phd','RUN':'run'}[label]
        if not re.fullmatch(r'Phase: [a-z][a-z-]{0,30}',header[1]) or not re.fullmatch(r'Exit: [1-9]\d{0,2}',header[2]) or not re.fullmatch(r'Source: (?:[a-f0-9]{40}|unknown)',header[3]): sys.exit(1)
        phase,code,source=header[1][7:],header[2][6:],header[3][8:]
        stamp=dt.datetime.strptime(date,'%d.%m.%y-%I:%M%p').astimezone(dt.timezone.utc).strftime('%Y%m%dT%H%M%SZ')
    if header!=['Repository: aidilazharo/'+project,'Phase: '+phase,'Exit: '+code,'Source: '+source]: sys.exit(1)
    repo='aidilazharo/'+project
    fingerprint=hashlib.sha256(('|'.join((repo,phase,code,source))).encode()).hexdigest()[:20]
    title=project+' server '+phase+' failure ['+fingerprint+']'
    marker='<!-- RUN-SERVER-ERROR-V1 '+fingerprint+' -->'
    def gh(*args,input_text=None):
        try:
            r=subprocess.run(['gh',*args],input=input_text,capture_output=True,text=True,timeout=60)
        except (OSError,subprocess.TimeoutExpired): sys.exit(1)
        if r.returncode:
            if re.search(r'(?i)HTTP\s*(?:401|403)\b|bad credentials|not logged into any GitHub hosts|not authenticated|authentication failed|GH_TOKEN environment variable|resource not accessible|permission denied',r.stderr): sys.exit(77)
            sys.exit(1)
        return r.stdout.strip()
    # Reuse verified acknowledgements for retained historical errors.
    number=None
    for line in reversed(lines):
        ack=re.fullmatch(r'RUN_ERROR_ISSUE https://github\.com/'+re.escape(repo)+r'/issues/([1-9]\d*)',line)
        if ack:
            prior=json.loads(gh('issue','view',ack[1],'--repo',repo,'--json','number,title,body'))
            if prior.get('number')==int(ack[1]) and prior.get('title')==title and str(prior.get('body','')).startswith(marker+'\n'):
                number=prior['number']
                break
    if number is None:
        rows=json.loads(gh('issue','list','--repo',repo,'--state','open','--limit','1000','--json','number,title,body'))
        number=next((r['number'] for r in rows if r.get('title')==title and str(r.get('body','')).startswith(marker+'\n') and type(r.get('number')) is int and r['number']>0),None)
    if number is None:
        body='\n'.join((marker,'Automated server failure report.',
             'Repository: '+repo,'Phase: '+phase,'Exit code: '+code,'Source revision: '+source,
             'Fingerprint: '+fingerprint,
             'Sanitized error-log evidence is attached as an issue artifact when available. Raw diagnostics remain private on the server. Reproduce the failure before proposing or closing a fix.'))
        url=gh('issue','create','--repo',repo,'--title',title,'--body',body)
        created=re.fullmatch(r'https://github\.com/'+re.escape(repo)+r'/issues/([1-9]\d*)',url)
        if not created: sys.exit(1)
        number=int(created[1])
    url='https://github.com/'+repo+'/issues/'+str(number)
    # Issue artifacts inherit issue visibility. Only fixed diagnostic messages
    # and validated timestamps/numbers may leave the server.
    signals=(
        ('dirty extension checkout',r'extension checkout is dirty|checkout remains dirty|working tree.*dirty'),
        ('local commits or divergence',r'local commits or diverged|fast-forward refused|not possible to fast-forward'),
        ('unfinished Git operation',r'unfinished Git operation|unmerged paths'),
        ('recovery stash failure',r'cannot stash extension changes|recovery stash missing|recovery stash base mismatch'),
        ('remote authentication or permission failure',r'HTTP\s*(?:401|403)\b|bad credentials|authentication failed|not authenticated|resource not accessible'),
        ('network resolution failure',r'could not resolve host|ENOTFOUND|EAI_AGAIN'),
        ('network timeout',r'connection timed out|operation timed out|operation timeout|exit status: 124'),
        ('repository fetch or clone failed',r'fetch failed|clone failed'),
        ('missing executable or dependency',r'command not found|required command missing|missing command|no module named pip|ensurepip is not available'),
        ('missing file',r'ENOENT|no such file or directory'),
        ('local permission failure',r'permission denied|EACCES'),
        ('storage exhausted',r'no space left on device|ENOSPC'),
        ('memory exhausted',r'out of memory|heap limit|oom-kill'),
        ('runner integrity or syntax failure',r'runner differs from trusted main|runner syntax validation failed|runner differs from committed main'),
        ('unsafe checkout or invalid origin',r'unsafe checkout|unexpected origin|invalid extension checkout'),
        ('preflight failure',r'preflight failed|preflight check failed'),
        ('test failure',r'tests? failed|test suite failed|assertionerror|assertion failed'),
        ('daily extension regression failed',r'PRE_VERSION_EXTENSION_TEST_FAILED|FULL_TEST.*failed'),
        ('daily library regression failed',r'PRE_VERSION_LIBRARY_TEST_FAILED'),
        ('failed TAP test assertion',r'^\s*not ok\b|AssertionError|ERR_ASSERTION|^✖'),
        ('Codex repair pushed; full validation still required',r'REPAIR_PUSH_SUCCESS|REPAIR PUSHED'),
        ('focused tests passed',r'FOCUSED_TEST_PASSED'),
        ('repair rejected or failed',r'REPAIR ERROR|REPAIR_REJECTED|FOCUSED_TEST_FAILED'),
        ('verified local VSIX',r'Extension VSIX verified|VSIX_PRIORITY: verified extension artifacts saved locally'),
        ('VSIX packaging failure',r'VSIX.*(?:failed|failure)|packaging failed|vsce.*error'),
        ('dependency installation failure',r'npm ERR!|npm error|dependency installation failed'),
        ('build failure',r'build failed|compilation failed|compile error'),
        ('invalid JSON',r'invalid JSON|JSONDecodeError'),
        ('Python exception',r'Traceback \(most recent call last\)'),
    )
    safe=[]
    withheld=0
    for line in lines:
        if line.startswith(('Repository: ','Phase: ','Exit: ','Source: ','RUN_ERROR_ISSUE ','RUN_ERROR_ARTIFACT ')): continue
        time_match=re.match(r'^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z)\s',line)
        prefix=(time_match[1]+' ') if time_match else ''
        exit_match=re.fullmatch(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z \[ATGV launcher\] Exit status: (\d{1,3})',line)
        exact=re.fullmatch(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z \[ATGV launcher\] ERROR: (Extension checkout is dirty; preserve local changes and resolve before running\.|Extension checkout has local commits or diverged; refusing automatic overwrite\.|Cannot fast-forward extension checkout\.|Extension checkout remains dirty after recovery; refusing to build\.|Tracked runner syntax validation failed\.|GitHub authentication preflight failed\.)',line)
        count=re.fullmatch(r'\s*(?:ℹ\s*)?(?:#\s*)?(tests|pass|fail|cancelled|skipped|todo)\s+(\d{1,8})\s*',line)
        if count: safe.append(count[1]+': '+count[2])
        elif exit_match: safe.append(prefix+'Exit status: '+exit_match[1])
        elif exact: safe.append(prefix+'ERROR: '+exact[1])
        else:
            found=[label for label,rx in signals if re.search(rx,line,re.I)]
            if found: safe.append(prefix+'Diagnostic: '+', '.join(found))
            if line.strip(): withheld+=1
    if not safe: safe=['No recognized safe diagnostic lines; inspect the original server log.']
    artifact_name='Error log '+stamp+' '+hashlib.sha256(p.name.encode()).hexdigest()[:12]+'.log'
    artifact_body='\n'.join([
        '# Sanitized server error log','',
        'Repository: '+repo,'Phase: '+phase,'Exit code: '+code,
        'Source revision: '+source,'Fingerprint: '+fingerprint,'UTC: '+stamp,
        '', '~~~text',*safe[-200:],'~~~','',
        'Unapproved log lines withheld: '+str(withheld)+'.',
        'Input tail limited to 2 MiB: '+('yes' if truncated else 'no')+'.',
        'Only the latest 200 safe diagnostic lines are shown. Raw log remains local.'
    ])
    endpoint='repos/'+repo+'/issues/'+str(number)+'/artifacts'
    headers=('-H','Accept: application/vnd.github+json','-H','X-GitHub-Api-Version: 2026-03-10')
    artifact=None
    # Deterministic names avoid duplicate uploads after timeout/retry.
    for page in range(1,101):
        artifacts=json.loads(gh('api',*headers,endpoint+'?per_page=100&page='+str(page)))
        if not isinstance(artifacts,list): sys.exit(1)
        artifact=next((a for a in artifacts if a.get('name')==artifact_name and a.get('type')=='generic' and type(a.get('number')) is int and a['number']>0),None)
        if artifact is not None or len(artifacts)<100: break
    else: sys.exit(1)
    if artifact is None:
        artifact=json.loads(gh('api',*headers,'--method','POST',endpoint,'--input','-',input_text=json.dumps({'type':'generic','name':artifact_name,'body':artifact_body})))
    if artifact.get('name')!=artifact_name or artifact.get('type')!='generic' or type(artifact.get('number')) is not int or artifact['number']<1: sys.exit(1)
    print(url+' '+url+'/artifacts/'+str(artifact['number']))
except (OSError,ValueError,TypeError,KeyError,AttributeError): sys.exit(1)
REPORT_ERROR
}
report_error(){
  local file="$1" result url artifact rc=0 project
  [[ -f "$file" && ! -L "$file" && -O "$file" ]] || return 1
  project=$(error_project "$file") || return 1
  case "$project" in run|esports|phd|schoolday|aiatech-assist|tech-stacks-skills) ;; *) return 1 ;; esac
  # Previously acknowledged issues without artifacts are retried while retained.
  if grep -Eq "^RUN_ERROR_ARTIFACT https://github\.com/aidilazharo/$project/issues/[1-9][0-9]*/artifacts/[1-9][0-9]*$" "$file"; then return 0; fi
  result=$(report_once "$file") || rc=$?
  if (( rc == 77 )); then
    rc=0
    result=$( (load_credentials >&2 && report_once "$file") ) || rc=$?
  fi
  read -r url artifact <<< "$result"
  if (( rc != 0 )) || [[ ! "$url" =~ ^https://github\.com/aidilazharo/$project/issues/[1-9][0-9]*$ ]] || [[ "$artifact" != "$url"/artifacts/* || ! "$artifact" =~ /artifacts/[1-9][0-9]*$ ]]; then
    printf 'GitHub issue or log artifact submission deferred for %s; local error retained for retry.\n' "$project" >&2
    return 1
  fi
  if ! grep -Fxq "RUN_ERROR_ISSUE $url" "$file"; then
    printf 'RUN_ERROR_ISSUE %s\n' "$url" >> "$file" || return 1
  fi
  printf 'RUN_ERROR_ARTIFACT %s\n' "$artifact" >> "$file" || return 1
  printf 'GitHub error issue: %s\nGitHub error log artifact: %s\n' "$url" "$artifact"
}
process_error_reports(){
  local file rc=0
  shopt -s nullglob
  for file in "$LOGROOT"/error-*.log "$LOGROOT"/ERROR-*.log; do
    [[ -f "$file" && ! -L "$file" && -O "$file" && "${file##*/}" != ERROR-RUN-SUMMARY-* ]] || continue
    report_error "$file" || rc=1
  done
  shopt -u nullglob
  return "$rc"
}
# Child build receipts carry authoritative repository attribution. On a
# runner error with no valid receipt, attribute the orchestration failure
# to the extension, not an unverified guess about library source.
atgv_failure_context(){
  python3 - "$LOGROOT" "$ACTIVE_SOURCE" "$ATGV_RUN_STARTED_NS" "$ATGV_RUN_INVOCATION" <<'FAILURE_CONTEXT'
import json,os,re,stat,sys
from pathlib import Path
root=Path(sys.argv[1]); fallback=sys.argv[2]; start=int(sys.argv[3]); invocation=sys.argv[4]
rows=[]
for p in root.glob('build-atgv-release-*.log.json'):
    try:
        st=p.lstat()
        if not stat.S_ISREG(st.st_mode) or st.st_uid!=os.getuid() or st.st_size>65536 or st.st_mtime_ns<start: continue
        d=json.loads(p.read_text())
        name=p.name[:-5]
        if not re.fullmatch(r'build-atgv-release-\d{8}-\d{6}-\d+-release\.log',name): continue
        if d.get('schema')!=1 or d.get('log')!=name or type(d.get('exit')) is not int: continue
        if d.get('invocation') not in (None,invocation): continue
        repo=d.get('repository',''); phase=d.get('phase',''); source=d.get('revision','')
        if repo not in ('aidilazharo/aiatech-assist','aidilazharo/tech-stacks-skills') or not re.fullmatch(r'[a-z][a-z-]{0,30}',phase): continue
        if d.get('revisionKind')!='source' or not re.fullmatch(r'[a-f0-9]{40}',source): source='unknown'
        log=root/name; ls=log.lstat()
        if not stat.S_ISREG(ls.st_mode) or ls.st_uid!=os.getuid() or ls.st_mtime_ns<start: continue
        rows.append((st.st_mtime_ns,repo.split('/')[1],phase,source,d['exit'],name))
    except (OSError,ValueError,AttributeError,TypeError): continue
# Select the latest receipt, including successful ones, so a later unrelated
# runner failure cannot be attributed to an earlier failed/repaired attempt.
if rows:
    _,repo,phase,source,code,name=max(rows)
    if code not in (0,3,130,143): print(repo,phase,source,name);sys.exit(0)
print('aiatech-assist','runner',fallback if re.fullmatch(r'[a-f0-9]{40}',fallback) else 'unknown','-')
FAILURE_CONTEXT
}
append_child_diagnostics(){
  local out="$1" child="$2"
  [[ "$child" != - ]] || return 0
  python3 - "$LOGROOT" "$out" "$child" <<'CHILD_DIAGNOSTICS'
import os,re,stat,sys
from pathlib import Path
root=Path(sys.argv[1]); out=Path(sys.argv[2]); name=sys.argv[3]
if not re.fullmatch(r'build-atgv-release-\d{8}-\d{6}-\d+-release\.log',name): sys.exit(1)
fd=os.open(root/name,os.O_RDONLY|os.O_NOFOLLOW|os.O_NONBLOCK)
with os.fdopen(fd,'rb') as f:
    st=os.fstat(f.fileno())
    if not stat.S_ISREG(st.st_mode) or st.st_uid!=os.getuid(): sys.exit(1)
    # Preserve early failures as well as the final repair outcome.
    limit=2*1024*1024
    if st.st_size<=limit: raw=f.read(limit)
    else:
        raw=f.read(limit//2); f.seek(-limit//2,os.SEEK_END)
        raw+=b'\n--- middle omitted from bounded child capture ---\n'+f.read(limit//2)
with out.open('ab') as f:
    f.write(b'\n--- PRIVATE CHILD BUILD DIAGNOSTICS ---\n')
    f.write(raw)
    f.write(b'\n--- END CHILD BUILD DIAGNOSTICS ---\n')
CHILD_DIAGNOSTICS
}
# Remove only successful child logs/receipts. The failure log generated
# above contains the full stage transcript; failed child diagnostics remain
# private until the next normal processing session.
prune_success(){
  python3 - "$LOGROOT" <<'PRUNE_SUCCESS'
import json,os,re,stat,sys
from pathlib import Path
root=Path(sys.argv[1])
pattern=re.compile(r'(?:server-(?:full|package|headless|br|auto|health|cleanup)-\d{8}T\d{6}Z-[A-Za-z0-9]+|build-atgv-release-\d{8}-\d{6}-\d+-release)\.log')
def safe(p):
    st=p.lstat()
    return stat.S_ISREG(st.st_mode) and st.st_uid==os.getuid()
for receipt in root.glob('*.log.json'):
    try:
        log=receipt.with_name(receipt.name[:-5])
        if not pattern.fullmatch(log.name) or not safe(receipt) or receipt.stat().st_size>65536: continue
        d=json.loads(receipt.read_text())
        if d.get('schema')!=1 or d.get('log')!=log.name or type(d.get('exit')) is not int or d['exit'] not in (0,3,130,143): continue
        if log.exists():
            if not safe(log): continue
            log.unlink()
        receipt.unlink()
    except (OSError,ValueError,AttributeError): continue
PRUNE_SUCCESS
}
# Keep the ten newest non-queue logs. Structured errors and native build
# evidence remain until explicit cleanup; never prune unreviewed failures.
# Hold the launcher lock in the caller and both secondary locks here.
prune_old_logs(){
  local issue_lock="$LAUNCH_HOME/.run-error-report.lock" release_lock="$BASE/.atgv-release.lock"
  [[ ! -L "$issue_lock" && ( ! -e "$issue_lock" || ( -f "$issue_lock" && -O "$issue_lock" ) ) ]] || return 1
  [[ ! -L "$release_lock" && ( ! -e "$release_lock" || ( -f "$release_lock" && -O "$release_lock" ) ) ]] || return 1
  (
    exec 7>>"$release_lock" || exit 1
    flock -n 7 || exit 0
    exec 6>>"$issue_lock" || exit 1
    flock -n 6 || exit 0
    python3 - "$LOGROOT" <<'PRUNE_OLD_LOGS'
import os, stat, sys
from pathlib import Path
root = Path(sys.argv[1])
logs = []
for p in root.glob('*.log'):
    if p.name.startswith(('.', 'error-', 'build-atgv-release-')) or (p.name.startswith('ERROR-') and not p.name.startswith('ERROR-RUN-SUMMARY-')):
        continue
    try:
        st = p.lstat()
        if stat.S_ISREG(st.st_mode) and st.st_uid == os.getuid():
            logs.append((st.st_mtime_ns, p.name, p, st.st_dev, st.st_ino))
    except FileNotFoundError:
        continue
for _, _, p, dev, ino in sorted(logs)[:max(0, len(logs)-10)]:
    try:
        st = p.lstat()
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid() or (st.st_dev, st.st_ino) != (dev, ino):
            continue
        p.unlink()
        receipt = p.with_name(p.name + '.json')
        try:
            meta = receipt.lstat()
            if stat.S_ISREG(meta.st_mode) and meta.st_uid == os.getuid():
                receipt.unlink()
        except FileNotFoundError:
            pass
        print('Removed old log:', p.name)
    except FileNotFoundError:
        continue
PRUNE_OLD_LOGS
  )
}
# Scheduled priority builds and tests run before retained-error maintenance.
# Explicit --repair-logs remains a dedicated nightly repair command.
nightly_test_seconds(){
  python3 -c 'import datetime as d; n=d.datetime.now().astimezone(); print(max(0,int((n.replace(hour=6,minute=0,second=0,microsecond=0)-n).total_seconds())) if n.hour<6 else 0)'
}
nightly_tests_allowed(){
  local seconds
  seconds=$(nightly_test_seconds) || return 1
  [[ "$seconds" =~ ^[0-9]+$ ]] && (( seconds > 20 ))
}
dispatch_codex_repairs(){
  local phase="${1:-current}" rc=0
  if [[ "$phase" != idle && "$phase" != issues ]] && ! nightly_tests_allowed; then
    printf 'CODEX_DEFERRED: repair verification restricted to 00:00–06:00 server local time.\n'
    return 0
  fi
  case "$LAUNCH_MODE" in ''|--test-projects|--run-projects|--build-full|--repair-logs) ;; *) return 0 ;; esac
  if [[ "$phase" != startup && "$phase" != idle && "$phase" != issues ]]; then
    [[ ${#SESSION_ERRORS[@]} -gt 0 || -d "$BASE/.run-codex-state" ]] || return 0
  fi
  local checkout="$LAUNCH_HOME/run" helper="$LAUNCH_HOME/run/server-improve-run.py" launcher="$LAUNCH_HOME/run/run.sh" release_lock="$BASE/.atgv-release.lock" expected
  [[ -d "$checkout" && ! -L "$checkout" && -O "$checkout" && -f "$helper" && ! -L "$helper" && -O "$helper" && -f "$launcher" && ! -L "$launcher" && -O "$launcher" ]] || { printf 'CODEX_DEFERRED: trusted central checkout missing.\n'; return 1; }
  [[ "$(realpath -- "${BASH_SOURCE[0]}")" == "$launcher" ]] || return 1
  expected=$(git -C "$checkout" rev-parse HEAD:server-improve-run.py) || return 1
  [[ "$(git -C "$checkout" hash-object --no-filters -- "$helper")" == "$expected" ]] || { printf 'CODEX_DEFERRED: helper differs from committed source.\n'; return 1; }
  [[ ! -L "$release_lock" && ( ! -e "$release_lock" || ( -f "$release_lock" && -O "$release_lock" ) ) ]] || return 1
  (
    exec 7>>"$release_lock" || exit 1
    flock -n 7 || exit 2
    if [[ "$phase" == issues ]]; then
      python3 "$helper" --issue-scan "$launcher" "$LOGROOT"
      exit $?
    fi
    python3 "$helper" --reconcile "$launcher" || exit 1
    if [[ "$phase" == startup ]]; then
      python3 "$helper" --startup "$launcher" "$LOGROOT"
    elif [[ "$phase" == idle ]]; then
      python3 "$helper" --idle "$launcher" "$LOGROOT"
    elif (( ${#SESSION_ERRORS[@]} > 0 )); then
      python3 "$helper" --dispatch "$launcher" "$LOGROOT" "${SESSION_ERRORS[@]}"
    fi
  ) || rc=$?
  if [[ "$phase" != startup && "$rc" == 75 ]]; then return 0; fi
  return "$rc"
}
finish(){
  local rc="$1"
  trap - EXIT ERR
  set +e
  if [[ -n "$tmp" ]]; then rm -f -- "$tmp"; fi
  launch_log "Exit status: $rc" || true
  if [[ -n "$LAUNCH_LOG" && -f "$LAUNCH_LOG" && ! -L "$LAUNCH_LOG" ]]; then
    # Save the error before any cleanup or network request. Startup errors
    # are saved even if the shared lock was never acquired.
    if (( rc != 0 && rc != 130 && rc != 143 && FINAL_RECORDED == 0 )); then
      if ! save_error "$ACTIVE_REPO" "$ACTIVE_PHASE" "$rc" "$ACTIVE_SOURCE" "$ACTIVE_OFFSET"; then
        printf 'Could not save structured failure; private capture retained: %s\n' "$LAUNCH_LOG" >&2
        return "$rc"
      fi
    fi
    if ! write_sectioned_log; then
      printf 'Could not write sectioned error log; individual error records retained.\n' >&2
    fi
    if (( rc == 0 && ! SKIPPED && ${#SESSION_ERRORS[@]} == 0 )) && [[ "$LAUNCH_MODE" != --clean-logs ]]; then
      if ! save_success run unknown "Launcher completed successfully; see per-project outcome for publication status" 0; then
        printf 'Could not save successful run; private capture retained: %s\n' "$LAUNCH_LOG" >&2
        return 1
      fi
    fi
    if (( HAVE_LOCK && ! SKIPPED )); then prune_success || true; fi
    rm -f -- "$LAUNCH_LOG" || true
    LAUNCH_LOG=''
  fi
  # Do not retry reports on normal lock-contention exits. Serialize issue
  # reporting for startup failures too, using a separate nonblocking lock.
  if (( ! SKIPPED )) && [[ "$LAUNCH_MODE" != --clean-logs && "$LAUNCH_MODE" != --issues ]] &&
     command -v flock >/dev/null && [[ -d "$LOGROOT" && ! -L "$LOGROOT" && -O "$LOGROOT" ]]; then
    report_pending_locked || true
  fi
  if (( HAVE_LOCK && ! SKIPPED )); then
    if [[ -z "$LAUNCH_MODE" ]] && (( ! ${ISSUE_SCAN_DONE:-0} )); then
      dispatch_codex_repairs issues || printf 'WARNING: GitHub issue scan deferred.\n' >&2
    fi
    if [[ -z "$LAUNCH_MODE" ]] && nightly_tests_allowed; then
      # The normal build/test attempt has already finished, including failure
      # paths. Study retained evidence before starting any new idle work.
      if (( ! ${NIGHT_REPAIR_DONE:-0} )); then
        dispatch_codex_repairs startup || printf 'WARNING: retained Codex repair deferred.\n' >&2
      fi
    fi
    dispatch_codex_repairs || printf 'WARNING: automatic Codex repair deferred; error evidence retained.\n' >&2
    prune_old_logs || printf 'WARNING: log retention incomplete.\n' >&2
  fi
  return "$rc"
}
report_pending_locked(){
  local issue_lock="$LAUNCH_HOME/.run-error-report.lock"
  [[ ! -L "$issue_lock" && ( ! -e "$issue_lock" || ( -f "$issue_lock" && -O "$issue_lock" ) ) ]] || return 1
  (
    exec 6>>"$issue_lock"
    flock -n 6 || exit 0
    process_error_reports keep
  )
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
usage(){ cat <<'EOF'
Usage: ~/run/run.sh [MODE] (or ~/run.sh)
  (none)          Check main revisions; ATGV priority, nightly tests, idle Codex maintenance
  --update-modules Refresh required build tools only (force daily maintenance)
  --clean-logs     Clear all regular files in the central log directory and exit
  --consolidate-logs Move recognized legacy logs into the central log directory
  --test-projects Sync and test the three sibling projects only (no servers)
  --run-projects  Compatibility alias for --test-projects
  --projects      Check/clone esports, phd and schoolday; report remote status
  --sync-projects Check/clone and fast-forward clean main checkouts only
  --build-full    Daily full tests only 00:00–06:00 server local time; otherwise VSIX only
  --build-package Package only; no base version increment or AI source repair
  --headless      Real isolated VS Code extension-host smoke test
  --br-upload     Local BR document import and chunking test
  --health-only   Server, repositories and test module health
  --issues        Retry pending per-project GitHub error reports
  --repair-logs    Review retained errors during 00:00–06:00 server local time only (no release)
  --cleanup-branches Delete verified merged remote maintenance branches; preserve unmerged work
  --cleanup       Consolidate positively identified ATGV files from parent home
  --check         Validate fetched scripts without running builds
  --help          Show this menu
EOF
}
# Initialize the private capture before checking runtime dependencies,
# checkout paths or locks. This ensures early failures are logged too.
case "${1:-}" in --help|-h) usage; exit 0 ;; esac
[[ ! -L "$LOGROOT" ]] || fail 'Unsafe logs directory symlink; cannot write local diagnostics.'
mkdir -p -- "$LOGROOT" || fail 'Cannot create logs directory.'
[[ -d "$LOGROOT" && -O "$LOGROOT" ]] || fail 'Logs directory must be owned by the launcher.'
chmod 700 -- "$LOGROOT" || fail 'Cannot protect logs directory.'
LAUNCH_LOG="$(mktemp "$LOGROOT/.run-session-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXXXX")" || fail 'Cannot allocate private diagnostic capture.'
trap 'finish "$?"' EXIT
trap 'unexpected_error "$?" "$LINENO"' ERR
trap 'exit 130' INT
trap 'exit 143' TERM
launch_log "Started mode: ${1:-scheduled}"
launch_log "Capturing diagnostics; retain success, verified no-change and failure outcomes."
launch_log "SERVER_TIME: $(date '+%F %T %Z (%z)')"
launch_log 'CODEX_SCHEDULE: 24h priority source updates and VSIX, GitHub issue review, idle backlog preparation; 00:00–06:00 server local time priority full regression, repair and verified pushes.'
case "${1:-}" in ''|--projects|--sync-projects|--run-projects|--test-projects|--update-modules|--clean-logs|--consolidate-logs|--check|--health-only|--build-full|--build-package|--headless|--br-upload|--issues|--cleanup|--cleanup-branches|--repair-logs) ;; *) usage >&2; fail 'Unsupported launcher mode.' ;; esac
[[ $# -le 1 ]] || fail 'Unexpected arguments.'
for tool in git flock mktemp chmod mv bash stat python3 date mkdir timeout find tail grep sed; do command -v "$tool" >/dev/null || fail "Missing command: $tool"; done
export ATGV_SERVER_LOG_ROOT="$LOGROOT"
export npm_config_logs_max=0 NPM_CONFIG_LOGS_MAX=0
[[ -d "$BASE" && ! -L "$BASE" && -O "$BASE" ]] || fail "Missing or unsafe extension-library directory under the server home."
[[ ! -L "$LOCK" && ( ! -e "$LOCK" || ( -f "$LOCK" && -O "$LOCK" ) ) ]] || fail 'Unsafe launcher lock.'
exec 9>>"$LOCK" || fail 'Cannot open launcher lock.'
if ! flock -n 9; then
  SKIPPED=1
  launch_log 'Already running; skipped.'
  exit 0
fi
HAVE_LOCK=1
release_lock="$BASE/.atgv-release.lock"
[[ ! -L "$release_lock" && ( ! -e "$release_lock" || ( -f "$release_lock" && -O "$release_lock" ) ) ]] || fail 'Unsafe release lock.'
exec 7>>"$release_lock" || fail 'Cannot open release lock.'
if ! flock -n 7; then
  SKIPPED=1
  launch_log 'Existing release build running; skipped.'
  exit 0
fi
# Normal runs preserve queued error evidence; explicit --clean-logs removes logs.
# Scheduled repair follows priority build/test work; explicit repair is separate.
# Avoid removing other invocations' temporary startup captures.
case "$LAUNCH_MODE" in
  --clean-logs)
    find "$LOGROOT" -xdev -type f ! -name '.run-session-*' -delete || fail 'Cannot clear previous logs.'
    exit 0
    ;;
  --issues)
    rc=0; report_pending_locked || rc=$?
    if (( rc != 0 )); then launch_log 'ERROR: GitHub issue reporting incomplete; local errors retained.'; fi
    FINAL_RECORDED=1
    flock -u 7
    exec 7>&-
    exit "$rc"
    ;;
  --consolidate-logs|--cleanup) ;;
  *) ;;
esac
flock -u 7
exec 7>&-
case "$LAUNCH_MODE" in
  --repair-logs)
    if nightly_tests_allowed; then
    begin_stage run startup-repair
    launch_log 'CODEX_STARTUP: study retained /root/logs errors before normal build work.'
    startup_rc=0
    dispatch_codex_repairs startup 2>&1 | log_stream || startup_rc=$?
    if (( startup_rc == 75 )); then
      launch_log 'Verified launcher correction pushed; next cron pull installs it before ordinary build work.'
      FINAL_RECORDED=1
      SKIPPED=1
      exit 0
    fi
    if (( startup_rc != 0 )); then
      launch_log 'WARNING: startup repair deferred; retained errors remain available for retry.'
      if [[ "$LAUNCH_MODE" == --repair-logs ]]; then exit "$startup_rc"; fi
    fi
    else
      launch_log 'TEST_WINDOW_CLOSED: startup Codex repair deferred to midnight–6 AM server local time.'
    fi
    ;;
esac
case "$LAUNCH_MODE" in
  --consolidate-logs|--cleanup) ;;
  *) report_pending_locked || true; prune_success || true ;;
esac
if [[ "$LAUNCH_MODE" == --repair-logs ]]; then FINAL_RECORDED=1; exit 0; fi
prune_old_logs || launch_log 'WARNING: initial log retention incomplete.'
begin_stage run launcher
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
checkouts = [base / 'aiatech-assist', base / 'tech-stacks-skills', home / 'run', *projects]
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
# Legacy migration is explicit only: never reintroduce old logs into a fresh session.
if [[ "$LAUNCH_MODE" == --consolidate-logs ]]; then begin_stage run log-maintenance; consolidate_logs; exit $?; fi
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
  local offset
  offset=$(stat -c %s "$LAUNCH_LOG") || offset=0
  maintain_modules 0 || {
    module_rc=$?
    launch_log 'WARNING: module maintenance incomplete; continue independent tests/build with available tools.'
    save_error run modules "$module_rc" unknown "$offset" || return 1
  }
}
managed_tools="$BASE/managed-build-tools"
if [[ -d "$managed_tools" && ! -L "$managed_tools" && -O "$managed_tools" && -f "$managed_tools/.atgv-managed" && ! -L "$managed_tools/.atgv-managed" ]]; then
  export PATH="$managed_tools/node_modules/.bin:$PATH"
fi
if [[ "$LAUNCH_MODE" == --update-modules ]]; then begin_stage run modules; maintain_modules 1 || module_rc=$?; exit "$module_rc"; fi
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
# Main-only maintenance: remove verified merged remote feature/fix branches.
# Do not create PRs, delete open PR branches, or discard unmerged commits.
cleanup_remote_branches(){
  python3 - "$BASE" <<'BRANCH_CLEANUP'
import datetime as dt
import json, re, subprocess, sys, tempfile
from urllib.parse import quote, urlencode
projects=('aiatech-assist','tech-stacks-skills','esports','schoolday','phd','run')
disposable=re.compile(r'(?:feature|fix|bugfix|chore|codex|hotfix)/[A-Za-z0-9._/-]+')
now=dt.datetime.now(dt.timezone.utc)

class Failure(Exception):
    pass

def call(args,cwd=None):
    try:
        p=subprocess.run(args,cwd=cwd,text=True,capture_output=True,timeout=60)
    except (OSError,subprocess.TimeoutExpired):
        raise Failure('command unavailable or timed out')
    if p.returncode:
        if re.search(r'(?i)HTTP\s*(?:401|403)\b|bad credentials|authentication failed|not authenticated|resource not accessible|permission denied|not logged into any GitHub hosts|GH_TOKEN environment variable|returned error: (?:401|403)',p.stderr):
            print('HTTP 403: branch maintenance authentication/permission failure',flush=True)
            raise SystemExit(77)
        raise Failure('remote verification or leased deletion failed')
    return p.stdout

def api(repo,suffix,params=None):
    endpoint='repos/aidilazharo/'+repo+suffix
    if params: endpoint+='?'+urlencode(params)
    return json.loads(call(['gh','api','-H','Accept: application/vnd.github+json',endpoint]))

def pages(repo,suffix,params=None):
    for page in range(1,101):
        batch=api(repo,suffix,dict(params or {},per_page=100,page=page))
        if not isinstance(batch,list): raise Failure('invalid paginated response')
        yield from batch
        if len(batch)<100: return
    raise Failure('pagination limit reached')

def valid(s):
    return isinstance(s,str) and re.fullmatch(r'[0-9a-f]{40}',s) is not None

def contains(repo,ancestor,main):
    if not valid(ancestor) or not valid(main): return False
    if ancestor==main: return True
    result=api(repo,'/compare/'+ancestor+'...'+main)
    return result.get('status') in ('ahead','identical') and result.get('merge_base_commit',{}).get('sha')==ancestor

def has_open_pr(repo,branch):
    return any(pages(repo,'/pulls',{'state':'open','head':'aidilazharo:'+branch})) or any(pages(repo,'/pulls',{'state':'open','base':branch}))

def integrated(repo,branch,tip,main):
    if contains(repo,tip,main): return True
    # Squash and rebase merges require an exact PR head and reachable merge SHA.
    for pr in pages(repo,'/pulls',{'state':'closed','head':'aidilazharo:'+branch,'base':'main'}):
        if not pr.get('merged_at') or pr.get('head',{}).get('sha')!=tip: continue
        if (pr.get('head',{}).get('repo') or {}).get('full_name')!='aidilazharo/'+repo: continue
        if contains(repo,pr.get('merge_commit_sha'),main): return True
    return False

def branch_info(repo,branch):
    info=api(repo,'/branches/'+quote(branch,safe=''))
    if info.get('name')!=branch or not valid(info.get('commit',{}).get('sha')):
        raise Failure('invalid branch response')
    return info

def clean(repo,work):
    if api(repo,'').get('default_branch')!='main':
        print(repo+': non-main default; all branches preserved.',flush=True)
        return
    for item in list(pages(repo,'/branches')):
        name=item.get('name','')
        if not isinstance(name,str) or not disposable.fullmatch(name) or item.get('protected') is not False: continue
        tip=item.get('commit',{}).get('sha')
        if not valid(tip): raise Failure('invalid branch tip')
        if has_open_pr(repo,name):
            print(repo+': preserved open-PR branch '+name,flush=True)
            continue
        main=branch_info(repo,'main')['commit']['sha']
        if not integrated(repo,name,tip,main):
            date=api(repo,'/commits/'+tip).get('commit',{}).get('committer',{}).get('date','')
            try: age=now-dt.datetime.fromisoformat(date.replace('Z','+00:00'))
            except (ValueError,TypeError,AttributeError): age=dt.timedelta(0)
            if age>=dt.timedelta(hours=24):
                print(repo+': stale unmerged branch requires review; preserved '+name,flush=True)
            continue
        # Verify latest protection, tip, PRs and main immediately before deletion.
        fresh=branch_info(repo,name)
        if fresh.get('protected') is not False or fresh['commit']['sha']!=tip or has_open_pr(repo,name):
            print(repo+': changed or protected branch preserved '+name,flush=True)
            continue
        current_main=branch_info(repo,'main')['commit']['sha']
        if main!=current_main and not integrated(repo,name,tip,current_main): continue
        ref='refs/heads/'+name
        call(['git','-c','core.hooksPath=/dev/null','push','--force-with-lease='+ref+':'+tip,
              'https://github.com/aidilazharo/'+repo+'.git',':'+ref],cwd=work)
        print(repo+': deleted verified merged branch '+name,flush=True)

failed=False
with tempfile.TemporaryDirectory(prefix='.branch-cleanup-',dir=sys.argv[1]) as work:
    call(['git','init','--bare',work])
    for repo in projects:
        try: clean(repo,work)
        except (Failure,ValueError,TypeError,AttributeError,KeyError):
            print(repo+': branch maintenance deferred; no unverified deletion.',flush=True)
            failed=True
sys.exit(1 if failed else 0)
BRANCH_CLEANUP
}
run_branch_maintenance(){
  local day marker rc=0
  day=$(TZ=Asia/Kuala_Lumpur date '+%F') || return 1
  marker="$BASE/.run-last-branch-cleanup-day"
  [[ ! -L "$marker" && ( ! -e "$marker" || ( -f "$marker" && -O "$marker" ) ) ]] || return 1
  if [[ "$LAUNCH_MODE" != --cleanup-branches && -f "$marker" && "$(cat "$marker")" == "$day" ]]; then return 0; fi
  command -v gh >/dev/null || return 1
  (
    exec 7>>"$release_lock" || exit 1
    flock -n 7 || exit 2
    cleanup_remote_branches 2>&1 | log_stream || rc=$?
    if (( rc == 77 )); then
      rc=0
      (load_credentials && cleanup_remote_branches 2>&1 | log_stream) || rc=$?
    fi
    (( rc == 0 )) || exit "$rc"
    local checkpoint
    checkpoint=$(mktemp "$BASE/.branch-cleanup-day.XXXXXXXX") || exit 1
    if ! printf '%s\n' "$day" > "$checkpoint" || ! mv -fT -- "$checkpoint" "$marker"; then
      rm -f -- "$checkpoint"; exit 1
    fi
  ) || return $?
}
# Finite CI-style checks only. Development server-runner.sh scripts intentionally
# start long-lived servers and are never invoked by this scheduled launcher.
run_project(){
  local name="$1" dir="$2" output rc=0 remaining limit
  remaining=$(nightly_test_seconds) || return 1
  if (( remaining <= 20 )); then
    launch_log "$name: TEST_WINDOW_CLOSED; tests deferred to next nightly window."
    return 75
  fi
  limit=$((remaining-16))
  (( limit <= 1800 )) || limit=1800
  output=$(mktemp "$LOGROOT/$name-test-$(date -u +%Y%m%dT%H%M%SZ)-XXXXXXXX.log") || return 1
  launch_log "$name: testing synchronized source (no persistent servers); log: $output"
  # The timeout owns the test process group; the children cannot inherit the
  # launcher lock. Never pass fallback GitHub/Atlassian credentials to tests.
  timeout --kill-after=15s "${limit}s" bash -s -- "$name" "$dir" 9>&- 2>&1 <<'PROJECT_TESTS' | log_stream | tee "$output" || rc=$?
set -euo pipefail
name="$1"
cd -- "$2"
unset GITHUB_PAT GH_TOKEN GITHUB_TOKEN ATLASSIAN_API_TOKEN JIRA_API_TOKEN OPENAI_API_KEY CODEX_API_KEY GITHUB_USER_EMAIL ATLASSIAN_USER_EMAIL
require(){ command -v "$1" >/dev/null || { echo "ERROR: $1 is required for $name tests." >&2; exit 1; }; }
case "$name" in
  aiatech-assist)
    require node
    require npm
    require python3
    node -e 'if (Number(process.versions.node.split(".")[0]) < 22) process.exit(1)'
    npm install --ignore-scripts --no-save --no-package-lock --no-audit --no-fund --prefer-offline
    node scripts/generate-ui-theme.js --check
    node --require ./test/local-network-only.js --test test/shared-ui-design-contract.test.js test/br-picker-loading.test.js
    npm run test:audit
    node scripts/verify-copilot-sdk.js
    PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s scripts -p test_aiamalaysia_sync.py
    node --test test/v398-reset-workspace-alias.test.js test/v398-startup-layout.test.js
    ATGV_TEST_FAIL_FAST=1 npm run test:all
    ;;
  tech-stacks-skills)
    require node
    require npm
    require python3
    node scripts/validate-catalog.mjs
    node scripts/validate-webview-libraries.mjs
    PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s scripts -p test_aiamalaysia_sync.py
    shopt -s nullglob
    tests=(tests/*.test.mjs ai-harness/tests/*.test.mjs tech-stacks/nestjs/scaffold/test/static.test.mjs)
    node --test "${tests[@]}"
    for stack in react angular nestjs; do
      (
        cd "tech-stacks/$stack/scaffold"
        npm ci --ignore-scripts --no-audit --no-fund
        npm audit --omit=dev --audit-level=high
        npm test
        npm run build
      )
    done
    ;;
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
  if (( (rc == 124 || rc == 137) && limit < 1800 )); then
    launch_log "$name: TEST_WINDOW_CLOSED; timed out at nightly cutoff, no success checkpoint."
    return 75
  fi
  if (( rc == 124 || rc == 137 )); then launch_log "$name: test deadline exceeded; continue independent work."; fi
  printf '%s: test exit status: %s\n' "$name" "$rc" >> "$output" || { launch_log "$name: ERROR writing test completion marker."; return 1; }
  launch_log "$name: test exit status: $rc"
  if (( rc == 0 )); then rm -f -- "$output" || return 1; fi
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
    PROJECT_WORK=1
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
      PROJECT_WORK=1
      if ! project_git -C "$dir" merge --ff-only --no-overwrite-ignore refs/remotes/origin/main 2>&1 | log_stream; then
        launch_log "$name: ERROR fast-forward refused."; return 1
      fi
    fi
    [[ "$(project_git -C "$dir" rev-parse HEAD)" == "$(project_git -C "$dir" rev-parse refs/remotes/origin/main)" ]] || return 1
    launch_log "$name: synchronized main at $(project_git -C "$dir" rev-parse --short HEAD)."
    if [[ "$action" == run ]]; then
      source=$(project_git -C "$dir" rev-parse HEAD) || return 1
      [[ "$source" =~ ^[a-f0-9]{40}$ ]] || return 1
      ACTIVE_SOURCE="$source"
      ACTIVE_PHASE=test
      marker="$BASE/.atgv-project-$name-tested"
      [[ ! -L "$marker" && ( ! -e "$marker" || ( -f "$marker" && -O "$marker" ) ) ]] || { launch_log "$name: ERROR unsafe test checkpoint."; return 1; }
      if [[ -z "$LAUNCH_MODE" && -f "$marker" && "$(cat "$marker")" == "$source" ]]; then
        launch_log "$name: NO NEW CODE; tests already passed for $source; skipped."
        return 0
      fi
      if ! nightly_tests_allowed; then launch_log "$name: tests deferred outside 00:00–06:00 server local time."; return 0; fi
      PROJECT_WORK=1
      ensure_modules_for_work
      local test_rc=0
      run_project "$name" "$dir" || test_rc=$?
      if (( test_rc == 75 )); then return 0; fi
      if (( test_rc != 0 )); then return "$test_rc"; fi
      [[ "$(project_git -C "$dir" rev-parse HEAD)" == "$source" && -z "$(project_git -C "$dir" status --porcelain --untracked-files=normal)" ]] || { launch_log "$name: ERROR checkout changed during tests; checkpoint not saved."; return 1; }
      stamp=$(mktemp "$BASE/.atgv-project-$name.XXXXXXXX") || return 1
      printf '%s\n' "$source" > "$stamp" && mv -fT -- "$stamp" "$marker" || { rm -f -- "$stamp"; return 1; }
      launch_log "$name: successful test checkpoint saved for $source."
      local version
      version=$(project_log_version "$dir") || version=unknown
      save_success "$name" "$version" "Verified project tests passed" "$ACTIVE_OFFSET" || launch_log "$name: WARNING: success log could not be saved."
    fi
  elif [[ "$behind" != 0 ]]; then
    launch_log "$name: remote updates available; use --sync-projects to apply safely."
  fi
  return 0
}
project_rc=$module_rc
run_other_projects(){
  local action="$1" name err
  local current_action
  for name in esports phd schoolday; do
    current_action="$action"
    if [[ "$action" == run ]] && ! nightly_tests_allowed; then
      current_action=sync
      launch_log "$name: 24-hour source sync; regression deferred to 00:00–06:00 server local time."
    fi
    begin_stage "$name" "$current_action"
    if check_project "$name" "$current_action"; then :
    else
      err=$?
      project_rc=1
      save_error "$name" "$ACTIVE_PHASE" "$err" "$ACTIVE_SOURCE" "$ACTIVE_OFFSET" || fail 'Cannot retain project failure evidence.'
    fi
  done
  if (( module_rc != 0 )); then project_rc=1; fi
  launch_log "Project checks exit status: $project_rc"
  if [[ -z "$LAUNCH_MODE" ]]; then
    begin_stage run branch-maintenance
    local branch_rc=0
    run_branch_maintenance || branch_rc=$?
    if (( branch_rc != 0 && branch_rc != 2 )); then
      launch_log 'ERROR: remote branch maintenance incomplete; retry next cycle.'
      save_error run branch-maintenance "$branch_rc" unknown "$ACTIVE_OFFSET" || return 1
    fi
  fi
}
if [[ "$LAUNCH_MODE" == --cleanup-branches ]]; then
  begin_stage run branch-maintenance
  rc=0
  run_branch_maintenance || rc=$?
  if (( rc == 2 )); then SKIPPED=1; rc=0; fi
  if (( rc != 0 )); then launch_log 'ERROR: remote branch maintenance incomplete.'; fi
  exit "$rc"
fi
case "$LAUNCH_MODE" in
  --projects|--sync-projects|--run-projects|--test-projects|--health-only)
    action=check
    case "$LAUNCH_MODE" in --run-projects|--test-projects) action=run ;; --sync-projects) action=sync ;; --health-only) action=audit ;; esac
    run_other_projects "$action"
    case "$LAUNCH_MODE" in --health-only) ;; *) FINAL_RECORDED=1; exit "$project_rc" ;; esac
    ;;
  '') launch_log 'PRIORITY: ATGV VSIX and release pipeline before other projects.' ;;
esac
begin_stage aiatech-assist sync
AUTH_FALLBACK_USED=0
[[ -d "$REPO" && ! -L "$REPO" ]] || fail 'Missing or unsafe extension checkout.'
[[ "$(git -C "$REPO" rev-parse --show-toplevel)" == "$REPO" ]] || fail 'Invalid extension checkout root.'
if git -C "$BASE" rev-parse --is-inside-work-tree >/dev/null 2>&1; then fail 'Install outside Git checkouts.'; fi
origin="$(git -C "$REPO" remote get-url --all origin)" || fail 'Missing origin.'
case "$origin" in https://github.com/aidilazharo/aiatech-assist|https://github.com/aidilazharo/aiatech-assist.git|git@github.com:aidilazharo/aiatech-assist.git|ssh://git@github.com/aidilazharo/aiatech-assist.git) ;; *) fail 'Unexpected origin.';; esac
auth_retry project_git -C "$REPO" fetch --no-tags https://github.com/aidilazharo/aiatech-assist.git '+refs/heads/main:refs/remotes/origin/main' || fail 'Fetch failed; existing runner preserved, not executed.'
revision="$(git -C "$REPO" rev-parse --verify 'refs/remotes/origin/main^{commit}')" || fail 'Cannot resolve trusted main.'
[[ "$revision" =~ ^[a-f0-9]{40}$ ]] || fail 'Invalid revision.'
ACTIVE_SOURCE="$revision"
# Synchronize the dedicated checkout before using its tracked runner. Never
# reset a dirty checkout or delete a tracked historical launcher by hand.
# Main's removal of scripts/run.sh is applied by the normal fast-forward.
[[ "$(project_git -C "$REPO" symbolic-ref --quiet --short HEAD)" == main ]] || fail 'Extension checkout must be on main.'
git -C "$REPO" merge-base --is-ancestor HEAD "$revision" || fail 'Extension checkout has local commits or diverged; refusing automatic overwrite.'
entry="$(git -C "$REPO" ls-tree "$revision" -- scripts/server-runner.sh)" || fail 'Cannot inspect runner.'
[[ "$entry" =~ ^100(644|755)[[:space:]]blob[[:space:]]([a-f0-9]{40})[[:space:]] ]] || fail 'Runner is not a tracked regular file.'
runner_blob="${BASH_REMATCH[2]}"
[[ -z "$(git -C "$REPO" ls-tree "$revision" -- scripts/run.sh)" ]] || fail 'Trusted main unexpectedly contains a duplicate launcher.'
# Acquire both locks while synchronizing and removing exact obsolete copies.
exec 7>>"$release_lock"
if ! flock -n 7; then SKIPPED=1; launch_log 'Existing release build running; skipped.'; FINAL_RECORDED=1; exit "$project_rc"; fi
legacy_checkout="$REPO/scripts/run.sh"
if [[ -e "$legacy_checkout" || -L "$legacy_checkout" ]]; then
  if ! git -C "$REPO" ls-files --error-unmatch -- scripts/run.sh >/dev/null 2>&1; then
    [[ -f "$legacy_checkout" && ! -L "$legacy_checkout" && -O "$legacy_checkout" ]] || fail 'Unsafe legacy launcher in checkout; inspect manually.'
    rm -f -- "$legacy_checkout" || fail 'Cannot remove obsolete checkout launcher.'
    launch_log 'Removed obsolete untracked scripts/run.sh'
  fi
fi
# Recover only the dedicated server checkout while both launcher locks are held.
# Never overwrite local commits, discard changes, or apply a stash to a build.
[[ "$(git -C "$REPO" symbolic-ref --quiet --short HEAD)" == main ]] || fail 'Extension checkout must remain on main.'
git -C "$REPO" merge-base --is-ancestor HEAD "$revision" || fail 'Extension checkout has local commits or diverged; refusing automatic overwrite.'
for operation in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD REBASE_HEAD rebase-merge rebase-apply sequencer BISECT_START; do
  operation_path=$(git -C "$REPO" rev-parse --path-format=absolute --git-path "$operation") || fail 'Cannot inspect Git operation state.'
  [[ ! -e "$operation_path" && ! -L "$operation_path" ]] || fail 'Extension checkout has an unfinished Git operation; manual recovery required.'
done
checkout_status=$(git -C "$REPO" status --porcelain --untracked-files=normal --ignore-submodules=none) || fail 'Cannot inspect extension checkout status.'
if [[ -n "$checkout_status" ]]; then
  original_head=$(git -C "$REPO" rev-parse --verify HEAD) || fail 'Cannot resolve recovery base.'
  previous_stash=$(git -C "$REPO" rev-parse --verify -q refs/stash || true)
  launch_log 'Extension checkout is dirty; preserving local changes before synchronization.'
  git -C "$REPO" -c user.name='ATGV Server Recovery' -c user.email='atgv-recovery@localhost' stash push --include-untracked --message "ATGV server recovery $(date -u +%Y%m%dT%H%M%SZ) $original_head" 2>&1 | log_stream || fail 'Cannot stash extension changes safely; inspect checkout and stash.'
  recovery_sha=$(git -C "$REPO" rev-parse --verify refs/stash) || fail 'Recovery stash missing; refusing to synchronize.'
  [[ "$recovery_sha" =~ ^[a-f0-9]{40}$ && "$recovery_sha" != "$previous_stash" ]] || fail 'Recovery did not create a new stash.'
  [[ "$(git -C "$REPO" rev-parse --verify "$recovery_sha^1")" == "$original_head" ]] || fail 'Recovery stash base mismatch.'
  recovery_ref="refs/atgv/recovery/$recovery_sha"
  git -C "$REPO" update-ref "$recovery_ref" "$recovery_sha" || fail 'Cannot pin recovery stash; original stash retained.'
  launch_log "Local changes preserved in $recovery_ref; not reapplied or pushed."
  checkout_status=$(git -C "$REPO" status --porcelain --untracked-files=normal --ignore-submodules=none) || fail 'Cannot verify recovered checkout.'
  [[ -z "$checkout_status" ]] || fail 'Extension checkout remains dirty after recovery; refusing to build.'
fi
if [[ "$(git -C "$REPO" rev-parse HEAD)" != "$revision" ]]; then
  project_git -C "$REPO" merge --ff-only --no-overwrite-ignore "$revision" 2>&1 | log_stream || fail 'Cannot fast-forward extension checkout.'
fi
[[ "$(git -C "$REPO" rev-parse HEAD)" == "$revision" ]] || fail 'Extension checkout does not match pinned main.'
checkout_status=$(git -C "$REPO" status --porcelain --untracked-files=normal --ignore-submodules=none) || fail 'Cannot verify synchronized checkout status.'
[[ -z "$checkout_status" ]] || fail 'Extension checkout changed during synchronization; refusing to build.'
[[ -d "$REPO/scripts" && ! -L "$REPO/scripts" && -f "$TARGET" && ! -L "$TARGET" && -O "$TARGET" ]] || fail 'Unsafe tracked runner.'
[[ "$(git -C "$REPO" hash-object --no-filters -- "$TARGET")" == "$runner_blob" ]] || fail 'Tracked runner differs from trusted main.'
bash -n "$TARGET" || fail 'Tracked runner syntax validation failed.'
# Remove only the exact obsolete parent-level script copies after the
# canonical runner has been verified. Never delete project data or locks.
for obsolete in "$BASE/run.sh" "$BASE/server-runner.sh"; do
  if [[ -e "$obsolete" || -L "$obsolete" ]]; then
    [[ -f "$obsolete" && ! -L "$obsolete" && -O "$obsolete" ]] || fail 'Unsafe obsolete script; inspect manually.'
    rm -f -- "$obsolete" || fail 'Cannot remove obsolete parent-level script.'
    launch_log "Removed obsolete copy: $obsolete"
  fi
done
flock -u 7
exec 7>&-
# Always invoke the trusted builder. Only it can validate remote release assets,
# exact source and checksums before deciding that no new build is needed.
begin_stage aiatech-assist runner "$revision"
# Explicit smoke/import tests are also subject to the same nightly boundary.
if [[ "$LAUNCH_MODE" == --headless || "$LAUNCH_MODE" == --br-upload ]]; then
  if ! nightly_tests_allowed; then
    launch_log 'TEST_WINDOW_CLOSED: explicit smoke/import test deferred.'
    FINAL_RECORDED=1
    exit 0
  fi
fi
case "$LAUNCH_MODE" in
  ''|--build-full|--build-package) ensure_modules_for_work; if (( module_rc != 0 )); then project_rc=1; fi ;;
esac
launch_log "Using tracked runner: $TARGET at $revision"
export ATGV_RUNNER_REVISION="$revision"
export ATGV_LAUNCH_HOME="$LAUNCH_HOME"
export ATGV_SERVER_LOG_ROOT="$LOGROOT"
# The master launcher owns per-project error reporting; avoid competing
# generic issue reporters inside the ATGV pipeline for this invocation.
export ATGV_SERVER_REPORT_ISSUES=0 ATGV_REPAIR_ISSUES=0
# GitHub CLI preflight is read-only. Only a remote authentication failure can
# enable fallback credentials for the ATGV release/issue runner.
case "${1:-}" in
  ''|--build-full|--build-package|--issues)
    if command -v gh >/dev/null; then auth_retry gh auth status --hostname github.com || fail 'GitHub authentication preflight failed.'; fi ;;
esac
# Correlate child receipts to this launch, not earlier retained failures.
export ATGV_RUN_INVOCATION="$(python3 -c 'import uuid; print(uuid.uuid4().hex)')"
ATGV_RUN_STARTED_NS="$(python3 -c 'import time; print(time.time_ns())')"
# Never automatically replay a potentially side-effecting release pipeline.
rc=0
if (( AUTH_FALLBACK_USED )); then
  (load_credentials && /bin/bash "$TARGET" "$@" 2>&1 | log_stream) || rc=$?
else
  /bin/bash "$TARGET" "$@" 2>&1 | log_stream || rc=$?
fi
case "$LAUNCH_MODE" in ''|--build-package|--build-full) record_atgv_publication || launch_log "WARNING: ATGV publication success log could not be saved." ;; esac
if (( rc != 0 )); then
  if (( rc != 130 && rc != 143 )); then
    read -r error_repo error_phase error_source child_log <<< "$(atgv_failure_context)"
    save_error "$error_repo" "$error_phase" "$rc" "$error_source" "$ACTIVE_OFFSET" || fail 'Cannot retain ATGV failure evidence.'
    append_child_diagnostics "${SESSION_ERRORS[${#SESSION_ERRORS[@]}-1]}" "$child_log" || launch_log 'WARNING: child diagnostics unavailable; launcher evidence retained.'
    if [[ -z "$LAUNCH_MODE" ]]; then
      launch_log 'ATGV priority attempt failed; continuing independent project checks.'
      run_other_projects run
    fi
  fi
  FINAL_RECORDED=1
  exit "$rc"
fi
# Only the trusted child builder may certify a no-build cycle. A success
# alone is insufficient (it may have just generated a new VSIX).
if [[ -z "$LAUNCH_MODE" ]]; then
  if tail -c "+$((ACTIVE_OFFSET+1))" -- "$LAUNCH_LOG" | grep -E 'NO NEW CODE: (remote package-only release verified; full regression remains scheduled\.|both remote releases and checksums verified\.)' >/dev/null; then
    IDLE_RELEASE=1
  fi
  run_other_projects run
  begin_stage run issue-scan
  dispatch_codex_repairs issues 2>&1 | log_stream || launch_log 'WARNING: GitHub issue scan deferred.'
  ISSUE_SCAN_DONE=1
  if nightly_tests_allowed; then
    begin_stage run priority-repair
    launch_log 'CODEX_NIGHT_PRIORITY: build/test checks finished; review retained errors before idle backlog.'
    repair_rc=0
    dispatch_codex_repairs startup 2>&1 | log_stream || repair_rc=$?
    NIGHT_REPAIR_DONE=1
    if (( repair_rc != 0 )); then
      IDLE_RELEASE=0
      launch_log 'CODEX_IDLE_DEFERRED: retained repair requires another cycle.'
    fi
  fi
  if (( IDLE_RELEASE && ! PROJECT_WORK && project_rc == 0 && ${#SESSION_ERRORS[@]} == 0 )); then
    begin_stage run idle-codex
    launch_log 'CODEX_IDLE: release verified without new VSIX; checking all project revisions before bounded maintenance.'
    dispatch_codex_repairs idle 2>&1 | log_stream || launch_log 'WARNING: idle Codex maintenance deferred; normal build outcome unchanged.'
  else
    launch_log 'CODEX_IDLE_SKIPPED: build, project update, test or failure took priority.'
  fi
fi
FINAL_RECORDED=1
exit "$project_rc"
