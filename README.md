# keycloak-saas

Production Keycloak 26.5 identity provider for [b2mash](https://binarymash.io) products.

## Overview

Self-contained Keycloak deployment with custom login theme (React + Tailwind via Keycloakify), branded email templates, and realm configuration. Deployed to AWS ECS Fargate via GitHub Actions.

**Live**: `auth.binarymash.io` | **Staging**: `staging-auth.binarymash.io`

## Local Development

```bash
# 1. Build the login theme
cd theme && pnpm install && pnpm run build-keycloak-theme && cd ..
cp theme/dist_keycloak/keycloak-theme.jar providers/keycloak-theme.jar

# 2. Start the stack
docker compose -f docker/docker-compose.yml up --build

# 3. Access
# Keycloak Admin Console: http://localhost:8180 (admin / admin)
# Mailpit (email inbox):  http://localhost:8025
```

## Project Structure

```
keycloak-saas/
├── theme/          # Keycloakify login theme (React 19, Tailwind v4)
├── themes/b2mash/  # Email templates (FTL)
├── realms/         # Realm JSON configs (one per product)
├── providers/      # Pre-built theme JAR
├── docker/         # Dockerfile + local dev compose
├── scripts/        # Bootstrap and build helpers
└── .github/        # CI/CD workflows
```

## Deployment

Merging to `main` automatically deploys to staging. Production deploys are manual via GitHub Actions workflow dispatch.

See [CLAUDE.md](CLAUDE.md) for full details.
