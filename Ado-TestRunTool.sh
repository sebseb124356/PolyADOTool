#!/usr/bin/env bash
#
# SYNOPSIS
#     Interactive tool to delete an Azure DevOps test run (incl. its linked
#     test results/outcomes) or to list all test runs and save them to a file.
#     Bash port of Ado-TestRunTool.ps1 for macOS and Linux.
#
# DESCRIPTION
#     Running the script without -r/-l starts an interactive menu:
#
#       [1] Delete a test run  - asks for the Run ID, shows the run and its
#           linked results/outcomes, asks for confirmation, deletes the run
#           (which cascades to results/attachments), then verifies both the
#           run and its results are gone (404).
#       [2] List test runs     - fetches all test runs (paged) and saves them
#           as a timestamped CSV in the current directory (or to -O).
#       [3] Update a test suite's parent - asks for the suite ID, resolves the
#           test plan that contains it (unless -P is given), shows the suite
#           and its current parent, asks for the new parent suite ID, asks for
#           confirmation, then PATCHes the suite (Test Suites - Update) and
#           shows the new parent from the API response.
#       [Q] Quit.
#
#     Authentication uses a Personal Access Token (PAT) read from the
#     environment variable AZURE_DEVOPS_PAT (or AZDO_PAT as fallback).
#     The PAT needs the "Test (read & write)" scope.
#
# EXAMPLES
#     export AZURE_DEVOPS_PAT="<your PAT>"
#     ./Ado-TestRunTool.sh -o myorg -p myproject
#
#     # Pre-filled launcher (edit Example-Run.sh once, then just run it)
#     ./Example-Run.sh
#
#     # Non-interactive: delete a run directly
#     ./Ado-TestRunTool.sh -o myorg -p myproject -r 1234
#
#     # Non-interactive: export run list
#     ./Ado-TestRunTool.sh -o myorg -p myproject -l
#
#     # Non-interactive: move test suite 87 under suite 81
#     ./Ado-TestRunTool.sh -o myorg -p myproject -s 87 -n 81 -f
#
# NOTES
#     Requires bash, curl and jq. Based on:
#       - Test Runs - Delete:       DELETE https://dev.azure.com/{org}/{project}/_apis/test/runs/{runId}?api-version=7.1
#       - Test Runs - List:         GET    https://dev.azure.com/{org}/{project}/_apis/test/runs?api-version=7.1
#       - Test Runs - List results: GET    https://dev.azure.com/{org}/{project}/_apis/test/runs/{runId}/results?api-version=7.1
#       - Test Plans - List:        GET    https://dev.azure.com/{org}/{project}/_apis/testplan/plans?api-version=7.1
#       - Test Suites - Get:        GET    https://dev.azure.com/{org}/{project}/_apis/testplan/Plans/{planId}/suites/{suiteId}?api-version=7.1
#       - Test Suites - Update:     PATCH  https://dev.azure.com/{org}/{project}/_apis/testplan/Plans/{planId}/suites/{suiteId}?api-version=7.1
#       - Identities - Read:        GET    https://dev.azure.com/{org}/_apis/identities?id={id}&api-version=7.1
#     Run deletion removes the results server-side; there is no modern
#     per-result delete API, hence the delete-run-then-verify approach.
#     Updating a suite's parent sends {"name": null, "parentSuite": {"id": <newParentId>}}
#     to the Test Suites - Update endpoint; the plan ID in the URL is auto-detected
#     from the suite ID unless -P/--plan-id is given.

set -u

API_VERSION='7.1'

ORGANIZATION=''
PROJECT=''
RUN_ID=''
LIST_RUNS=0
SUITE_ID=''
NEW_PARENT_ID=''
PLAN_ID=''
OUTPUT_PATH=''
FORCE=0
WHATIF=0

