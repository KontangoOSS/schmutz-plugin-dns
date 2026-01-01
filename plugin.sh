#!/usr/bin/env bash
# =============================================================================
# plugins-dns — Woodpecker CI Plugin
# =============================================================================
# Cloudflare DNS record management. Creates, updates, deletes, and lists
# DNS records. Enforces explicit per-service records (no wildcards).
# =============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/lib/plugin-core.sh"

# ── Plugin metadata ──────────────────────────────────────────────────────
# shellcheck disable=SC2034
PLUGIN_NAME="plugins-dns"
# shellcheck disable=SC2034
PLUGIN_VERSION="1.0.0"

CF_API="https://api.cloudflare.com/client/v4"

# ── Settings schema ──────────────────────────────────────────────────────
settings_schema() {
  require_setting "ACTION"   "The action to perform"
  require_setting "ZONE_ID"  "Cloudflare zone ID"
  require_setting "TOKEN"    "Cloudflare API token"
  optional_setting "RECORD_NAME"   ""
  optional_setting "RECORD_TYPE"   "A"
  optional_setting "RECORD_VALUE"  ""
  optional_setting "RECORD_TTL"    "1"
  optional_setting "PROXIED"       "false"
  optional_setting "RECORD_ID"     ""
  optional_setting "COMMENT"       "Managed by Woodpecker CI"
  optional_setting "SKIP_VERIFY"   "false"
  optional_setting "DEBUG"         "false"
  optional_setting "DRY_RUN"       "false"
}

# ── API helpers ──────────────────────────────────────────────────────────
_cf_api() {
  local method="$1" path="$2"; shift 2
  curl -s -X "$method" \
    -H "Authorization: Bearer ${PLUGIN_TOKEN}" \
    -H "Content-Type: application/json" \
    "$@" \
    "${CF_API}${path}" 2>/dev/null
}

_cf_find_record() {
  local name="$1" type="${2:-${PLUGIN_RECORD_TYPE}}"
  local response
  response=$(_cf_api GET "/zones/${PLUGIN_ZONE_ID}/dns_records?name=${name}&type=${type}")
  echo "$response" | jq -r '.result[0].id // empty'
}

_validate_no_wildcard() {
  local name="$1"
  if [[ "$name" == "*"* ]]; then
    log_fatal "Wildcard DNS records are not allowed (got '${name}'). Use explicit per-service records."
  fi
}

# ── Actions ──────────────────────────────────────────────────────────────

action_health() {
  log_info "Verifying Cloudflare API token..."
  local response
  response=$(_cf_api GET "/user/tokens/verify")
  local status
  status=$(echo "$response" | jq -r '.result.status // "unknown"')

  if [[ "$status" == "active" ]]; then
    log_info "Cloudflare: token active"
    output_var "CF_STATUS" "active"
  else
    log_warn "Cloudflare: token status '${status}'"
    output_var "CF_STATUS" "$status"
  fi

  # Verify zone access
  local zone_response
  zone_response=$(_cf_api GET "/zones/${PLUGIN_ZONE_ID}")
  local zone_name
  zone_name=$(echo "$zone_response" | jq -r '.result.name // "unknown"')
  log_info "Zone: ${zone_name} (${PLUGIN_ZONE_ID})"
  output_var "CF_ZONE_NAME" "$zone_name"
}

