'use strict';
const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const cp=require('node:child_process');
const s=fs.readFileSync(path.join(__dirname,'../run.sh'),'utf8');
test('scheduled sibling checks are finite and do not invoke development servers',()=>{
 const fn=s.slice(s.indexOf('run_project(){'),s.indexOf('check_project(){'));
 assert.ok(fn.includes('timeout --kill-after=15s 1800s bash -s'));
 assert.ok(fn.includes('9>&-'));
 assert.doesNotMatch(fn,/server-runner\.sh|http\.server|vite (dev|preview)|php -S|npm (start|run dev)/);
 for(const command of ['php "$test"','python3 scripts/validate_site.py','npm test','npm run build'])assert.ok(fn.includes(command),command);
 assert.ok(s.includes("--run-projects|--test-projects) action=run"));
 assert.ok(s.includes('check_project "$name" "$action" || project_rc=1'));
 assert.ok(s.indexOf('check_project "$name" "$action" || project_rc=1')<s.indexOf('Runner updated from $revision'));
});
test('launcher and embedded test shell parse on Linux', {skip:process.platform==='win32'},()=>{
 const full=cp.spawnSync('bash',['-n'],{input:s,encoding:'utf8'});
 assert.equal(full.status,0,full.stderr||String(full.error||''));
 const embedded=s.split("<<'PROJECT_TESTS'")[1].split('\n').slice(1).join('\n').split('\nPROJECT_TESTS')[0];
 const check=cp.spawnSync('bash',['-n'],{input:embedded,encoding:'utf8'});
 assert.equal(check.status,0,check.stderr||String(check.error||''));
});

test('required module maintenance is daily, bounded and does not perform broad system upgrades',()=>{
 const fn=s.slice(s.indexOf('maintain_modules(){'),s.indexOf('# Load dotenv'));
 assert.ok(fn.includes('TZ=Asia/Kuala_Lumpur date +%F'));
 assert.ok(fn.includes('apt-get -o DPkg::Lock::Timeout=30 install -y --no-remove --no-install-recommends'));
 assert.ok(fn.includes('php-cli php-mysql'));
 assert.ok(fn.includes('"npm@$npm_major" @openai/codex@latest'));
 assert.ok(fn.includes('timeout --kill-after=15s 600s'));
 assert.ok(fn.includes('mv -T -- "$stage" "$managed"'));
 assert.ok(fn.includes('module maintenance incomplete; continue independent tests/build'));
 assert.doesNotMatch(fn,/apt-get\s+(?:upgrade|dist-upgrade|autoremove)|\bnpm update\b/);
 assert.ok(s.includes('project_rc=$module_rc'));
});

test('daily log cleanup keeps current-day, failed, incomplete and unknown logs', {skip:process.platform==='win32'},()=>{
 const os=require('node:os');
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'atgv-log-cleanup-'));
 try{
  const old=new Date(Date.now()-3*86400000);
  const put=(name,body,age=true)=>{const p=path.join(root,name);fs.writeFileSync(p,body);if(age)fs.utimesSync(p,old,old);return p;};
  const current=put('run-20261205T000000Z-current.log','2026-12-05T00:00:00Z [ATGV launcher] Exit status: 0');
  const good=put('run-20261201T000000Z-good.log','2026-12-01T00:00:00Z [ATGV launcher] Exit status: 0');
  const failed=put('run-20261201T000000Z-failed.log','2026-12-01T00:00:00Z [ATGV launcher] Exit status: 1');
  const today=put('run-20261205T000000Z-today.log','2026-12-05T00:00:00Z [ATGV launcher] Exit status: 0',false);
  const pending=put('phd-test-20261201T000000Z-pending.log','phd: finite tests completed successfully.');
  const project=put('phd-test-20261201T000000Z-good.log','phd: test exit status: 0');
  const unknown=put('custom.log','keep');
  const build=put('build-atgv-release-20261201-000000-123-release.log','success');
  const receipt=put(path.basename(build)+'.json',JSON.stringify({schema:1,log:path.basename(build),exit:0}));
  const linked=put('build-atgv-release-20261201-000000-456-release.log','failure');
  const linkedReceipt=put(path.basename(linked)+'.json',JSON.stringify({schema:1,log:path.basename(linked),exit:1,issue:42}));
  const link=path.join(root,'run-20261201T000000Z-link.log');fs.symlinkSync(good,link);
  const python=s.split("<<'DAILY_LOG_CLEANUP'")[1].split('\n').slice(1).join('\n').split('\nDAILY_LOG_CLEANUP')[0];
  const result=cp.spawnSync('python3',['-',root,current],{input:python,encoding:'utf8'});
  assert.equal(result.status,0,result.stderr||String(result.error||''));
  for(const p of [good,project,build])assert.equal(fs.existsSync(p),false,p);
  for(const p of [current,failed,today,pending,unknown,receipt,linked,linkedReceipt])assert.ok(fs.existsSync(p),p);
  assert.ok(fs.lstatSync(link).isSymbolicLink());
  assert.match(result.stdout,/deleted=3/);
 }finally{fs.rmSync(root,{recursive:true,force:true});}
});

