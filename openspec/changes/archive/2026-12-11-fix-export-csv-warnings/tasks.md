# Tasks: fix-export-csv-warnings

- [ ] 1. In `Ado-TestRunTool.ps1` (`Export-TestRuns`), replace the unconditional `-NoTypeInformation` with a conditional parameter applied only when `$PSVersionTable.PSVersion.Major -lt 6`.
- [ ] 2. Run `python3 -m unittest discover -s tests -v` and confirm all tests pass (pwsh tests skip when pwsh is absent).
- [ ] 3. Run `opsx validate --all` and confirm the change and specs are valid.
- [ ] 4. Archive the change (`opsx archive fix-export-csv-warnings --yes`) so the spec delta folds into `openspec/specs/test-run-export/spec.md`, then commit and push to main.