action_create() {
  [[ -z "${PLUGIN_RECORD_NAME}" ]] && log_fatal "'record_name' is required"
  [[ -z "${PLUGIN_RECORD_VALUE}" ]] && log_fatal "'record_value' is required"

  _validate_no_wildcard "${PLUGIN_RECORD_NAME}"

  # Get zone name for FQDN
  local zone_response
  zone_response=$(_cf_api GET "/zones/${PLUGIN_ZONE_ID}")
  local zone_name
  zone_name=$(echo "$zone_response" | jq -r '.result.name')

  local fqdn="${PLUGIN_RECORD_NAME}.${zone_name}"

  # Check if record already exists
  local existing_id
  existing_id=$(_cf_find_record "$fqdn")
  if [[ -n "$existing_id" ]]; then
    log_info "Record '${fqdn}' already exists (ID: ${existing_id}) — skipping"
    output_var "DNS_RECORD_ID" "$existing_id"
    output_var "DNS_RECORD_CREATED" "false"
    return 0
  fi

  if [[ "${PLUGIN_DRY_RUN}" == "true" ]]; then
    log_info "[DRY RUN] Would create ${PLUGIN_RECORD_TYPE} record: ${fqdn} → ${PLUGIN_RECORD_VALUE}"
    output_var "DNS_RECORD_CREATED" "dry_run"
    return 0
  fi

  local payload
  payload=$(jq -n \
    --arg type "$PLUGIN_RECORD_TYPE" \
    --arg name "$PLUGIN_RECORD_NAME" \
    --arg content "$PLUGIN_RECORD_VALUE" \
    --argjson ttl "${PLUGIN_RECORD_TTL}" \
    --argjson proxied "$([ "$PLUGIN_PROXIED" == "true" ] && echo true || echo false)" \
    --arg comment "$PLUGIN_COMMENT" \
    '{type: $type, name: $name, content: $content, ttl: $ttl, proxied: $proxied, comment: $comment}')

  log_info "Creating ${PLUGIN_RECORD_TYPE} record: ${fqdn} → ${PLUGIN_RECORD_VALUE}..."
  local response
  response=$(_cf_api POST "/zones/${PLUGIN_ZONE_ID}/dns_records" -d "$payload")

  local success record_id
  success=$(echo "$response" | jq -r '.success')
  record_id=$(echo "$response" | jq -r '.result.id // empty')

  if [[ "$success" != "true" || -z "$record_id" ]]; then
    local errors
    errors=$(echo "$response" | jq -r '.errors[]?.message // "unknown error"')
    log_fatal "Failed to create record: ${errors}"
  fi

  log_info "Created record ${fqdn} (ID: ${record_id})"
  output_var "DNS_RECORD_ID" "$record_id"
  output_var "DNS_RECORD_FQDN" "$fqdn"
  output_var "DNS_RECORD_CREATED" "true"
}

action_update() {
  [[ -z "${PLUGIN_RECORD_VALUE}" ]] && log_fatal "'record_value' is required"

  local record_id="${PLUGIN_RECORD_ID}"

  # Find by name if no ID provided
  if [[ -z "$record_id" && -n "${PLUGIN_RECORD_NAME}" ]]; then
    local zone_response
    zone_response=$(_cf_api GET "/zones/${PLUGIN_ZONE_ID}")
    local zone_name
    zone_name=$(echo "$zone_response" | jq -r '.result.name')
    local fqdn="${PLUGIN_RECORD_NAME}.${zone_name}"
    record_id=$(_cf_find_record "$fqdn")
    [[ -z "$record_id" ]] && log_fatal "Record '${fqdn}' not found"
  fi
  [[ -z "$record_id" ]] && log_fatal "'record_id' or 'record_name' is required"

  if [[ "${PLUGIN_DRY_RUN}" == "true" ]]; then
    log_info "[DRY RUN] Would update record ${record_id} → ${PLUGIN_RECORD_VALUE}"
    return 0
  fi

  local payload
  payload=$(jq -n \
    --arg type "$PLUGIN_RECORD_TYPE" \
    --arg name "${PLUGIN_RECORD_NAME}" \
    --arg content "$PLUGIN_RECORD_VALUE" \
    --argjson ttl "${PLUGIN_RECORD_TTL}" \
    --argjson proxied "$([ "$PLUGIN_PROXIED" == "true" ] && echo true || echo false)" \
    --arg comment "$PLUGIN_COMMENT" \
    '{type: $type, name: $name, content: $content, ttl: $ttl, proxied: $proxied, comment: $comment}')

  local response
  response=$(_cf_api PUT "/zones/${PLUGIN_ZONE_ID}/dns_records/${record_id}" -d "$payload")

  local success
  success=$(echo "$response" | jq -r '.success')
  [[ "$success" != "true" ]] && log_fatal "Failed to update record"

  log_info "Updated record ${record_id}"
  output_var "DNS_RECORD_UPDATED" "true"
}