usage() {
    cat <<'EOF'
Usage: Ado-TestRunTool.sh -o <organization> -p <project> [options]

Options:
  -o, -Organization, --organization <org>   Azure DevOps organization (required)
  -p, -Project,      --project <project>    Project name (required)
  -r, -RunId,        --run-id <id>          Delete this test run directly (non-interactive)
  -l, -ListRuns,     --list-runs            Export all test runs to CSV (non-interactive)
  -s, -SuiteId,      --suite-id <id>        Update this test suite's parent directly (non-interactive)
  -n, -NewParentId,  --new-parent-id <id>   New parent suite ID for -s (prompted if omitted)
  -P, -PlanId,       --plan-id <id>         Test plan containing the suite (default: auto-detect from suite ID)
  -O, -OutputPath,   --output-path <file>   CSV output file (default: ./testruns-<timestamp>.csv)
  -f, -Force,        --force                Skip the confirmation prompt before deleting
  -w, -WhatIf,       --whatif               Show what would be deleted, without deleting
  -c, -Confirm,      --confirm              Ask for confirmation before deleting (default)
  -h, -Help,         --help                 Show this help

Authentication: PAT is read from the environment variable AZURE_DEVOPS_PAT
(fallback AZDO_PAT), scope "Test (read & write)". Never stored or written.
Resolving startedByUniqueName in the run list uses the Identities API and may
need the additional "Identity (read)" scope; the export still works without it.
AZURE_DEVOPS_BASE_URI overrides the API base URL (default https://dev.azure.com),
e.g. to test against a local mock endpoint.
EOF
}

if [[ -t 1 && -z "${NO_COLOR:-}" ]]; then
    RED=$'\033[0;31m' GREEN=$'\033[0;32m' YELLOW=$'\033[0;33m' RESET=$'\033[0m'
else
    RED='' GREEN='' YELLOW='' RESET=''
fi

cecho() {
    local color="$1"; shift
    printf '%s%s%s\n' "$color" "$*" "$RESET"
}

die() {
    cecho "$RED" "Error: $*" >&2
    exit 1
}

need_value() {
    if [[ $# -lt 2 || -z "$2" ]]; then
        echo "Error: missing value for $1" >&2
        usage >&2
        exit 2
    fi
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        -o|-Organization|-organization|--organization)
            need_value "$1" "${2:-}"; ORGANIZATION="$2"; shift 2 ;;
        --organization=*)
            ORGANIZATION="${1#*=}"; shift ;;
        -p|-Project|-project|--project)
            need_value "$1" "${2:-}"; PROJECT="$2"; shift 2 ;;
        --project=*)
            PROJECT="${1#*=}"; shift ;;
        -r|-RunId|-runid|--run-id)
            need_value "$1" "${2:-}"; RUN_ID="$2"; shift 2 ;;
        --run-id=*)
            RUN_ID="${1#*=}"; shift ;;
        -l|-ListRuns|-listruns|--list-runs)
            LIST_RUNS=1; shift ;;
        -s|-SuiteId|-suiteid|--suite-id)
            need_value "$1" "${2:-}"; SUITE_ID="$2"; shift 2 ;;
        --suite-id=*)
            SUITE_ID="${1#*=}"; shift ;;
        -n|-NewParentId|-newparentid|--new-parent-id)
            need_value "$1" "${2:-}"; NEW_PARENT_ID="$2"; shift 2 ;;
        --new-parent-id=*)
            NEW_PARENT_ID="${1#*=}"; shift ;;
        -P|-PlanId|-planid|--plan-id)
            need_value "$1" "${2:-}"; PLAN_ID="$2"; shift 2 ;;
        --plan-id=*)
            PLAN_ID="${1#*=}"; shift ;;
        -O|-OutputPath|-outputpath|--output-path)
            need_value "$1" "${2:-}"; OUTPUT_PATH="$2"; shift 2 ;;
        --output-path=*)
            OUTPUT_PATH="${1#*=}"; shift ;;
        -f|-Force|-force|--force)
            FORCE=1; shift ;;
        -w|-WhatIf|-whatif|--whatif)
            WHATIF=1; shift ;;
        -c|-Confirm|-confirm|--confirm)
            shift ;;
        -h|-Help|-help|--help)
            usage; exit 0 ;;
        *)
            echo "Error: unknown argument '$1'" >&2
            usage >&2
            exit 2 ;;
    esac
