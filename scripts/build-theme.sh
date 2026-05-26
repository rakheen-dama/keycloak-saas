#!/usr/bin/env bash
# =============================================================================
# build-theme.sh — Build the Keycloakify theme JAR
# =============================================================================
# Installs dependencies, builds the Keycloakify theme, and copies the resulting
# JAR to providers/ so the Dockerfile can pick it up.
#
# Usage:
#   bash scripts/build-theme.sh
#
# Prerequisites:
#   - Node.js and pnpm installed
#   - theme/ directory contains a valid Keycloakify project
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

echo "=== Building Keycloakify Theme ==="

cd "$REPO_ROOT/theme"
pnpm install --frozen-lockfile
pnpm run build-keycloak-theme

mkdir -p "$REPO_ROOT/providers"
cp "$REPO_ROOT/theme/dist_keycloak/keycloak-theme.jar" "$REPO_ROOT/providers/keycloak-theme.jar"

echo "Theme JAR built and copied to providers/keycloak-theme.jar"
