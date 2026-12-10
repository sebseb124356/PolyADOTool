# Authentication and Connection Specification

## Purpose
Define how PolyADOTool authenticates against the Azure DevOps REST API, which credentials it requires, how the API base URL and version are determined, and how HTTP errors are surfaced.

## Requirements

### Requirement: PAT from environment only
The tool SHALL read the Personal Access Token exclusively from the environment variable `AZURE_DEVOPS_PAT`, falling back to `AZDO_PAT`. The PAT SHALL never be accepted as a command-line parameter, never stored, logged, written to a file, or committed. The PAT SHALL require the "Test (read & write)" scope; resolving identity names in the run export may additionally require the "Identity (read)" scope.

#### Scenario: Missing PAT aborts before any HTTP request
- **WHEN** neither `AZURE_DEVOPS_PAT` nor `AZDO_PAT` is set
- **THEN** the tool exits with an error naming `AZURE_DEVOPS_PAT` and sends no HTTP request

### Requirement: Basic auth header
Every request SHALL carry the header `Authorization: Basic base64(":PAT")` with `Accept: application/json`, and requests with a body SHALL set `Content-Type: application/json`. The token SHALL be base64-encoded in memory only.

#### Scenario: Authorization header on every request
- **WHEN** any action performs an API call
- **THEN** the request includes `Authorization: Basic <base64 of ":<PAT>">`

### Requirement: API base URL and version
The tool SHALL target `https://dev.azure.com` by default and SHALL allow overriding the base URL via the environment variable `AZURE_DEVOPS_BASE_URI` (used by the test suite to point at a local mock; no effect on normal use). All REST calls SHALL pin `api-version=7.1`.

#### Scenario: Base URI override
- **WHEN** `AZURE_DEVOPS_BASE_URI` is set to a custom URL
- **THEN** all requests go to that base URL instead of `https://dev.azure.com`

### Requirement: Structured HTTP error handling
The tool SHALL translate HTTP failures into specific messages: 404 names the missing run/suite and project, 401 points to PAT validity/scope, 403 points to PAT scope and project permissions, transport failures (no HTTP response) report connectivity/DNS/TLS problems, and other codes include the response body. The Bash version SHALL exit non-zero on fatal errors; the PowerShell version SHALL write errors via `Write-Error`.

#### Scenario: Unknown run reports 404
- **WHEN** a delete is requested for a run ID that does not exist
- **THEN** the error message states the run was not found (404) and no DELETE is sent

#### Scenario: Unauthorized PAT
- **WHEN** the API responds 401
- **THEN** the error message instructs checking the PAT and its "Test (read & write)" scope
