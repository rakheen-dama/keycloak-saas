#!/usr/bin/env bash
# =============================================================================
# bootstrap-realm.sh — Bootstrap Keycloak realm after first-boot import
# =============================================================================
# Configures the Keycloak realm for production use:
#   1. Registers org_role in the user profile schema
#   2. Adds protocol mappers (groups, org_role) to the gateway-bff client
#   3. Creates a platform admin user and assigns to platform-admins group
#   4. Configures SMTP server for transactional email
#   5. Updates gateway-bff client redirect URIs
#
# This script is IDEMPOTENT — safe to re-run. Existing configuration is
# detected and skipped rather than duplicated.
#
# Prerequisites:
#   - Keycloak running with realm imported (from realm JSON in /data/import/)
#   - Admin credentials available via environment variables
#
# Usage:
#   KC_URL=https://auth.example.com \
#   REALM=my-realm \
#   ADMIN_USER=admin \
#   ADMIN_PASSWORD=secret \
#   PLATFORM_ADMIN_EMAIL=admin@example.com \
#   PLATFORM_ADMIN_PASSWORD=changeme \
#   REDIRECT_URIS='["https://app.example.com/*","https://portal.example.com/*"]' \
#   SMTP_HOST=smtp.example.com \
#   SMTP_PORT=587 \
#   SMTP_FROM=noreply@example.com \
#   SMTP_USER=apikey \
#   SMTP_PASSWORD=SG.xxx \
#     bash scripts/bootstrap-realm.sh
# =============================================================================
set -euo pipefail

# ---------------------------------------------------------------------------
# Configuration (all via environment variables, no hardcoded defaults)
# ---------------------------------------------------------------------------
KC_URL="${KC_URL:?KC_URL is required (e.g. https://auth.example.com)}"
REALM="${REALM:?REALM is required (e.g. my-realm)}"
ADMIN_USER="${ADMIN_USER:?ADMIN_USER is required}"
ADMIN_PASSWORD="${ADMIN_PASSWORD:?ADMIN_PASSWORD is required}"
PLATFORM_ADMIN_EMAIL="${PLATFORM_ADMIN_EMAIL:?PLATFORM_ADMIN_EMAIL is required}"
PLATFORM_ADMIN_PASSWORD="${PLATFORM_ADMIN_PASSWORD:?PLATFORM_ADMIN_PASSWORD is required}"

# Optional: redirect URIs for gateway-bff client (JSON array string)
REDIRECT_URIS="${REDIRECT_URIS:-}"

# Optional: SMTP configuration
SMTP_HOST="${SMTP_HOST:-}"
SMTP_PORT="${SMTP_PORT:-587}"
SMTP_FROM="${SMTP_FROM:-}"
SMTP_FROM_DISPLAY="${SMTP_FROM_DISPLAY:-}"
SMTP_USER="${SMTP_USER:-}"
SMTP_PASSWORD="${SMTP_PASSWORD:-}"
SMTP_SSL="${SMTP_SSL:-false}"
SMTP_STARTTLS="${SMTP_STARTTLS:-true}"
SMTP_AUTH="${SMTP_AUTH:-true}"

# Client ID to configure (protocol mappers + redirect URIs)
CLIENT_ID="${CLIENT_ID:-gateway-bff}"

# ---------------------------------------------------------------------------
# Helper: obtain admin access token
# ---------------------------------------------------------------------------
get_token() {
  curl -sf "${KC_URL}/realms/master/protocol/openid-connect/token" \
    -d "grant_type=password&client_id=admin-cli&username=${ADMIN_USER}&password=${ADMIN_PASSWORD}" \
    | jq -r '.access_token'
}

# ---------------------------------------------------------------------------
# Helper: HTTP request with auth
# ---------------------------------------------------------------------------
kc_get() {
  curl -sf -H "Authorization: Bearer ${TOKEN}" "$@"
}

kc_put() {
  curl -sf -X PUT -H "Authorization: Bearer ${TOKEN}" -H "Content-Type: application/json" "$@"
}

kc_post() {
  curl -s -X POST -H "Authorization: Bearer ${TOKEN}" -H "Content-Type: application/json" "$@"
}

