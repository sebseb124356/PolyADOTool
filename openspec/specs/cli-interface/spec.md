# CLI Interface Specification

## Purpose
Define the command-line interface of PolyADOTool: the interactive menu, the non-interactive flags, the pre-filled launchers, and the feature parity between the PowerShell (Windows) and Bash (macOS/Linux) versions.

## Requirements

### Requirement: Interactive menu
The tool SHALL present an interactive menu when run without any action flag, offering exactly these choices: `[1]` delete a test run (incl. linked outcomes), `[2]` list all test runs and save to file, `[3]` update a test suite's parent, `[Q]` quit. An invalid choice SHALL print an error and re-show the menu.

#### Scenario: Menu dispatch
- **WHEN** the user starts the tool with only organization and project and picks `[1]`, `[2]`, or `[3]`
- **THEN** the corresponding action runs (prompting for the run ID or suite ID first) and the menu is shown again afterwards

#### Scenario: Quit and invalid input
- **WHEN** the user enters `Q` or an unrecognized choice
- **THEN** the tool exits cleanly on `Q`, or prints "Invalid choice." and re-shows the menu on unrecognized input

### Requirement: Non-interactive action flags
The tool SHALL support direct non-interactive actions via flags: `-RunId <id>` deletes a run, `-ListRuns` exports the run list, `-SuiteId <id> [-NewParentId <id>] [-PlanId <id>]` re-parents a suite. These flags SHALL bypass the menu entirely.

#### Scenario: Direct action bypasses menu
- **WHEN** the tool is invoked with `-RunId 1234` (or `-r 1234`)
- **THEN** exactly the delete action runs and the tool exits without showing the menu

### Requirement: Flag spelling per platform
The Bash version SHALL accept short (`-r`, `-l`, `-s`, `-n`, `-P`, `-O`, `-f`, `-w`, `-c`, `-h`), long (`--run-id`, `--list-runs`, `--suite-id`, `--new-parent-id`, `--plan-id`, `--output-path`, `--force`, `--whatif`, `--confirm`, `--help`), and `--flag=value` forms; the PowerShell version SHALL use the PowerShell parameter names (`-Organization`, `-Project`, ...).

#### Scenario: Equivalent spellings invoke the same action
- **WHEN** the Bash tool is invoked with `-r 1234` or `--run-id 1234` or `--run-id=1234`
- **THEN** all three forms trigger the same direct delete action

### Requirement: Required connection parameters
The tool SHALL require an organization and a project (`-Organization`/`-o`, `-Project`/`-p`) and SHALL exit with an error and usage text when either is missing. Run, suite, parent, and plan IDs SHALL be validated as positive integers; invalid values SHALL be rejected with an error before any HTTP request is made.

#### Scenario: Missing organization
- **WHEN** the tool is invoked without `-o`/`-Organization`
- **THEN** it prints an error stating both parameters are required, shows usage, and exits with a non-zero code

### Requirement: Confirmation and safety flags
Destructive actions (delete run, re-parent suite) SHALL ask for confirmation by default, showing the target and its linked result count (for runs). `-Force` SHALL skip the confirmation for automation. `-WhatIf` SHALL show what would happen without sending any DELETE or PATCH request. The PowerShell version SHALL implement this via `ShouldProcess` (`-Confirm`/`-WhatIf` support, default answer "No"); the Bash version via a `y/N` prompt and an explicit `-w` flag.

#### Scenario: WhatIf sends no mutation
- **WHEN** the delete action runs with `-WhatIf`/`-w`
- **THEN** only GET requests are sent and the output states that nothing was deleted/changed

### Requirement: Pre-filled launchers
The repository SHALL ship `Example-Run.ps1` and `Example-Run.sh` launchers with editable `Organization`/`Project` variables (default `myorg`/`myproject`) that invoke the main tool with those values and forward all extra arguments. If `AZURE_DEVOPS_PAT` is unset, the launcher SHALL prompt for the PAT with non-echoing input and set it for the current session only; the PAT SHALL never be written to disk by the launcher.

#### Scenario: Launcher forwards arguments
- **WHEN** `Example-Run.sh -r 1234 -f` is run
- **THEN** `Ado-TestRunTool.sh` is executed with the configured organization/project plus `-r 1234 -f`

### Requirement: PowerShell/Bash parity
The PowerShell and Bash versions SHALL have identical functionality: the same menu, the same non-interactive flags, the same REST calls at API version 7.1, the same paging (pages of 1000), the same CSV columns, the same delete-then-verify behavior, and the same PAT-from-environment-only handling. Only cosmetic platform differences are allowed (prompt style, colors/`NO_COLOR`, CSV line endings).

#### Scenario: Same behavior on both platforms
- **WHEN** the same action is run through `Ado-TestRunTool.ps1` and `Ado-TestRunTool.sh` against the same project
- **THEN** both send the same sequence of REST requests and produce equivalent output and CSV
