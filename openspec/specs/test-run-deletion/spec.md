# Test Run Deletion Specification

## Purpose
Define the behavior for deleting an Azure DevOps test run, including the linked test results/outcomes that are removed server-side, the confirmation step, and the post-delete verification.

## Requirements

### Requirement: Resolve the run before deleting
The delete action SHALL first `GET /_apis/test/runs/{runId}` and display the run's ID, name, state, and web URL, then `GET /_apis/test/runs/{runId}/results` paged in pages of 1000 (`$top=1000&$skip=...`) and display the total linked result count grouped by outcome.

#### Scenario: Run summary before deletion
- **WHEN** a delete is started for an existing run
- **THEN** the output shows the run header and the linked results count grouped by outcome before asking for confirmation

### Requirement: Confirm before deleting
The delete action SHALL ask for confirmation showing "test run #{id} with {n} linked result(s)" unless `-Force` is given; `-WhatIf` SHALL show the action without deleting. On decline, nothing SHALL be deleted.

#### Scenario: User declines confirmation
- **WHEN** the user answers anything other than y/yes at the confirmation prompt
- **THEN** no DELETE request is sent and the output states the action was cancelled

### Requirement: Delete via REST and cascade
The delete action SHALL send `DELETE /_apis/test/runs/{runId}?api-version=7.1`. Deleting the run SHALL remove its linked results and attachments server-side (there is no per-result DELETE in API 7.x, so no separate per-result deletion is attempted).

#### Scenario: Delete request sequence
- **WHEN** deletion is confirmed
- **THEN** the request sequence is `GET /runs/{id}` → `GET /runs/{id}/results?...` → `DELETE /runs/{id}` → verification GETs

### Requirement: Verify deletion with 404
After the DELETE, the tool SHALL re-query `GET /runs/{runId}` and `GET /runs/{runId}/results` and SHALL report success only when both return 404; if either is still resolvable, it SHALL warn that the run may be marked for deletion and disappear shortly.

#### Scenario: Post-delete verification
- **WHEN** the delete request succeeded
- **THEN** both the run and its results endpoint return 404 and the tool prints verification messages; otherwise a warning is printed

### Requirement: Failures abort safely
If the initial GET of the run fails (e.g. 404/401/403), the tool SHALL report the structured error and SHALL NOT send any DELETE. If the DELETE itself fails, the tool SHALL report the error and exit non-zero (Bash) / write an error (PowerShell).

#### Scenario: Delete of unknown run
- **WHEN** the run ID does not exist
- **THEN** only a single GET is sent, the error mentions 404, and no DELETE is sent
