# Proposal: fix-export-csv-warnings

## Why
Running action 2 (export test runs to CSV) with the PowerShell version on PowerShell 7+ prints an obsolete-parameter warning (`Der Parameter „NoTypeInformation“ ist veraltet...`) because `Export-Csv -NoTypeInformation` is obsolete since PowerShell 6. Separately, the identity-resolution warning ("Some startedBy identities could not be resolved...") was reviewed: it only fires when the Identities API call actually fails and the export still succeeds; the `owner` column stays populated and is sufficient, so that behavior is intentionally left unchanged.

## What Changes
- `Ado-TestRunTool.ps1`: pass `-NoTypeInformation` to `Export-Csv` only on PowerShell < 6, so PowerShell 7+ runs without the deprecation warning while Windows PowerShell 5.1 output (no `#TYPE` header) is preserved.
- Spec delta for `test-run-export`: the CSV export SHALL NOT emit obsolete-parameter warnings on PowerShell 7+ and SHALL NOT contain a `#TYPE` header on any supported PowerShell version.
- No change to the Bash version, the CSV columns (including `owner`), the paging, or the identity-resolution warning logic.

## Capabilities
- **Modified Capabilities**:
  - `test-run-export`: add a requirement that the export is warning-free on PowerShell 7+ and header-clean on all versions.

## Impact
- `Ado-TestRunTool.ps1` (Export-TestRuns function only).
- `openspec/specs/test-run-export/spec.md` (delta folded in on archive).
- Tests: existing suite must still pass; the CSV header assertions are unchanged.
