# StudentHub Infrastructure

Docker Compose, nginx, backups and monitoring for **StudentHub**. This repository
**decides what runs**: it builds (or, later, pulls) the three app images and
starts the whole stack behind one nginx proxy on one origin.

Part of StudentHub, which is four repositories:

| Repository | Role |
| --- | --- |
| [`studenthub-frontend`](https://github.com/mhdhaikalll/studenthub-frontend) | Vue 3 PWA |
| [`studenthub-backend`](https://github.com/mhdhaikalll/studenthub-backend) | NestJS API |
| [`studenthub-chatbot`](https://github.com/mhdhaikalll/studenthub-chatbot) | FastAPI assistant and digest companion |
| **`studenthub-infrastructure`** (this one) | Runs them all |

Clone all four side by side. `compose.yml` builds from the sibling folders and
reads the two app `.env` files from them:

```
StudentHub/
├── backend-v2/                  ← studenthub-backend   (.env lives here)
├── chatbot-services/            ← studenthub-chatbot   (.env lives here)
├── frontend-v3/                 ← studenthub-frontend
└── studenthub-infrastructure/   ← this repo            (.env lives here)
```

---

## Quick start

```bash
cd studenthub-infrastructure
sh scripts/gen-env.sh              # .env with random passwords (refuses to overwrite)
sh scripts/gen-mail-cert.sh        # test certificate so the backend can STARTTLS to Mailpit
cp ../backend-v2/.env.example ../backend-v2/.env
cp ../chatbot-services/.env.example ../chatbot-services/.env
#   set JWT_SECRET to the same value in both; set LLM_API_KEY for the assistant

docker compose up -d --build
docker compose ps
docker compose run --rm backend-seed     # optional demo data, development only
```

| Open | URL |
| --- | --- |
| StudentHub | http://localhost:8080 (`PROXY_PORT`) |
| Mailpit, captured verify and reset emails | http://127.0.0.1:8025 |
| Grafana (`monitoring` profile) | http://127.0.0.1:3001 |
| Prometheus (`monitoring` profile) | http://127.0.0.1:9090 |

Only the proxy is published on all interfaces. Mailpit, Grafana and Prometheus
bind to `127.0.0.1`; reach them on a server through an SSH tunnel.

---

## What runs

```
                 :8080 / tunnel
                       │
                   ┌───┴───┐  edge network
                   │ proxy │  nginx: /  /api/  /socket.io/  /assistant/
                   └───┬───┘
   app network ────────┼──────────────────────────────────────────
     frontend   backend (+ backend-migrate)   chat-api   companion   watch
   data network ───────┼──────────────────────────────────────────
     postgres (platform)      vectors (pgvector)      redis
```

| Service | Image | Notes |
| --- | --- | --- |
| `proxy` | `nginx:1.27-alpine` | the only published port; routing in `nginx/conf.d/studenthub.conf` |
| `frontend` | `studenthub-frontend` | static Vue build |
| `backend-migrate` | `studenthub-backend` | one-shot `prisma migrate deploy`; `backend` starts only after it succeeds |
| `backend` | `studenthub-backend` | API, Socket.IO, BullMQ, metrics on internal port 9464 |
| `backend-seed` | `studenthub-backend-seed` | `seed` profile, demo data, never against real data |
| `chat-api` | `studenthub-chatbot` | assistant API |
| `companion` | `studenthub-chatbot` | digest scheduler, exactly one replica |
| `watch` | `studenthub-chatbot` | `watch` profile, off unless `WATCH_MAX_CONNECTIONS > 0` |
| `chat-ingest` | `studenthub-chatbot` | `ingest` profile, one-shot content index build |
| `postgres` | `postgres:16-alpine` | platform database |
| `vectors` | `pgvector/pgvector:pg16` | assistant database; `chatbot-services/migrations` apply on first start only |
| `redis` | `redis:7-alpine` | password-protected, AOF on, `noeviction` (BullMQ) |
| `mailpit` | `axllent/mailpit` | captures email; default `SMTP_URL` points here |
| `backup` | built from `backup/` | scheduled dumps, see below |
| `prometheus`, `grafana`, `node-exporter`, `cadvisor`, `postgres-exporter`, `redis-exporter` | pinned versions | `monitoring` profile |
| `cloudflared` | `cloudflare/cloudflared` | `tunnel` profile, Raspberry Pi overlay only |

**Networks:** `edge` (proxy), `app` and `data` (both internal, no internet), and
`egress` for services that must call out (mail, web push, the LLM provider,
object storage).

**Volumes:** `pg-data`, `vectors-data`, `redis-data`, `uploads`, `prom-data`,
`grafana-data`, `backup-status`. `docker compose down` keeps them;
`down -v` deletes all data.

---

## Configuration

Three settings files, none committed:

| File | Holds | Made by |
| --- | --- | --- |
| `.env` (here) | `PUBLIC_ORIGIN`, database, vectors, Redis and Grafana passwords, ports, backup schedule, `COMPOSE_PROFILES`, optional `SMTP_URL` / `MAIL_FROM` | `scripts/gen-env.sh` from `.env.example` |
| `../backend-v2/.env` | `JWT_SECRET`, storage, VAPID keys, Swagger and other API settings | copied from its `.env.example` |
| `../chatbot-services/.env` | `JWT_SECRET` (identical), `SESSION_KEY`, LLM settings, budgets | copied from its `.env.example` |

`compose.yml` overrides what must be consistent across the stack (database and
Redis URLs, internal hostnames, ports), so the app `.env` files only need their
own secrets and features.

| Setting | Default | Meaning |
| --- | --- | --- |
| `PUBLIC_ORIGIN` | `http://localhost:8080` | used in email links and CORS |
| `PROXY_PORT` | `8080` | published port of the proxy |
| `COMPOSE_PROFILES` | empty | e.g. `monitoring`, `monitoring,tunnel` |
| `SMTP_URL`, `MAIL_FROM` | Mailpit | set both for real delivery (Gmail App Password, Brevo, Resend, SES) |
| `BACKUP_SCHEDULE` | `0 */6 * * *` | cron expression for the backup job |
| `BACKUP_RETENTION_DAYS` | `7` | older dumps are pruned |
| `IMAGE_TAG` | `local` | tag of the app images (`arm64` for the Pi) |
| `VAPID_PUBLIC_KEY` | empty | baked into the frontend build; must match the backend |

---

## Compose files

| File | Use |
| --- | --- |
| `compose.yml` | the whole stack; builds the app images from the sibling folders |
| `compose.pi.yml` | Raspberry Pi overlay: memory caps for a 4 GB Pi, monitoring behind its profile, optional Cloudflare Tunnel |
| `compose.arm64.yml` | forces every service to `linux/arm64` on an x86 PC, to rehearse the Pi under emulation |

On the Pi, set `COMPOSE_FILE=compose.yml:compose.pi.yml` in `.env` so a plain
`docker compose …` always applies the overlay.

---

## Raspberry Pi

Images are built on a PC for ARM64 and loaded on the Pi; the Pi never builds.

```bash
# PC: build, with the commit recorded in the backend image
export GIT_SHA=$(git -C ../backend-v2 rev-parse HEAD) BUILD_TIME=$(date -u +%Y-%m-%dT%H:%M:%SZ)
IMAGE_TAG=arm64 DOCKER_DEFAULT_PLATFORM=linux/arm64 docker compose build backend frontend chat-api

# PC → Pi: ship
docker save studenthub-backend:arm64 studenthub-frontend:arm64 studenthub-chatbot:arm64 \
  | gzip | ssh <user>@<pi> 'gunzip | docker load'

# Pi: keep the old images for rollback, back up, then start
docker tag studenthub-backend:arm64 studenthub-backend:arm64-prev     # per image, before loading
docker compose exec backup sh /backup/backup.sh
docker compose up -d --no-build
```

`scripts/make-pi-rehearsal-env.sh` writes `.env.pi-rehearsal` to run the Pi
configuration on a PC as a second, separate stack (project `studenthub-pi`).

---

## Backups

The `backup` container runs `backup/backup.sh` on `BACKUP_SCHEDULE`. Each run:

1. dumps the platform database and the vectors database,
2. archives the uploads,
3. verifies the dumps,
4. records the result in the `backup-status` volume (last run, result, failed
   step, size, duration), which the admin **System** page reads,
5. prunes dumps older than `BACKUP_RETENTION_DAYS`.

Dumps go to `BACKUP_DIR` (`./backup/dumps`). Run one by hand with
`docker compose exec backup sh /backup/backup.sh`. Copy dumps off the host:
a backup on the same disk doesn't survive a dead disk.

---

## Monitoring

With `COMPOSE_PROFILES=monitoring`, Prometheus (`monitoring/prometheus.yml`)
scrapes:

| Job | Target |
| --- | --- |
| `node` | node-exporter: host CPU, memory, disk, load |
| `cadvisor` | every container's CPU, memory and restarts |
| `postgres`, `redis` | exporters |
| `backend` | `backend:9464/metrics`: requests, latency, BullMQ queue depth, build info |
| `chat-api` | the assistant's metrics |

Grafana is provisioned with Prometheus as its data source. The admin **System**
page reads the same Prometheus, so it works without opening Grafana. Without the
profile, that page shows probes, backups, build and migrations, and says that
Prometheus isn't reachable for the rest.

---

## Scripts

| Script | What it does |
| --- | --- |
| `scripts/gen-env.sh` | writes `.env` with random passwords; refuses to overwrite |
| `scripts/gen-mail-cert.sh` | self-signed certificate for Mailpit's STARTTLS (test only) |
| `scripts/make-pi-rehearsal-env.sh` | writes `.env.pi-rehearsal` for the Pi rehearsal stack |
| `scripts/copy-uploads-to-r2.js` | copies local uploads to Cloudflare R2 before switching `STORAGE_DRIVER=r2`; dry run unless `--apply` |

---

## Everyday commands

```bash
docker compose ps                         # state and health
docker compose logs -f --tail=100 backend # follow one service
docker compose up -d --build backend      # rebuild and restart one service
docker compose restart prometheus         # reload a mounted config file
docker compose exec proxy nginx -t        # check nginx config before a restart
docker system df                          # disk used by images, volumes, cache
```

---

## Roadmap

- **CI/CD with GitHub Actions:** app repos build ARM64 images on GitHub and push
  them to GHCR; this repo pins them by digest in `versions.env`; a self-hosted
  runner on the Pi pulls, migrates, smoke-checks and rolls back on failure.
- **Production VPS:** TLS on 80/443 with Let's Encrypt, a real SMTP relay, R2
  storage, resource limits and off-host encrypted backups.
- **`chat-migrate`:** apply chatbot SQL migrations on an existing database
  (today they run only on an empty `vectors` volume).
