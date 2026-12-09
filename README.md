# PolyADOTool

A small command-line tool for Azure DevOps features that are only accessible through the REST API, not the UI.

- **Windows:** PowerShell version, no dependencies beyond PowerShell 5.1+ / PowerShell Core.
- **macOS / Linux:** Bash version, needs only `bash`, `curl` and `jq` (all preinstalled on macOS; `jq` via `brew install jq` / `apt install jq` on Linux).

Current tool: **`Ado-TestRunTool.ps1`** / **`Ado-TestRunTool.sh`** — delete test runs (including linked test outcomes), export test run lists, and move test suites to a new parent suite. For daily use, see the pre-filled launchers **`Example-Run.ps1`** / **`Example-Run.sh`**. Both versions have the same features and flags (see [Parity](#parity-between-the-powershell-and-bash-versions)).

## Features

### 1. Delete a test run (including linked outcomes)
Azure DevOps has no UI for deleting a test run, and deleted runs clutter reports. This action:

- Resolves the run and shows what will be deleted (name, state, URL).
- Lists all linked test results/outcomes, grouped by outcome (Passed, Failed, ...).
- Asks for confirmation, then deletes the run via the REST API.
- Verifies afterwards that both the run and its results are gone (404), so nothing is left dangling.

### 2. List and export test runs
- Fetches **all** test runs in the project (paged, no 1000-item limit, with `includeRunDetails=true` so identity fields like `owner` are fully populated).
- Saves them to a timestamped CSV in the current directory (override with `-OutputPath`).
- CSV columns: id, name, state, outcome, plan, automation flag, dates, total/passed/failed counts, web URL, who started the run (`startedBy` + `startedByUniqueName`), and the run owner shown as "Owned by" in the UI (`owner` + `ownerUniqueName`). The runs list returns these identities shallow, so missing names are resolved via the Identities API (`GET /_apis/identities?id=...`); that may need the additional **Identity (read)** PAT scope — without it the export still works but those columns stay empty. Runs with no `startedBy`/`owner` recorded in the API (the field is `null`) get empty values.
- Prints a short preview (10 most recent runs).

### 3. Update a test suite's parent (move a suite)
There is no quick UI action for re-parenting a nested suite. This action:

- Asks for the suite ID and resolves the test plan that contains it (pass `-PlanId` to skip the search).
- Shows the suite and its current parent.
- Asks for the new parent suite ID, asks for confirmation, then sends `PATCH /_apis/testplan/Plans/{planId}/suites/{suiteId}` with body `{"name": null, "parentSuite": {"id": <newParentId>}}`.
- Shows the new parent from the API response.

### Interaction modes
- **Interactive menu** by default: choose `[1]` delete run (then enter the ID), `[2]` export runs, `[3]` move a test suite to a new parent (then enter the suite ID and the new parent ID), `[Q]` quit.
- **Non-interactive** for scripting/CI: `-RunId <id>` deletes directly, `-ListRuns` exports directly, `-SuiteId <id> -NewParentId <id> [-PlanId <id>]` moves a suite directly.

## Usage

### Quick start: `Example-Run.ps1` (recommended for daily use)

If you work on the same project most of the time, open **`Example-Run.ps1`** once, set `$Organization` and `$Project` at the top, and from then on just run:

```powershell
.\Example-Run.ps1                     # interactive menu
.\Example-Run.ps1 -RunId 1234 -Force  # extra arguments are forwarded to the tool
.\Example-Run.ps1 -ListRuns           # e.g. -RunId / -ListRuns / -OutputPath
```

On the first run in a window you are prompted for your PAT with secure (non-echoing) input; it is set as `AZURE_DEVOPS_PAT` for the current session only and never written to disk, so it cannot be committed by accident. Later runs in the same window skip the prompt. To skip the prompt in every window, set `$env:AZURE_DEVOPS_PAT` yourself in your `$PROFILE`.

> If Windows refuses to run scripts ("running scripts is disabled"), run `Set-ExecutionPolicy -Scope CurrentUser RemoteSigned` once.

### Direct usage

```powershell
# One-time setup: create a PAT with the "Test (read & write)" scope
# https://learn.microsoft.com/en-us/azure/devops/organizations/accounts/use-personal-access-tokens-to-authenticate
$env:AZURE_DEVOPS_PAT = "<your PAT>"

# Interactive
.\Ado-TestRunTool.ps1 -Organization myorg -Project myproject

# Delete a specific run directly
.\Ado-TestRunTool.ps1 -Organization myorg -Project myproject -RunId 1234 -Force

# Export all runs to CSV directly
.\Ado-TestRunTool.ps1 -Organization myorg -Project myproject -ListRuns -OutputPath C:\temp\runs.csv

# Move test suite 87 under suite 81 directly
.\Ado-TestRunTool.ps1 -Organization myorg -Project myproject -SuiteId 87 -NewParentId 81 -Force
```

> The PAT is only read from the environment (`AZURE_DEVOPS_PAT`, fallback `AZDO_PAT`) and is never stored, logged, or written by the script. Each colleague uses their own PAT.

#### Set the PAT permanently on Windows (optional)

The easiest way to set a persistent environment variable in PowerShell is `[Environment]::SetEnvironmentVariable` with the `User` scope — it is stored in your user profile (registry `HKCU\Environment`), needs no admin rights, and every new PowerShell window picks it up automatically:

```powershell
[Environment]::SetEnvironmentVariable("AZURE_DEVOPS_PAT", "enter_your_PAT_here", "User")
```

Then open a new PowerShell window, or refresh the current one with `$env:AZURE_DEVOPS_PAT = [Environment]::GetEnvironmentVariable("AZURE_DEVOPS_PAT", "User")`. To remove it again: `[Environment]::SetEnvironmentVariable("AZURE_DEVOPS_PAT", $null, "User")`. For the current window only, `$env:AZURE_DEVOPS_PAT = "<your PAT>"` is enough. Note that the `User`-scope value is stored in plaintext in the registry — if that bothers you, keep the PAT in the Windows Credential Manager instead and load it into `$env:AZURE_DEVOPS_PAT` from your `$PROFILE`.

### macOS / Linux: `Ado-TestRunTool.sh` / `Example-Run.sh`

The Bash port is feature-identical to the PowerShell version (same menu, flags, CSV columns, paging and verification). Requirements: `bash` (the macOS default 3.2 works), `curl`, `jq`.

```bash
# One-time setup: create a PAT with the "Test (read & write)" scope
# https://learn.microsoft.com/en-us/azure/devops/organizations/accounts/use-personal-access-tokens-to-authenticate
export AZURE_DEVOPS_PAT="<your PAT>"

# Interactive
./Ado-TestRunTool.sh -o myorg -p myproject

# Delete a specific run directly
./Ado-TestRunTool.sh -o myorg -p myproject -r 1234 -f

# Export all runs to CSV directly
./Ado-TestRunTool.sh -o myorg -p myproject -l -O /tmp/runs.csv

# Move test suite 87 under suite 81 directly
./Ado-TestRunTool.sh -o myorg -p myproject -s 87 -n 81 -f

# Pre-filled launcher (edit Example-Run.sh once, then just run it)
./Example-Run.sh                     # interactive menu; prompts for the PAT if unset
./Example-Run.sh -r 1234 -f          # extra arguments are forwarded to the tool
```

Flags: `-o/-Organization`, `-p/-Project`, `-r/-RunId`, `-l/-ListRuns`, `-s/-SuiteId`, `-n/-NewParentId`, `-P/-PlanId`, `-O/-OutputPath`, `-f/-Force`, `-w/-WhatIf`, `-h/-Help` (long `--...` forms also work). The PAT is only read from `AZURE_DEVOPS_PAT` (fallback `AZDO_PAT`); `Example-Run.sh` prompts for it with hidden input and exports it for the current shell only — never written to disk.

#### Set the PAT permanently (optional)

Instead of exporting `AZURE_DEVOPS_PAT` in every terminal, add it once to your shell's startup file — every new terminal then has it, and `Example-Run.sh` skips the prompt:

```bash
# macOS (default shell is zsh)          # Linux (default shell is bash)
echo 'export AZURE_DEVOPS_PAT="<your PAT>"' >> ~/.zshrc
echo 'export AZURE_DEVOPS_PAT="<your PAT>"' >> ~/.bashrc
```

- Use `~/.zshrc` on macOS (zsh is the default shell since Catalina), `~/.bash_profile` on older macOS versions still using bash, and `~/.bashrc` on most Linux distributions (`~/.zshrc` there too if you run zsh).
- Open a new terminal afterwards, or run `source ~/.zshrc` / `source ~/.bashrc` in the current one.
- The line lives only in your home directory and is never committed to this repo — but note it is stored in plaintext there. If you prefer, keep the PAT in your OS keychain/credential manager and have the startup file export it from there instead.

## Parity between the PowerShell and Bash versions

Yes — functionality is the same: identical interactive menu, identical non-interactive flags (`-RunId`/`-ListRuns`/`-SuiteId`/`-NewParentId`/`-PlanId`/`-OutputPath`/`-Force`/`-WhatIf`), identical REST calls with API version 7.1 (including the test suite parent PATCH with plan auto-detection), identical paging (pages of 1000), identical CSV columns, identical delete-then-verify-404 behavior, and identical PAT-from-environment-only handling. Only cosmetic platform differences remain: the confirmation prompt is a plain `y/N` (the PowerShell `ShouldProcess` prompt for this high-impact action also defaults to "No"), colors follow the terminal/`NO_COLOR`, and the CSV uses LF line endings instead of CRLF.

## Running the tests

The `tests/` directory contains a mock Azure DevOps REST endpoint and a test suite that runs both scripts against it and verifies the exact requests each action sends:

- **`tests/mock_ado_server.py`** — a loopback-only mock (`127.0.0.1`, random port; it never accepts external connections) of the ADO endpoints the tool uses. It logs every request (method, path, query, headers, body) to a JSONL file and emulates run deletion (`GET`/`DELETE /runs/{id}`, results), test plans/suites (including the parent `PATCH`), and a 1000+3 paging scenario for project `bigproj`.
- **`tests/test_ado_tool.py`** — a `unittest` suite. For every action it checks the recorded request sequence, the `api-version=7.1` query parameter, paging (`$top`/`$skip`), the `Authorization: Basic base64(":PAT")` header on every request, the suite-parent PATCH body `{"name": null, "parentSuite": {"id": <id>}}`, the CSV export, and the error paths (unknown run → 404, suite as its own parent, missing PAT, `-WhatIf` sending no DELETE/PATCH).

Both scripts accept the optional environment variable `AZURE_DEVOPS_BASE_URI` to override the API base URL (default `https://dev.azure.com`) — that is how the tests point them at the mock. It has no effect on normal use.

Run from the repository root (needs `python3`; the Bash tests additionally need `bash`, `curl` and `jq`; the PowerShell tests run when `pwsh` is installed and are skipped otherwise):

```bash
python3 -m unittest discover -s tests -v
```

Actions covered for both `Ado-TestRunTool.sh` and `Ado-TestRunTool.ps1`:

| Action | Verified requests |
|---|---|
| List runs (`-l` / `-ListRuns`) | `GET /_apis/test/runs?api-version=7.1&$top=1000&$skip=0`, then `$skip=1000` while pages are full; CSV header and row count; timestamped default file |
| Delete run (`-r 1234 -f` / `-RunId 1234 -Force`) | `GET /runs/1234` → `GET /runs/1234/results?api-version=7.1&$top=1000&$skip=0` → `DELETE /runs/1234` → `GET /runs/1234` (404) → `GET /runs/1234/results` (404) |
| `-WhatIf` / `-w` | only GETs are sent; no `DELETE`/`PATCH` |
| Unknown run (`-r 9999`) | a single GET, error mentions 404, no DELETE |
| Move suite, plan auto-detect (`-s 87 -n 81 -f`) | `GET /_apis/testplan/plans` → `GET .../plans/10/suites/87` (404) → `GET .../plans/20/suites/87` → `PATCH .../plans/20/suites/87` with body `{"name": null, "parentSuite": {"id": 81}}` |
| Move suite with `-P 20` / `-PlanId 20` | `GET` + `PATCH` on `.../plans/20/suites/87` directly (no plans-list call) |
| Suite as its own parent | rejected with an error, no PATCH sent |
| No PAT set | the script aborts with an `AZURE_DEVOPS_PAT` error before any HTTP request is made |

## Design choices

- **PAT via environment variable, not parameter.** Keeps tokens out of shell history, process listings, and CI logs, and makes accidental commits of credentials impossible.
- **Run deletion cascades to outcomes; verification instead of per-result deletes.** The documented REST API (7.x) offers Add/Get/List/Update for test results but **no per-result DELETE**. Deleting the run (`DELETE /_apis/test/runs/{runId}`) removes all linked results and attachments server-side. The script therefore deletes the run and then explicitly re-queries the run and results endpoints to confirm 404, proving nothing is left dangling. A single-outcome delete mode was considered and deliberately skipped for this reason.
- **Confirm before destructive action.** Uses PowerShell's `ShouldProcess` (`-Confirm`/`-WhatIf` supported); the confirmation prompt is data-driven and shows the run and its result count. `-Force` opts out for automation.
- **Basic auth with the PAT.** Azure DevOps expects `Authorization: Basic base64(":PAT")`; the token is base64-encoded in memory only.
- **Paging everywhere.** Run lists and per-run results are fetched in pages of 1000, so large projects work correctly.
- **Clear error handling.** 401 (PAT scope/expiry) and 404 (unknown run) produce specific messages instead of raw HTTP errors.
- **API version pinned to 7.1** for stable, documented behavior (`https://dev.azure.com/{org}/{project}/_apis/test/...`).

## References

- [Test Runs - Delete](https://learn.microsoft.com/en-us/rest/api/azure/devops/test/runs/delete?view=azure-devops-rest-7.1)
- [Test Runs - List](https://learn.microsoft.com/en-us/rest/api/azure/devops/test/runs/list?view=azure-devops-rest-7.1)
- [Results (Add/Get/List/Update, no Delete)](https://learn.microsoft.com/en-us/rest/api/azure/devops/test/results?view=azure-devops-rest-7.1)
- [Test Plans - List](https://learn.microsoft.com/en-us/rest/api/azure/devops/testplan/test-plans/list?view=azure-devops-rest-7.1)
- [Test Suites - Get](https://learn.microsoft.com/en-us/rest/api/azure/devops/testplan/test-suites/get?view=azure-devops-rest-7.1)
- [Test Suites - Update](https://learn.microsoft.com/en-us/rest/api/azure/devops/testplan/test-suites/update?view=azure-devops-rest-7.1)

## Roadmap ideas

- Delete multiple runs in batch (e.g. by date range or pipeline)
- Reset a single test outcome to NotApplicable via the documented Update API
