# Test Run Export Specification

## Purpose
Define the behavior for listing all test runs in a project and exporting them to a CSV file, including paging, identity resolution, columns, and the console preview.

## Requirements

### Requirement: Page through all runs
The export action SHALL fetch `GET /_apis/test/runs?api-version=7.1&includeRunDetails=true&$top=1000&$skip=...`, continuing with `$skip` incremented by 1000 while a page returns a full 1000 items, so projects with more than 1000 runs are fully exported. `includeRunDetails=true` SHALL be sent so identity fields like `owner` are populated.

#### Scenario: Large project paging
- **WHEN** the project contains more than 1000 runs
- **THEN** requests continue with `$skip=1000`, `$skip=2000`, ... until a page returns fewer than 1000 items

### Requirement: Timestamped default CSV path
If no output path is given, the CSV SHALL be written to the current directory as `testruns-<yyyyMMdd-HHmmss>.csv`; `-OutputPath`/`-O` SHALL override the location.

#### Scenario: Default file name
- **WHEN** the export runs without `-OutputPath`
- **THEN** the saved file is named `testruns-<timestamp>.csv` in the working directory

### Requirement: CSV columns
The CSV SHALL have exactly the header `id,name,state,outcome,planId,isAutomated,startedDate,completedDate,createdDate,totalTests,passedTests,failedTests,webAccessUrl,startedBy,startedByUniqueName,owner,ownerUniqueName` with one row per run. Boolean `isAutomated` SHALL be exported as `True`/`False`; null fields SHALL be empty.

#### Scenario: CSV content
- **WHEN** runs exist in the project
- **THEN** the CSV contains the header row plus one row per run with the columns above, and the console reports the total count and saves the file path

### Requirement: Resolve shallow identities
The runs list returns `startedBy`/`owner` as shallow identities (often only an id). The export SHALL resolve each distinct identity id via `GET /_apis/identities?id={id}&api-version=7.1` and fill `startedBy`/`startedByUniqueName`/`owner`/`ownerUniqueName` from `displayName`/`uniqueName`. If identity lookup fails (e.g. missing "Identity (read)" scope), the export SHALL still succeed, leave those columns empty, and print a warning.

#### Scenario: Identity resolution failure is non-fatal
- **WHEN** the Identities API call fails during export
- **THEN** a warning about the possible missing "Identity (read)" scope is printed and the CSV is still written with empty identity columns

### Requirement: Empty project and preview
If the project has zero runs, the tool SHALL report the count and SHALL NOT create a CSV file. Otherwise it SHALL print a preview of the 10 most recent runs (highest ID first) with ID, name, state, and starter.

#### Scenario: No runs
- **WHEN** the project contains no test runs
- **THEN** the tool prints "Found 0 test run(s)" and exits without writing a file

### Requirement: Warning-free, header-clean CSV on modern PowerShell
The export SHALL NOT emit obsolete-parameter (deprecation) warnings on PowerShell 7 or later, and the CSV SHALL NOT contain a `#TYPE` type-information header line on any supported PowerShell version.

#### Scenario: No deprecation warning on PowerShell 7+
- **WHEN** the export runs under PowerShell 7 or later
- **THEN** no warning about the obsolete `NoTypeInformation` parameter is emitted and the first CSV line is the column header (no `#TYPE` line)
