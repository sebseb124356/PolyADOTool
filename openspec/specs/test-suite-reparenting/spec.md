# Test Suite Reparenting Specification

## Purpose
Define the behavior for moving an Azure DevOps test suite under a different parent suite via the Test Suites - Update endpoint, including plan auto-detection, validation, confirmation, and the PATCH payload.

## Requirements

### Requirement: Resolve the containing plan
Unless `-PlanId`/`-P` is given, the action SHALL list all test plans (`GET /_apis/testplan/plans?api-version=7.1`) and probe each plan's suite (`GET /_apis/testplan/Plans/{planId}/suites/{suiteId}`) until one returns the suite (404 = continue). With `-PlanId`, it SHALL query that plan directly. If the suite is not found in any plan, the tool SHALL report 404 and suggest passing `-PlanId`.

#### Scenario: Plan auto-detection
- **WHEN** no plan ID is given and the suite exists in plan 20 but not plan 10
- **THEN** the request sequence is `GET /plans` → `GET /plans/10/suites/87` (404) → `GET /plans/20/suites/87` → PATCH on plan 20

### Requirement: Show current state
The action SHALL display the suite's ID, name, plan ID and name, and its current parent (or "none (root suite)"). It SHALL prompt for the new parent suite ID when `-NewParentId`/`-n` is omitted.

#### Scenario: Suite details before change
- **WHEN** the suite is resolved
- **THEN** the output shows suite name, plan, and current parent before asking for the new parent

### Requirement: Validate the new parent
The new parent ID SHALL be a positive integer, and SHALL NOT equal the suite's own ID (a suite cannot be its own parent; this SHALL be rejected with an error and no PATCH sent).

#### Scenario: Self-parenting rejected
- **WHEN** the new parent ID equals the suite ID
- **THEN** an error is shown and no PATCH request is sent

### Requirement: Confirm and PATCH
The action SHALL ask for confirmation (skipped with `-Force`, suppressed mutation with `-WhatIf`), then send `PATCH /_apis/testplan/Plans/{planId}/suites/{suiteId}?api-version=7.1` with body `{"name": null, "parentSuite": {"id": <newParentId>}}` and display the new parent from the API response (or that the suite is now a root suite when the response has no parentSuite).

#### Scenario: Successful re-parent
- **WHEN** the PATCH succeeds
- **THEN** the output confirms the parent was updated and shows the new parent ID and name from the response

### Requirement: WhatIf and cancellation
`-WhatIf`/`-w` SHALL print the intended update without sending any PATCH; declining the confirmation SHALL leave the suite unchanged.

#### Scenario: WhatIf sends no PATCH
- **WHEN** the re-parent action runs with `-WhatIf`
- **THEN** only GET requests are sent and the output states nothing was changed
