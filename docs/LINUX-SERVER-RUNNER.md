# Dedicated Linux ATGV server

Run `run.sh` from the independent checkout `~/run/run.sh` (`/root/run/run.sh` for root), or install it as `~/run.sh`. Both use the account's home directory for all operational paths regardless of script location. It fetches the trusted extension main revision, validates and atomically updates `server-runner.sh`, then executes pinned modules. Existing cron invocations with no arguments retain scheduled release behavior.

| Command | Purpose |
|---|---|
| `~/run.sh --check` | Validate shell modules and existing embedded builder checks |
| `~/run.sh --health-only` | Resource, repository, native SQLite, npm, Xvfb and VS Code checks |
| `~/run.sh --cleanup` | Move positively identified legacy home files into a private `cleanup-archive/` with a restore manifest |
| `~/run.sh --build-full` | Full extension and library tests; existing weekday/source/release rules decide whether the base version advances |
| `~/run.sh --build-package` | Skip full regression suites, never advance base version or run AI source repair; retain mandatory design, catalog and package verification and existing verified-release publication |
| `~/run.sh --headless` | Isolated actual VS Code extension-host activation, command registration and native SQLite smoke |
| `~/run.sh --br-upload` | Import PDF/DOCX/XLSX files from `business-requirements/`, using production extraction and chunking without sending contents to AI or Jira |
| `~/run.sh --issues` | Create/deduplicate metadata-only GitHub issues for eligible new failed runs and remove exact linked logs only after GitHub marks those issues closed/completed |

Create `~/credentials/` with mode 700 and `~/credentials/.env` with mode 600 outside both checkouts. Copy the four literal assignments from `credentials.env.example` and fill them locally. The launcher first uses existing authentication, without reading the dotenv file. Only an explicit remote permission/authentication failure (including HTTP 401/403) enables a single retry with protected dotenv values. The launcher never sources or executes dotenv content. GitHub PAT is used for GitHub CLI and HTTPS Git. Offline test processes do not use Atlassian credentials. Do not upload credentials or raw logs to GitHub.

Launcher session logs, detailed build/test logs, and machine-readable issue receipts are in `~/logs/` (`/root/logs/` for root). Each launcher run creates a private timestamped `run-*.log` with redacted console output and exit status. Build/test logs are the authoritative issue-linked evidence; launcher transcripts are retained separately. Run `~/run.sh --cleanup` to move recognized legacy logs and their receipts from `extension-library/logs/` without overwriting existing files. Review remaining legacy entries manually. Existing fallback repair logs remain under their existing issue workflow; legacy logs without trusted receipts are preserved. Successful or skipped runs do not produce failure issues. Set `ATGV_SERVER_REPORT_ISSUES=0` to disable automatic issue reporting. The cleanup command is conservative: it moves files, never deletes source, and leaves ambiguous npm files or mixed directories in place for review. Stop other manually started jobs before consolidation. Global OS packages and isolated temporary profiles are not moved.

The installer provides the non-root `atgv-test` account; headless tests use it when the launcher runs as root. Real headless smoke is not full visual or multi-user BR acceptance, and the BR import probe is not a live AI/Jira workflow. Do not close backlog items on this evidence alone.

Existing scheduled release behavior remains dedicated-checkout-only and may discard local non-ignored uncommitted changes. Explicit build modes instead refuse dirty checkouts. Package-only may publish a verified same-base build through the existing release mechanism; it is not a full-test release.

## Migration from the previous layout

Stop scheduled runs, replace the home launcher with the current source copy, move the old credentials directory only if the new destination does not exist, and update cron to call either `~/run/run.sh` or `~/run.sh` (use an absolute path in cron, not both). Preserve existing credentials on conflict. Do not leave old scheduled launchers enabled. The canonical home launcher and credentials are excluded from cleanup. Legacy copies are reported for manual review.

## Sibling project checkouts

The launcher manages nested checkouts `~/esports/esports`, `~/phd/phd`, and `~/schoolday/schoolday` on the corresponding `aidilazharo` repositories' main branches. A legacy flat checkout is reported and preserved, not overwritten or nested into automatically.

- `~/run.sh --projects`: clone missing/empty nested folders and report status.
- `~/run.sh --sync-projects`: also fast-forward clean main branches without local-only commits.
- `~/run.sh --test-projects` (or legacy `--run-projects`): sync and run finite tests only.
- `~/run.sh`: sync and test the three projects, then execute the ATGV release pipeline even if a sibling test fails. Return nonzero if a project or ATGV fails.
- `~/run.sh --health-only`: inspect projects without cloning or testing.

