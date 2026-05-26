# CLAUDE.md — keycloak-saas

Production-deployable Keycloak 26.5 instance for b2mash products.
Serves as the identity provider for Kazi and future products.

## What This Repo Contains

- **Login theme** (Keycloakify): React 19 + Tailwind v4 + TypeScript in `theme/`
- **Email theme**: FTL templates in `themes/b2mash/email/`
- **Realm configuration**: JSON realm exports in `realms/`
- **Production Dockerfile**: Optimized image in `docker/Dockerfile`
- **CI/CD**: GitHub Actions for build, deploy, rollback

This repo does NOT contain infrastructure (VPC, ECS, RDS, ALB). That lives in the aws-infra repo.

## Quick Start (Local Dev)

```bash
# Build the theme JAR first
cd theme && pnpm install && pnpm run build-keycloak-theme && cd ..
cp theme/dist_keycloak/keycloak-theme.jar providers/keycloak-theme.jar

# Start Keycloak + Postgres + Mailpit
docker compose -f docker/docker-compose.yml up --build

# Keycloak admin: http://localhost:8180 (admin/admin)
# Mailpit UI: http://localhost:8025
```

## Theme Development

```bash
cd theme
pnpm install
pnpm dev          # Keycloakify dev server with hot reload
pnpm run build-keycloak-theme   # Build JAR
```

After building, copy the JAR to `providers/` and rebuild the Docker image.

## Realm Configuration

- `realms/b2mash.json` — Base realm config imported on first Keycloak boot
- Production-specific config (redirect URIs, SMTP) is applied via `scripts/bootstrap-realm.sh`
- To add a new product realm, create `realms/<product>.json`

## CI/CD

| Workflow | Trigger | Purpose |
|----------|---------|---------|
| `ci.yml` | PR to main | Build theme + Docker image validation |
| `deploy-staging.yml` | Push to main | Build → ECR → ECS staging |
| `deploy-production.yml` | Manual dispatch | Promote staging → production |
| `rollback.yml` | Manual dispatch | Revert to previous task definition |

## Tech Stack

| Component | Version |
|-----------|---------|
| Keycloak | 26.5.0 |
| Keycloakify | 11.x |
| React | 19.x |
| Tailwind CSS | v4 |
| TypeScript | 5.x |
| Node.js | 22 |

## Deployment

- **Auth domain**: auth.binarymash.io (staging: staging-auth.binarymash.io)
- **Realm**: b2mash
- **AWS region**: af-south-1
- **Compute**: ECS Fargate (managed by aws-infra)
- **Database**: RDS PostgreSQL (managed by aws-infra)