done

if [[ -z "$ORGANIZATION" || -z "$PROJECT" ]]; then
    echo "Error: -o/--organization and -p/--project are required." >&2
    usage >&2
    exit 2
fi

if [[ -n "$RUN_ID" && ! "$RUN_ID" =~ ^[0-9]+$ ]]; then
    die "'$RUN_ID' is not a valid run ID."
fi
if [[ -n "$SUITE_ID" && ! "$SUITE_ID" =~ ^[0-9]+$ ]]; then
    die "'$SUITE_ID' is not a valid suite ID."
fi
if [[ -n "$NEW_PARENT_ID" && ! "$NEW_PARENT_ID" =~ ^[0-9]+$ ]]; then
    die "'$NEW_PARENT_ID' is not a valid suite ID."
fi
if [[ -n "$PLAN_ID" && ! "$PLAN_ID" =~ ^[0-9]+$ ]]; then
    die "'$PLAN_ID' is not a valid plan ID."
fi

for dep in curl jq; do
    command -v "$dep" >/dev/null 2>&1 || die "'$dep' is required but not installed."
done

PAT="${AZURE_DEVOPS_PAT:-${AZDO_PAT:-}}"
if [[ -z "$PAT" ]]; then
    die "No PAT found. Set the environment variable AZURE_DEVOPS_PAT (scope: Test read & write), e.g. export AZURE_DEVOPS_PAT='<token>'."
fi

AUTH_HEADER=$(printf ':%s' "$PAT" | base64 | tr -d '\n')
BASE_URL="${AZURE_DEVOPS_BASE_URI:-https://dev.azure.com}"
BASE_URL="${BASE_URL%/}"
BASE_URI="${BASE_URL}/${ORGANIZATION}/${PROJECT}/_apis/test"
PLAN_URI="${BASE_URL}/${ORGANIZATION}/${PROJECT}/_apis/testplan"

BODY_FILE=$(mktemp)
ERR_FILE=$(mktemp)
trap 'rm -f "$BODY_FILE" "$ERR_FILE"' EXIT

HTTP_CODE=000
CURL_ERROR=''

# http_request <METHOD> <URI> [BODY_FILE]  -> sets HTTP_CODE (000 on transport failure) and BODY_FILE
http_request() {
    local method="$1" uri="$2" body_file="${3:-}" rc=0
    if [[ -n "$body_file" ]]; then
        HTTP_CODE=$(curl -sS --max-time 120 -o "$BODY_FILE" -w '%{http_code}' \
            -X "$method" \
            -H "Authorization: Basic ${AUTH_HEADER}" \
            -H 'Accept: application/json' \
            -H 'Content-Type: application/json' \
            --data-binary "@${body_file}" \
            "$uri" 2>"$ERR_FILE") || rc=1
    else
        HTTP_CODE=$(curl -sS --max-time 120 -o "$BODY_FILE" -w '%{http_code}' \
            -X "$method" \
            -H "Authorization: Basic ${AUTH_HEADER}" \
            -H 'Accept: application/json' \
            "$uri" 2>"$ERR_FILE") || rc=1
    fi
    if [[ $rc -ne 0 ]]; then
        HTTP_CODE=000
        CURL_ERROR=$(tr '\n' ' ' < "$ERR_FILE")
    else
        CURL_ERROR=''
    fi
    return 0
}

is_2xx() {
    [[ "$HTTP_CODE" -ge 200 && "$HTTP_CODE" -lt 300 ]]
}