echo "=== Keycloak Realm Bootstrap ==="
echo "  URL:   ${KC_URL}"
echo "  Realm: ${REALM}"
echo ""

# ---------------------------------------------------------------------------
# Step 1: Wait for Keycloak to be ready
# ---------------------------------------------------------------------------
echo "[1/6] Waiting for Keycloak..."
MAX_WAIT=120
ELAPSED=0
while [[ $ELAPSED -lt $MAX_WAIT ]]; do
  if curl -sf "${KC_URL}/realms/${REALM}" > /dev/null 2>&1; then
    echo "  Realm '${REALM}' is ready."
    break
  fi
  sleep 3
  ELAPSED=$((ELAPSED + 3))
done
if [[ $ELAPSED -ge $MAX_WAIT ]]; then
  echo "  ERROR: Keycloak not ready after ${MAX_WAIT}s"
  exit 1
fi

TOKEN=$(get_token)

# ---------------------------------------------------------------------------
# Step 2: Register org_role in User Profile
# ---------------------------------------------------------------------------
echo "[2/6] Registering org_role in user profile..."

# Keycloak 26.x uses strict user profile — unregistered attributes are silently
# stripped. We must declare org_role before it can be set on any user.
PROFILE=$(kc_get "${KC_URL}/admin/realms/${REALM}/users/profile")

HAS_ORG_ROLE=$(echo "$PROFILE" | jq '[.attributes[] | select(.name=="org_role")] | length')
if [[ "$HAS_ORG_ROLE" -eq 0 ]]; then
  UPDATED=$(echo "$PROFILE" | jq '.attributes += [{
    "name": "org_role",
    "displayName": "Organization Role",
    "permissions": {"view": ["admin"], "edit": ["admin"]},
    "multivalued": false
  }]')
  HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -X PUT \
    "${KC_URL}/admin/realms/${REALM}/users/profile" \
    -H "Authorization: Bearer ${TOKEN}" \
    -H "Content-Type: application/json" \
    -d "$UPDATED")
  if [[ "$HTTP_CODE" == "200" ]]; then
    echo "  org_role attribute registered."
  else
    echo "  ERROR: failed to register org_role (HTTP ${HTTP_CODE})"
    exit 1
  fi
else
  echo "  org_role attribute already registered."
fi

# ---------------------------------------------------------------------------
# Step 3: Add protocol mappers to gateway-bff client
# ---------------------------------------------------------------------------
echo "[3/6] Configuring protocol mappers on ${CLIENT_ID} client..."

# Refresh token (profile update may have taken time)
TOKEN=$(get_token)

# Find the client's internal UUID
CLIENT_KC_ID=$(kc_get "${KC_URL}/admin/realms/${REALM}/clients?clientId=${CLIENT_ID}" \
  | jq -r '.[0].id // empty')

if [[ -z "$CLIENT_KC_ID" ]]; then
  echo "  ERROR: Could not find client '${CLIENT_ID}'"
  exit 1
fi

MAPPERS_URL="${KC_URL}/admin/realms/${REALM}/clients/${CLIENT_KC_ID}/protocol-mappers/models"

# Fetch existing mappers once
EXISTING_MAPPERS=$(kc_get "$MAPPERS_URL")

# Groups mapper: adds "groups" claim (flat group names) to tokens
HAS_GROUPS=$(echo "$EXISTING_MAPPERS" | jq '[.[] | select(.name=="groups")] | length')
if [[ "$HAS_GROUPS" -eq 0 ]]; then
  HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -X POST \
    "$MAPPERS_URL" \
    -H "Authorization: Bearer ${TOKEN}" \
    -H "Content-Type: application/json" \
    -d '{
      "name": "groups",
      "protocol": "openid-connect",
      "protocolMapper": "oidc-group-membership-mapper",
      "config": {
        "claim.name": "groups",
        "full.path": "false",
        "id.token.claim": "true",
        "access.token.claim": "true",
        "userinfo.token.claim": "true"
      }
    }')
  [[ "$HTTP_CODE" == "201" ]] && echo "  groups mapper created." || echo "  WARN: groups mapper creation returned HTTP ${HTTP_CODE}"
else
  echo "  groups mapper already exists."
fi

