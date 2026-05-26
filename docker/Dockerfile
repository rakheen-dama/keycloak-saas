# =============================================================================
# Keycloak Production Dockerfile
# =============================================================================
# Produces an optimized Keycloak 26.5 image with:
#   - Custom Keycloakify login theme (JAR provider)
#   - Custom email templates (b2mash theme)
#   - Realm configuration for first-boot import
#   - Health and metrics endpoints enabled
#
# Build context: repository root (not the docker/ directory)
#
# Build:
#   docker build -f docker/Dockerfile -t keycloak-saas:latest .
#
# Runtime environment variables (injected by orchestrator / ECS task definition):
#   KC_DB_URL, KC_DB_USERNAME, KC_DB_PASSWORD, KC_HOSTNAME,
#   KC_PROXY_HEADERS, KC_HTTP_ENABLED, KC_HOSTNAME_STRICT,
#   KC_BOOTSTRAP_ADMIN_USERNAME, KC_BOOTSTRAP_ADMIN_PASSWORD
# =============================================================================

FROM quay.io/keycloak/keycloak:26.5.0

# ---------------------------------------------------------------------------
# Build-time environment defaults
# ---------------------------------------------------------------------------
# These are required by `kc.sh build` to compile the correct database provider
# and enable features that must be baked in at build time.
ENV KC_DB=postgres \
    KC_HEALTH_ENABLED=true \
    KC_METRICS_ENABLED=true

# ---------------------------------------------------------------------------
# Copy custom providers (theme JAR)
# ---------------------------------------------------------------------------
# The Keycloakify theme JAR provides the custom login/registration theme.
# Keycloak discovers providers by scanning /opt/keycloak/providers/ at build.
COPY providers/keycloak-theme.jar /opt/keycloak/providers/keycloak-theme.jar

# ---------------------------------------------------------------------------
# Copy email templates (b2mash theme)
# ---------------------------------------------------------------------------
# Custom FTL email templates for verification, password reset, org invites.
COPY themes/b2mash/ /opt/keycloak/themes/b2mash/

# ---------------------------------------------------------------------------
# Copy realm export for first-boot import
# ---------------------------------------------------------------------------
# The realm JSON files define the realm with:
#   - gateway-bff client (OIDC, confidential)
#   - Protocol mappers (groups, org_role)
#   - Organization support enabled
#   - Default roles and groups (platform-admins)
#
# REALM IMPORT STRATEGY:
#   - The --import-realm flag imports JSON files from /opt/keycloak/data/import/
#     on FIRST BOOT only (when the realm does not yet exist).
#   - Subsequent boots skip import if the realm already exists.
#   - The exported JSON contains local-dev defaults (localhost URLs, mailpit SMTP).
#     Production configuration (redirect URIs, SMTP, etc.) is applied via the
#     bootstrap-realm.sh script or the Keycloak Admin API after initial import.
#   - To update realm config in production:
#       Option A: Use the Keycloak Admin API (preferred for running instances)
#       Option B: Update realm JSON, delete the realm, and redeploy
#                 (destructive -- only for fresh environments)
COPY realms/ /opt/keycloak/data/import/

# ---------------------------------------------------------------------------
# Build optimized Keycloak server
# ---------------------------------------------------------------------------
# `kc.sh build` pre-compiles providers, themes, and server configuration.
# This creates a production-optimized server that starts significantly faster.
# Must run AFTER copying providers and themes so they are included in the build.
RUN /opt/keycloak/bin/kc.sh build

# ---------------------------------------------------------------------------
# Runtime configuration
# ---------------------------------------------------------------------------
EXPOSE 8080

# Health check for container orchestrators (Docker, ECS, Kubernetes).
# Uses TCP socket probe rather than HTTP to avoid dependency on curl.
HEALTHCHECK --interval=30s --timeout=5s --start-period=90s --retries=3 \
  CMD exec 3<>/dev/tcp/localhost/8080 && echo done || exit 1

# Production mode with realm import on first boot
ENTRYPOINT ["/opt/keycloak/bin/kc.sh"]
CMD ["start", "--import-realm"]