api_error_message() {
    local context="$1"
    case "$HTTP_CODE" in
        404) echo "${context} not found (404) in ${ORGANIZATION}/${PROJECT}." ;;
        401) echo "Unauthorized (401). Check the PAT and its Test (read & write) scope." ;;
        403) echo "Forbidden (403). The PAT lacks access: check the Test (read & write) scope and your permissions on ${ORGANIZATION}/${PROJECT}." ;;
        000) echo "No HTTP response from Azure DevOps (connectivity/DNS/TLS). ${CURL_ERROR}" ;;
        *)   echo "Azure DevOps returned HTTP ${HTTP_CODE}. $(tr '\n' ' ' < "$BODY_FILE")" ;;
    esac
}

# confirm <verb> <target> -> 0 if the user answers yes
confirm() {
    local verb="$1" target="$2" ans
    read -rp "Are you sure you want to perform this action? ${verb} ${target}. [y/N] " ans || return 1
    case "$ans" in
        [Yy]|[Yy][Ee][Ss]) return 0 ;;
        *) return 1 ;;
    esac
}

trim() {
    local s="$1"
    s="${s#"${s%%[![:space:]]*}"}"
    s="${s%"${s##*[![:space:]]}"}"
    printf '%s' "$s"
}

# ============================================================================
# Action: delete a test run (cascades to its linked results/outcomes)
# ============================================================================
delete_run() {
    local run_id="$1"
    local run_uri="${BASE_URI}/runs/${run_id}"

    # --- 1. Fetch the run ----------------------------------------------------
    http_request GET "${run_uri}?api-version=${API_VERSION}"
    if ! is_2xx; then
        die "$(api_error_message "Run #${run_id}")"
    fi

    local name state url
    name=$(jq -r '.name // ""' "$BODY_FILE")
    state=$(jq -r '.state // ""' "$BODY_FILE")
    url=$(jq -r '.webAccessUrl // ""' "$BODY_FILE")
    echo ""
    echo "Run:   #${run_id} '${name}' (state: ${state})"
    if [[ -n "$url" ]]; then
        echo "URL:   ${url}"
    fi

    # --- 2. Fetch linked results (paged) -------------------------------------
    local skip=0 top=1000 count
    local outcomes_file
    outcomes_file=$(mktemp)
    while true; do
        http_request GET "${run_uri}/results?api-version=${API_VERSION}&\$top=${top}&\$skip=${skip}"
        is_2xx || die "Azure DevOps returned HTTP ${HTTP_CODE} while listing results of run #${run_id}. $(tr '\n' ' ' < "$BODY_FILE")"
        count=$(jq -r '.value | length' "$BODY_FILE")
        if [[ "$count" -gt 0 ]]; then
            jq -r '.value[].outcome // "Unknown"' "$BODY_FILE" >> "$outcomes_file"
        fi
        [[ "$count" -lt "$top" ]] && break
        skip=$((skip + top))
    done

    local total
    total=$(wc -l < "$outcomes_file" | tr -d ' ')
    echo "Linked test results/outcomes: ${total}"
    if [[ "$total" -gt 0 ]]; then
        sort "$outcomes_file" | uniq -c | sort -rn | \
            awk '{ c = $1; $1 = ""; sub(/^ /, ""); printf "  %-20s %s\n", $0, c }'
    fi

    # --- 3. Confirm and delete the run ---------------------------------------
    local target="test run #${run_id} with ${total} linked result(s)"
    if [[ "$WHATIF" -eq 1 ]]; then
        echo "What if: Performing the operation \"Delete\" on target \"${target}\"."
        cecho "$YELLOW" "WhatIf: nothing was deleted."
    elif [[ "$FORCE" -eq 1 ]] || confirm "Deleting" "$target"; then
        http_request DELETE "${run_uri}?api-version=${API_VERSION}"
        if is_2xx; then
            cecho "$GREEN" "Delete request sent."
        else
            rm -f "$outcomes_file"
            die "$(api_error_message "Delete of run #${run_id} failed")"
        fi

        # --- 4. Verify nothing is left dangling ------------------------------
        http_request GET "${run_uri}?api-version=${API_VERSION}"
        if [[ "$HTTP_CODE" -eq 404 ]]; then
            cecho "$GREEN" "Verified: run #${run_id} no longer exists (404)."
        else
            cecho "$YELLOW" "Run still resolvable after delete; it may be marked for deletion and disappear shortly."
        fi
        http_request GET "${run_uri}/results?api-version=${API_VERSION}"
        if [[ "$HTTP_CODE" -eq 404 ]]; then
            cecho "$GREEN" "Verified: no resolvable results remain (404)."
        else
            cecho "$YELLOW" "Results endpoint still resolvable after delete; re-check in a moment."
        fi
    else
        cecho "$YELLOW" "Cancelled. Nothing was deleted."
    fi
    rm -f "$outcomes_file"
}

# ============================================================================
# Action: update a test suite's parent (move it under another suite)
# ============================================================================
update_suite_parent() {
    local suite_id="$1" new_parent_id="$2" plan_id="${3:-}"

    # --- 1. Resolve the plan that contains the suite (unless -P given) --------
    local suite_uri='' name plan_name parent_id parent_name pid
    if [[ -n "$plan_id" ]]; then
        suite_uri="${PLAN_URI}/plans/${plan_id}/suites/${suite_id}"
        http_request GET "${suite_uri}?api-version=${API_VERSION}"
        is_2xx || die "$(api_error_message "Suite #${suite_id}")"
    else
        http_request GET "${PLAN_URI}/plans?api-version=${API_VERSION}"
        is_2xx || die "Azure DevOps returned HTTP ${HTTP_CODE} while listing test plans. $(tr '\n' ' ' < "$BODY_FILE")"
        while read -r pid; do
            [[ -z "$pid" ]] && continue
            http_request GET "${PLAN_URI}/plans/${pid}/suites/${suite_id}?api-version=${API_VERSION}"
            if [[ "$HTTP_CODE" -eq 404 ]]; then
                continue
            fi
            is_2xx || die "$(api_error_message "Suite #${suite_id}")"
            plan_id="$pid"
            suite_uri="${PLAN_URI}/plans/${pid}/suites/${suite_id}"
            break
        done < <(jq -r '(.value // [])[] | .id' "$BODY_FILE")
        if [[ -z "$suite_uri" ]]; then
            die "Suite #${suite_id} not found (404) in any test plan of ${ORGANIZATION}/${PROJECT}. Pass -P/--plan-id to search a specific plan."
        fi
    fi

    name=$(jq -r '.name // ""' "$BODY_FILE")
    plan_name=$(jq -r '.plan.name // ""' "$BODY_FILE")
    if [[ -z "$plan_id" ]]; then
        plan_id=$(jq -r '.plan.id // empty' "$BODY_FILE")
    fi
    parent_id=$(jq -r '.parentSuite.id // "none"' "$BODY_FILE")
    parent_name=$(jq -r '.parentSuite.name // ""' "$BODY_FILE")
    echo ""
    echo "Suite:          #${suite_id} '${name}' (plan #${plan_id} '${plan_name}')"
    if [[ "$parent_id" != "none" ]]; then
        echo "Current parent: #${parent_id} '${parent_name}'"
    else
        echo "Current parent: none (root suite)"
    fi

    # --- 2. Ask for the new parent suite ID (if not passed) -------------------
    if [[ -z "$new_parent_id" ]]; then
        read -rp "Enter the new parent suite ID: " new_parent_id || { echo ""; return 1; }
        new_parent_id=$(trim "$new_parent_id")
    fi
    if ! [[ "$new_parent_id" =~ ^[0-9]+$ ]]; then
        cecho "$RED" "'${new_parent_id}' is not a valid suite ID."
        return 1
    fi
    if [[ "$new_parent_id" -eq "$suite_id" ]]; then
        die "Suite #${suite_id} cannot be its own parent."
    fi

    # --- 3. Confirm and PATCH the suite ---------------------------------------
    local target="test suite #${suite_id} '${name}': parent -> #${new_parent_id}"
    if [[ "$WHATIF" -eq 1 ]]; then
        echo "What if: Performing the operation \"Update parent of\" on target \"${target}\"."
        cecho "$YELLOW" "WhatIf: nothing was changed."
    elif [[ "$FORCE" -eq 1 ]] || confirm "Updating" "$target"; then
        jq -n --argjson id "$new_parent_id" '{name: null, parentSuite: {id: $id}}' > "$BODY_FILE"
        http_request PATCH "${suite_uri}?api-version=${API_VERSION}" "$BODY_FILE"
        if is_2xx; then
            cecho "$GREEN" "Parent updated."
            local new_id new_name
            new_id=$(jq -r '.parentSuite.id // "none"' "$BODY_FILE")
            new_name=$(jq -r '.parentSuite.name // ""' "$BODY_FILE")
            if [[ "$new_id" != "none" ]]; then
                cecho "$GREEN" "Suite #${suite_id} '${name}' now has parent #${new_id} '${new_name}'."
            else
                cecho "$GREEN" "Suite #${suite_id} '${name}' now has no parent (root suite)."
            fi
        else
            die "$(api_error_message "Update of suite #${suite_id} failed")"
        fi
    else
        cecho "$YELLOW" "Cancelled. Nothing was changed."
    fi
}

# ============================================================================
# Action: list all test runs and save them to a CSV file
# ============================================================================
export_runs() {
    local skip=0 top=1000 count
    local runs_file
    runs_file=$(mktemp)
    while true; do
        http_request GET "${BASE_URI}/runs?api-version=${API_VERSION}&includeRunDetails=true&\$top=${top}&\$skip=${skip}"
        is_2xx || die "Azure DevOps returned HTTP ${HTTP_CODE} while listing runs. $(tr '\n' ' ' < "$BODY_FILE")"
        count=$(jq -r '.value | length' "$BODY_FILE")
        if [[ "$count" -gt 0 ]]; then
            jq -c '.value[]' "$BODY_FILE" >> "$runs_file"
        fi
        [[ "$count" -lt "$top" ]] && break
        skip=$((skip + top))
    done

    local total
    total=$(wc -l < "$runs_file" | tr -d ' ')
    echo ""
    echo "Found ${total} test run(s) in ${ORGANIZATION}/${PROJECT}."

    if [[ "$total" -eq 0 ]]; then
        rm -f "$runs_file"
        return 0
    fi

    if [[ -z "$OUTPUT_PATH" ]]; then
        OUTPUT_PATH="$(pwd)/testruns-$(date +%Y%m%d-%H%M%S).csv"
    fi

    # The runs list returns startedBy as a shallow identity (often only an id),
    # so resolve displayName/uniqueName via the Identities API when missing.
    local idmap_file id identity_lookup_failed=0
    idmap_file=$(mktemp)
    : > "$idmap_file"
    while IFS= read -r id; do
        [[ -z "$id" ]] && continue
        http_request GET "${BASE_URL}/${ORGANIZATION}/_apis/identities?id=${id}&api-version=${API_VERSION}"
        if is_2xx; then
            jq -c --arg k "$id" '{key: $k, value: {displayName: (.value[0].displayName // ""), uniqueName: (.value[0].uniqueName // "")}}' "$BODY_FILE" >> "$idmap_file"
        else
            jq -cn --arg k "$id" '{key: $k, value: {displayName: "", uniqueName: ""}}' >> "$idmap_file"
            identity_lookup_failed=1
        fi
    done < <(jq -r '[(.startedBy.id? // empty), (.owner.id? // empty)] | .[] | tostring' "$runs_file" | sort -u)
    if [[ "$identity_lookup_failed" -eq 1 ]]; then
        cecho "$YELLOW" "Warning: some startedBy identities could not be resolved (last HTTP ${HTTP_CODE}); startedBy/startedByUniqueName may be empty. The PAT may need the Identity (read) scope."
    fi
    local idmap_json
    idmap_json=$(jq -s 'map({key: .key, value: .value}) | from_entries' "$idmap_file")

    {
        printf '"id","name","state","outcome","planId","isAutomated","startedDate","completedDate","createdDate","totalTests","passedTests","failedTests","webAccessUrl","startedBy","startedByUniqueName","owner","ownerUniqueName"\n'
        jq -r --argjson idmap "$idmap_json" '
            def v(x): if x == null then "" else (x | tostring) end;
            def b(x): if x == true then "True" elif x == false then "False" else "" end;
            [ v(.id), v(.name), v(.state), v(.outcome), v(.planId), b(.isAutomated),
              v(.startedDate), v(.completedDate), v(.createdDate),
              v(.totalTests), v(.passedTests), v(.failedTests), v(.webAccessUrl),
              v(.startedBy.displayName // $idmap[(.startedBy.id | tostring)].displayName // ""),
              v(.startedBy.uniqueName // $idmap[(.startedBy.id | tostring)].uniqueName // ""),
              v(.owner.displayName // $idmap[(.owner.id | tostring)].displayName // ""),
              v(.owner.uniqueName // $idmap[(.owner.id | tostring)].uniqueName // "") ] | @csv
        ' "$runs_file"
    } > "$OUTPUT_PATH"
    rm -f "$idmap_file"
    cecho "$GREEN" "Saved run list to: ${OUTPUT_PATH}"

    echo ""
    echo "Preview (latest first):"
    jq -rs --argjson idmap "$idmap_json" 'sort_by(.id) | reverse | .[0:10][] | "  #\(.id) \(.name) [\(.state)] - \(.startedBy.displayName // $idmap[(.startedBy.id | tostring)].displayName // "?")"' "$runs_file"
    rm -f "$runs_file"
}

# ============================================================================
# Non-interactive mode
# ============================================================================
if [[ -n "$RUN_ID" && "$RUN_ID" -gt 0 ]]; then
    delete_run "$RUN_ID"
    exit 0
fi
if [[ "$LIST_RUNS" -eq 1 ]]; then
    export_runs
    exit 0
fi
if [[ -n "$SUITE_ID" && "$SUITE_ID" -gt 0 ]]; then
    update_suite_parent "$SUITE_ID" "$NEW_PARENT_ID" "$PLAN_ID"
    exit 0
fi

# ============================================================================
# Interactive menu
# ============================================================================
echo "=========================================="
echo " Azure DevOps Test Run Tool"
echo "   Organization: ${ORGANIZATION}"
echo "   Project:      ${PROJECT}"
echo "=========================================="
while true; do
    echo ""
    echo "  [1] Delete a test run (incl. linked outcomes)"
    echo "  [2] List all test runs and save to file"
    echo "  [3] Update a test suite's parent (move under another suite)"
    echo "  [Q] Quit"
    read -rp "Choose an action: " choice || { echo ""; break; }
    case "$choice" in
        1)
            read -rp "Enter the test run ID to delete: " input || { echo ""; break; }
            input=$(trim "$input")
            if ! [[ "$input" =~ ^[0-9]+$ ]]; then
                cecho "$RED" "'${input}' is not a valid run ID."
                continue
            fi
            delete_run "$input"
            ;;
        2)
            export_runs
            ;;
        3)
            read -rp "Enter the test suite ID: " input || { echo ""; break; }
            input=$(trim "$input")
            if ! [[ "$input" =~ ^[0-9]+$ ]]; then
                cecho "$RED" "'${input}' is not a valid suite ID."
                continue
            fi
            update_suite_parent "$input" "" "$PLAN_ID"
            ;;
        [Qq])
            break
            ;;
        *)
            cecho "$RED" "Invalid choice."
            ;;
    esac
done
echo "Bye."