# Org-role mapper: maps user attribute "org_role" to JWT claim "org_role".
# Workaround for KC 26.x not including org roles in the built-in organization claim.
HAS_ORG_ROLE_MAPPER=$(echo "$EXISTING_MAPPERS" | jq '[.[] | select(.name=="org-role")] | length')
if [[ "$HAS_ORG_ROLE_MAPPER" -eq 0 ]]; then
  HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -X POST \
    "$MAPPERS_URL" \
    -H "Authorization: Bearer ${TOKEN}" \
    -H "Content-Type: application/json" \
    -d '{
      "name": "org-role",
      "protocol": "openid-connect",
      "protocolMapper": "oidc-usermodel-attribute-mapper",
      "config": {
        "user.attribute": "org_role",
        "claim.name": "org_role",
        "id.token.claim": "true",
        "access.token.claim": "true",
        "userinfo.token.claim": "true",
        "jsonType.label": "String"
      }
    }')
  [[ "$HTTP_CODE" == "201" ]] && echo "  org-role mapper created." || echo "  WARN: org-role mapper creation returned HTTP ${HTTP_CODE}"
else
  echo "  org-role mapper already exists."
fi

# ---------------------------------------------------------------------------
# Step 4: Create platform admin user
# ---------------------------------------------------------------------------
echo "[4/6] Creating platform admin user..."

TOKEN=$(get_token)

# Look up the platform-admins group (created by realm JSON import)
GROUP_ID=$(kc_get "${KC_URL}/admin/realms/${REALM}/groups" \
  | jq -r '.[] | select(.name=="platform-admins") | .id // empty')

if [[ -z "$GROUP_ID" ]]; then
  echo "  ERROR: platform-admins group not found -- check realm JSON"
  exit 1
fi

# Check if user already exists by email
PADMIN_ID=$(kc_get "${KC_URL}/admin/realms/${REALM}/users?email=$(jq -rn --arg e "$PLATFORM_ADMIN_EMAIL" '$e | @uri')&exact=true" \
  | jq -r '.[0].id // empty')

if [[ -z "$PADMIN_ID" ]]; then
  # Create the user. Use -w to capture HTTP code and -D to capture headers for Location.
  RESPONSE=$(curl -s -w "\n%{http_code}" -D - -X POST \
    "${KC_URL}/admin/realms/${REALM}/users" \
    -H "Authorization: Bearer ${TOKEN}" \
    -H "Content-Type: application/json" \
    -d "$(jq -n --arg email "$PLATFORM_ADMIN_EMAIL" '{
      username: $email,
      email: $email,
      firstName: "Platform",
      lastName: "Admin",
      enabled: true,
      emailVerified: true
    }')")
  HTTP_CODE=$(echo "$RESPONSE" | tail -1)
  if [[ "$HTTP_CODE" == "201" ]]; then
    # Extract user ID from Location header
    PADMIN_ID=$(echo "$RESPONSE" | grep -i '^location:' | grep -oE '[a-f0-9-]{36}')
    echo "  Created user: ${PLATFORM_ADMIN_EMAIL}"
  else
    echo "  ERROR: Failed to create platform admin user (HTTP ${HTTP_CODE})"
    exit 1
  fi
else
  echo "  User ${PLATFORM_ADMIN_EMAIL} already exists."
fi

# Set password
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -X PUT \
  "${KC_URL}/admin/realms/${REALM}/users/${PADMIN_ID}/reset-password" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d "{\"type\":\"password\",\"value\":$(jq -n --arg p "$PLATFORM_ADMIN_PASSWORD" '$p'),\"temporary\":false}")
if [[ "$HTTP_CODE" == "204" ]]; then
  echo "  Password set for ${PLATFORM_ADMIN_EMAIL}."
else
  echo "  WARN: Failed to set password (HTTP ${HTTP_CODE})"
fi

# Assign to platform-admins group
HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -X PUT \
  "${KC_URL}/admin/realms/${REALM}/users/${PADMIN_ID}/groups/${GROUP_ID}" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d "{}")
if [[ "$HTTP_CODE" == "204" ]]; then
  echo "  Assigned to platform-admins group."
else
  echo "  WARN: Group assignment returned HTTP ${HTTP_CODE} (may already be a member)"
fi

