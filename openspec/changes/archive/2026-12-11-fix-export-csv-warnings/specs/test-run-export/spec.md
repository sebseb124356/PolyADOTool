# Spec Delta

## ADDED Requirements

### Requirement: Warning-free, header-clean CSV on modern PowerShell
The export SHALL NOT emit obsolete-parameter (deprecation) warnings on PowerShell 7 or later, and the CSV SHALL NOT contain a `#TYPE` type-information header line on any supported PowerShell version.

#### Scenario: No deprecation warning on PowerShell 7+
- **WHEN** the export runs under PowerShell 7 or later
- **THEN** no warning about the obsolete `NoTypeInformation` parameter is emitted and the first CSV line is the column header (no `#TYPE` line)