action_delete() {
  local record_id="${PLUGIN_RECORD_ID}"

  if [[ -z "$record_id" && -n "${PLUGIN_RECORD_NAME}" ]]; then
    local zone_response
    zone_response=$(_cf_api GET "/zones/${PLUGIN_ZONE_ID}")
    local zone_name
    zone_name=$(echo "$zone_response" | jq -r '.result.name')
    local fqdn="${PLUGIN_RECORD_NAME}.${zone_name}"
    record_id=$(_cf_find_record "$fqdn")
    [[ -z "$record_id" ]] && { log_warn "Record '${fqdn}' not found — nothing to delete"; return 0; }
  fi
  [[ -z "$record_id" ]] && log_fatal "'record_id' or 'record_name' is required"

  if [[ "${PLUGIN_DRY_RUN}" == "true" ]]; then
    log_info "[DRY RUN] Would delete record ${record_id}"
    return 0
  fi

  _cf_api DELETE "/zones/${PLUGIN_ZONE_ID}/dns_records/${record_id}" >/dev/null
  log_info "Deleted record ${record_id}"
  output_var "DNS_RECORD_DELETED" "true"
}

action_list() {
  log_info "Listing DNS records for zone ${PLUGIN_ZONE_ID}..."
  local page=1 total=0

  while true; do
    local response
    response=$(_cf_api GET "/zones/${PLUGIN_ZONE_ID}/dns_records?page=${page}&per_page=50")
    local count
    count=$(echo "$response" | jq -r '.result | length')
    [[ "$count" -eq 0 ]] && break

    echo "$response" | jq -r '.result[] | "\(.type)\t\(.name)\t\(.content)\t\(.id)"'
    total=$((total + count))

    local total_pages
    total_pages=$(echo "$response" | jq -r '.result_info.total_pages // 1')
    [[ "$page" -ge "$total_pages" ]] && break
    page=$((page + 1))
  done

  log_info "Found ${total} DNS record(s)"
  output_var "DNS_RECORD_COUNT" "$total"
}

action_get() {
  [[ -z "${PLUGIN_RECORD_NAME}" ]] && log_fatal "'record_name' is required"

  local zone_response
  zone_response=$(_cf_api GET "/zones/${PLUGIN_ZONE_ID}")
  local zone_name
  zone_name=$(echo "$zone_response" | jq -r '.result.name')
  local fqdn="${PLUGIN_RECORD_NAME}.${zone_name}"

  local response
  response=$(_cf_api GET "/zones/${PLUGIN_ZONE_ID}/dns_records?name=${fqdn}&type=${PLUGIN_RECORD_TYPE}")
  local result
  result=$(echo "$response" | jq '.result[0] // empty')

  if [[ -z "$result" || "$result" == "null" ]]; then
    log_info "Record '${fqdn}' not found"
    output_var "DNS_RECORD_EXISTS" "false"
    return 0
  fi

  echo "$result" | jq .
  output_var "DNS_RECORD_EXISTS" "true"
  output_var "DNS_RECORD_ID" "$(echo "$result" | jq -r '.id')"
  output_var "DNS_RECORD_VALUE" "$(echo "$result" | jq -r '.content')"
  output_json "$result"
}

action_ensure() {
  [[ -z "${PLUGIN_RECORD_NAME}" ]] && log_fatal "'record_name' is required"
  [[ -z "${PLUGIN_RECORD_VALUE}" ]] && log_fatal "'record_value' is required"

  _validate_no_wildcard "${PLUGIN_RECORD_NAME}"

  local zone_response
  zone_response=$(_cf_api GET "/zones/${PLUGIN_ZONE_ID}")
  local zone_name
  zone_name=$(echo "$zone_response" | jq -r '.result.name')
  local fqdn="${PLUGIN_RECORD_NAME}.${zone_name}"

  local existing_id
  existing_id=$(_cf_find_record "$fqdn")

  if [[ -z "$existing_id" ]]; then
    log_info "Record '${fqdn}' does not exist — creating"
    action_create
  else
    # Check if value matches
    local response
    response=$(_cf_api GET "/zones/${PLUGIN_ZONE_ID}/dns_records/${existing_id}")
    local current_value
    current_value=$(echo "$response" | jq -r '.result.content // empty')

    if [[ "$current_value" == "${PLUGIN_RECORD_VALUE}" ]]; then
      log_info "Record '${fqdn}' already set to ${PLUGIN_RECORD_VALUE} — no change"
      output_var "DNS_RECORD_ID" "$existing_id"
      output_var "DNS_RECORD_CHANGED" "false"
    else
      log_info "Record '${fqdn}' value differs (${current_value} → ${PLUGIN_RECORD_VALUE}) — updating"
      PLUGIN_RECORD_ID="$existing_id"
      action_update
      output_var "DNS_RECORD_CHANGED" "true"
    fi
  fi
}

# ── Run ──────────────────────────────────────────────────────────────────
plugin_run "$@"