# ---------------------------------------------------------------------------
# Step 5: Configure SMTP server
# ---------------------------------------------------------------------------
echo "[5/6] Configuring SMTP server..."

if [[ -n "$SMTP_HOST" && -n "$SMTP_FROM" ]]; then
  TOKEN=$(get_token)

  SMTP_CONFIG=$(jq -n \
    --arg host "$SMTP_HOST" \
    --arg port "$SMTP_PORT" \
    --arg from "$SMTP_FROM" \
    --arg fromDisplayName "$SMTP_FROM_DISPLAY" \
    --arg user "$SMTP_USER" \
    --arg password "$SMTP_PASSWORD" \
    --arg ssl "$SMTP_SSL" \
    --arg starttls "$SMTP_STARTTLS" \
    --arg auth "$SMTP_AUTH" \
    '{
      host: $host,
      port: $port,
      from: $from,
      fromDisplayName: $fromDisplayName,
      ssl: $ssl,
      starttls: $starttls,
      auth: $auth,
      user: $user,
      password: $password
    }')

  # Fetch current realm config and update SMTP settings
  REALM_CONFIG=$(kc_get "${KC_URL}/admin/realms/${REALM}")
  UPDATED_REALM=$(echo "$REALM_CONFIG" | jq --argjson smtp "$SMTP_CONFIG" '.smtpServer = $smtp')

  HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -X PUT \
    "${KC_URL}/admin/realms/${REALM}" \
    -H "Authorization: Bearer ${TOKEN}" \
    -H "Content-Type: application/json" \
    -d "$UPDATED_REALM")
  if [[ "$HTTP_CODE" == "204" ]]; then
    echo "  SMTP configured: ${SMTP_HOST}:${SMTP_PORT} (from: ${SMTP_FROM})"
  else
    echo "  ERROR: Failed to configure SMTP (HTTP ${HTTP_CODE})"
  fi
else
  echo "  Skipped (SMTP_HOST or SMTP_FROM not set)."
fi

# ---------------------------------------------------------------------------
# Step 6: Update gateway-bff client redirect URIs
# ---------------------------------------------------------------------------
echo "[6/6] Updating ${CLIENT_ID} client redirect URIs..."

if [[ -n "$REDIRECT_URIS" ]]; then
  TOKEN=$(get_token)

  # Re-fetch client to get current state
  CLIENT_JSON=$(kc_get "${KC_URL}/admin/realms/${REALM}/clients/${CLIENT_KC_ID}")

  # Update redirectUris and webOrigins
  # webOrigins are derived from redirect URIs by stripping the path
  WEB_ORIGINS=$(echo "$REDIRECT_URIS" | jq '[.[] | capture("^(?<origin>https?://[^/]+)") | .origin] | unique')

  UPDATED_CLIENT=$(echo "$CLIENT_JSON" | jq \
    --argjson uris "$REDIRECT_URIS" \
    --argjson origins "$WEB_ORIGINS" \
    '.redirectUris = $uris | .webOrigins = $origins')

  HTTP_CODE=$(curl -s -o /dev/null -w "%{http_code}" -X PUT \
    "${KC_URL}/admin/realms/${REALM}/clients/${CLIENT_KC_ID}" \
    -H "Authorization: Bearer ${TOKEN}" \
    -H "Content-Type: application/json" \
    -d "$UPDATED_CLIENT")
  if [[ "$HTTP_CODE" == "204" ]]; then
    echo "  Redirect URIs updated."
    echo "  Web origins: $(echo "$WEB_ORIGINS" | jq -c '.')"
  else
    echo "  ERROR: Failed to update redirect URIs (HTTP ${HTTP_CODE})"
  fi
else
  echo "  Skipped (REDIRECT_URIS not set)."
fi

echo ""
echo "=== Keycloak Realm Bootstrap Complete ==="
echo ""
echo "  Mappers:        groups, org-role (on ${CLIENT_ID})"
echo "  Platform admin: ${PLATFORM_ADMIN_EMAIL}"
[[ -n "$SMTP_HOST" ]] && echo "  SMTP:           ${SMTP_HOST}:${SMTP_PORT}"
[[ -n "$REDIRECT_URIS" ]] && echo "  Redirect URIs:  configured"
echo ""
