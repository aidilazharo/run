# Server manager

Canonical source for the independent Linux master launcher, not an ATGV extension release repository. Run directly from a checkout at `/root/run/run.sh`, or use an installed copy at `/root/run.sh`. Both resolve all operational paths from the server account's home, not the script directory. It checks the main branches of esports, phd, schoolday, aiatech-assist and tech-stacks-skills; unchanged verified sources are skipped. All persistent scheduled logs use `~/logs/`.

## Run directly from a Git checkout

```bash
cd "$HOME/run"
git pull --ff-only origin main && chmod +x run.sh && ./run.sh
```

For root cron, use one entry only (disable the old installed-copy entry if switching):

```cron
*/5 * * * * cd /root/run && git pull --ff-only origin main && chmod +x run.sh && ./run.sh
```

The launcher lock is shared with the installed copy, and all logs remain under `/root/logs/`. Git pull only updates the independent server-manager source. The launcher determines whether any project requires work.

## Optional standalone install or update

Stop any old scheduled launcher before first migration. From the dedicated server account:

```bash
cd "$HOME"
tmp=$(mktemp "$HOME/.run.sh.XXXXXXXX")
curl -fsSL https://raw.githubusercontent.com/aidilazharo/run/main/run.sh -o "$tmp" &&
bash -n "$tmp" && chmod 700 "$tmp" && mv -fT -- "$tmp" "$HOME/run.sh"
```

Subsequent updates can use `update.sh` from this repository; it shares the launcher's process lock and replaces the installed script only after syntax validation. Keep cron pointing to the same absolute home path. Never upload real credentials or raw logs. 

- `run.sh`: master scheduler, change detection, module maintenance, centralized logs, project testing.
- `update.sh`: atomic launcher installation/update from this repository.
- `install-atgv-linux.sh`: optional dedicated server build/test tool bootstrap.
- `credentials.env.example`: placeholders only; actual credentials stay under `~/credentials/.env`.
- `test/`: launcher regression checks; run `node --test test/*.test.js`.
- ATGV-specific release/test modules remain in [aiatech-assist](https://github.com/aidilazharo/aiatech-assist/tree/main/scripts), loaded at its pinned source revision only when needed.

See [server operations](docs/LINUX-SERVER-RUNNER.md) for modes, logs and checkpoints.
