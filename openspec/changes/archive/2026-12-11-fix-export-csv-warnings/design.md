# Design: fix-export-csv-warnings

## Context
`Export-TestRuns` in `Ado-TestRunTool.ps1` calls `Export-Csv -Path $OutputPath -NoTypeInformation -Encoding UTF8`. On PowerShell 6+, `-NoTypeInformation` is obsolete (type information is never emitted) and PowerShell prints a deprecation warning. On Windows PowerShell 5.1, `Export-Csv` emits a `#TYPE` header by default and `-NoTypeInformation` suppresses it, so the parameter is still needed there to keep the CSV identical to the Bash version.

The identity-resolution warning (`Some startedBy identities could not be resolved...`) was reviewed and is correct: it fires only when an Identities API call fails, the export still completes, and the `owner` columns are unaffected. Per the request, the `owner` column behavior is left exactly as is.

## Decision
Pass `-NoTypeInformation` conditionally, only on PowerShell < 6:

```powershell
$csvParams = @{ Path = $OutputPath; Encoding = 'UTF8' }
if ($PSVersionTable.PSVersion.Major -lt 6) { $csvParams['NoTypeInformation'] = $true }
$csv | Export-Csv @csvParams
```

This keeps 5.1 output byte-compatible with the Bash version (LF/CRLF aside) and removes the warning on PowerShell 7+.

## Alternatives considered
- Removing `-NoTypeInformation` unconditionally: would reintroduce the `#TYPE` header on PowerShell 5.1, breaking parity with the Bash CSV.
- Suppressing all warnings (`-WarningAction SilentlyContinue`): hides real problems and does not fix the root cause.

## Risks
- None identified; the change is confined to the `Export-Csv` call. The Bash version is untouched.