test('all scheduled subprocesses inherit the central log root before maintenance',()=>{
 assert.ok(s.indexOf('export ATGV_SERVER_LOG_ROOT="$LOGROOT"')<s.indexOf('maintain_modules(){'));
 assert.ok(s.includes('export npm_config_logs_max=0 NPM_CONFIG_LOGS_MAX=0'));
 assert.ok(s.indexOf('consolidate_logs(){')<s.indexOf('clean_daily_logs(){'));
 assert.ok(s.includes('if ! flock -n 7; then'));
 assert.ok(s.includes('os.link(p, dest, follow_symlinks=False)'));
});

test('scheduled no-change gate uses successful source checkpoints and bypasses heavy work',()=>{
 assert.ok(s.includes('NO NEW CODE; tests already passed'));
 assert.ok(s.includes('run_project "$name" "$dir" || return $?'));
 assert.ok(s.indexOf('run_project "$name" "$dir" || return $?')<s.indexOf('successful test checkpoint saved'));
 assert.ok(s.includes('if [[ -z "$LAUNCH_MODE" && -f "$marker"'));
 assert.ok(s.includes('lib_revision=$(printf'));
 assert.ok(s.includes('== "$revision $lib_revision"'));
 assert.ok(s.indexOf('No build, tests or AI repair started.')<s.indexOf('Runner updated from $revision'));
 assert.ok(s.includes('ensure_modules_for_work'));
});

test('launcher has one copy of every embedded program and valid Python syntax', {skip:process.platform==='win32'},()=>{
 for(const name of ['CONSOLIDATE_LOGS','DAILY_LOG_CLEANUP']){
  const start="<<'"+name+"'";
  assert.equal(s.split(start).length,2);
  const code=s.split(start)[1].split('\n').slice(1).join('\n').split('\n'+name)[0];
  const result=cp.spawnSync('python3',['-c','import sys; compile(sys.stdin.read(), "<embedded>", "exec")'],{input:code,encoding:'utf8'});
  assert.equal(result.status,0,result.stderr||String(result.error||''));
 }
 assert.equal(s.split('check_project(){').length,2);
});

test('checkout and standalone launchers resolve the same server home and shared lock', {skip:process.platform==='win32'},()=>{
 const os=require('node:os');
 const home=fs.mkdtempSync(path.join(os.tmpdir(),'atgv-launch-home-'));
 try{
  const checkout=path.join(home,'run');
  fs.mkdirSync(checkout);
  fs.mkdirSync(path.join(home,'extension-library'));
  for(const script of [path.join(checkout,'run.sh'),path.join(home,'run.sh')]){
   fs.writeFileSync(script,s,{mode:0o700});
   const result=cp.spawnSync('bash',[script,'--clean-logs'],{cwd:checkout,env:{...process.env,HOME:home},encoding:'utf8',timeout:20000});
   assert.equal(result.status,0,(result.stdout||'')+(result.stderr||'')+String(result.error||''));
   assert.ok(result.stdout.includes(path.join(home,'logs','run-')));
   assert.ok(fs.existsSync(path.join(home,'extension-library','.atgv-launcher.lock')));
   assert.ok(!fs.existsSync(path.join(checkout,'logs')));
   assert.ok(!fs.existsSync(path.join(checkout,'extension-library')));
  }
 }finally{fs.rmSync(home,{recursive:true,force:true});}
});