The scheduled launcher never executes sibling `scripts/server-runner.sh` files, which are foreground development web servers. Esports runs tracked PHP/JavaScript syntax checks, PHP regression tests and an SMS-transport check; PhD validates its static website and sitemap; Schoolday generates logos, installs project dependencies, runs web/API/signalling tests and builds the web/API. These are finite source checks, not native-device, live database, deployment or browser acceptance tests. Missing dependencies fail with a diagnostic; the launcher does not deploy applications.

Each project test has a 30-minute deadline and does not inherit the launcher lock. Separate redacted `*-test-*.log` files and the central launcher transcript live in `~/logs/`. Only Git clone/fetch and read-only GitHub authentication checks may retry with protected dotenv credentials after an explicit remote authentication failure; sibling tests receive no configured GitHub/Atlassian tokens and are never automatically replayed. Local changes and non-main branches are preserved. The ATGV release pipeline is never automatically replayed.

## Required module maintenance

Scheduled builds and explicit build/test modes refresh required build/test modules once per Malaysian calendar day; `~/run.sh --update-modules` forces the maintenance step without running tests or releasing. On root Debian/Ubuntu systems, only the allowlisted tool packages are installed/upgraded using the existing apt repositories (PHP CLI and extensions, Composer, Git, Python/pip/venv, GitHub CLI, compiler and archive utilities). Node.js is updated through apt only when its candidate supports the minimum runtime and does not change the current major. If a compatible Node/npm runtime is missing, use the existing installer. npm stays within its active major; npm and official Codex CLI are staged and verified in a dedicated local directory before replacing the previous managed tools. No global npm overwrite, unrestricted OS upgrade, automatic reboot or application server startup. Failed maintenance is logged, returns nonzero and does not prevent independent project checks or ATGV builds. Project npm dependencies still follow lockfiles and Python requirements; no dependency manifest or lockfile is deliberately changed by maintenance. Run `--health-only` for read-only status.

## Daily log cleanup

The first scheduled/build/test run each Malaysian calendar day deletes recognized successful or skipped launcher logs, successful project test logs with a terminal exit marker, and successful ATGV build/server logs with matching exit-zero receipts, provided their last modification was on an earlier Malaysian day. Run `~/run.sh --clean-logs` to force the same cleanup without building. The current day's logs, current session, failed or incomplete logs, unknown filenames, symlinks, hardlinks, and all JSON receipts are preserved. Failed issue-linked logs continue to use the existing verified GitHub closure process. Cleanup runs under the shared launcher lock and reports counts and reclaimed bytes to the session log; failure does not stop independent builds. No recursive deletion or cleanup outside the private home logs directory.

## One central server log directory

All scheduled project tests, npm/Composer/Python console output, module maintenance, ATGV release builds and headless/BR test sessions use `~/logs/` (`/root/logs/` on the root server). The launcher exports the canonical log path before running any subprocess. Separate timestamped files within that single directory preserve project identity and issue receipts; npm's separate persistent debug log files are disabled because console output is already captured. Temporary raw test logs may be staged privately and merged into the persistent build log. The scheduled launcher does not run application servers or change live application/OS logging.

Before daily cleanup, the launcher consolidates recognized completed legacy logs (including failure receipts) from known checkout `logs/` and `test-logs/` directories, with no overwrite. Current-day, unknown, unverified, tracked, linked or colliding files remain in place for review; empty recognized legacy directories are removed. `~/run.sh --consolidate-logs` performs just the consolidation, not builds or deletion of completed logs. A running release build defers migration. Daily cleanup retains unresolved failure evidence.

## Source-change gate

Scheduled `~/run.sh` polls main and skips sibling tests when their exact source commit matches the last successful clean test checkpoint. The ATGV release builder records both extension and library source revisions only after successful publication; scheduled runs skip the entire ATGV pipeline when both remote main revisions match that checkpoint. No npm install, regression suite, package, AI repair, or optional scripts start for already verified unchanged source. Module maintenance is deferred until work is needed, unless explicitly requested; daily log maintenance and short Git checks still run. The first run without a checkpoint validates the current source once. Failed or interrupted revisions remain unverified and are eligible for retry; explicit `--test-projects`, `--build-full` and `--build-package` bypass source-change skipping. To process issue reports without source changes, use the explicit issue workflow. Checkpoints live outside the repositories in `~/extension-library/` and are not affected by daily log deletion.
