# SETUP

## basic

> designed to work with traefik

### create your `secrets`:

> instead of openssl for passwords you can also use `pwgen -s 50 1`

```sh
openssl rand -base64 18 | docker secret create my_external_secret -
openssl rand -base64 18 > config/secrets/my_file_secret.txt
openssl rand -hex 18 | docker secret create my_external_secret -
openssl rand -hex 18 > config/secrets/my_file_secret.txt
```

### create `.env` file following:

```env
# GENERAL variables (mostly by default, change as needed)
# ______________________________________________________________________________
NODE_ID=
NODE_ROLE=manager
NETWORK_MODE=overlay # overlay | bridge

# GENERAL traefik variables (set by default, change as needed)
# ______________________________________________________________________________
LB_SWARM=true
DOMAIN=<HOST>.home.local # not set in docker-compose, needs to be copied to .env
PROTOCOL=https
PORT=443
# default-secured@file | public-secured@file | authentik@file
# Pocket ID (Traefik OIDC plugin): public-secured@file,pocket-id-oidc@file
# OAuth2 Proxy: oauth2-errors-<INST>@swarm,oauth2-auth-<INST>@swarm,public-secured@file
# use @docker instead of @swarm with plain Compose
# opt in to crowdsec bans: bouncer-crowdsec@file,default-secured@file
MIDDLEWARE_SECURED=default-secured@file

# GENERAL sources to be used (set by default, change as needed)
# ______________________________________________________________________________
RESOURCES_LIMITS_CPUS=1
# 500m | 1g | ...
RESOURCES_LIMITS_MEMORY=1g
RESOURCES_RESERVATIONS_CPUS=0.001
RESOURCES_RESERVATIONS_MEMORY=32m

# APPLICATION version for easy update
# ______________________________________________________________________________
VERSION=latest

# APPLICATION general variable to adjust the apps
# ______________________________________________________________________________
# NOTE: extend additional info here ...
CERT_RESOLVER=certificates
```

#### `docker-compose-example-services.yaml` image versions

> catalogue of ready-to-copy service blocks (caches, databases, admin UIs). Copy
> the blocks you need into your stack and override the pins below in `.env` only
> when you deliberately want a different tag. Kept in sync with the compose
> defaults by `tools/sync_readme_versions.py`.

```env
# DATABASE & CACHE
VERSION_POSTGRESQL=18.6-alpine
VERSION_MARIADB=13.0.2
VERSION_MONGODB=8.3.9
VERSION_VALKEY=9.1.2-alpine
VERSION_RABBITMQ=4.3.6-management-alpine
VERSION_DRAGONFLY=v1.38.1
VERSION_INFLUXDB=2.9.1-alpine
VERSION_INFLUXDB3=3-core
VERSION_INFLUXDB3_EXPLORER=1.9.0

# SEARCH & INDEX
VERSION_OPENSEARCH=3.9.0

# OBJECT STORAGE
VERSION_MINIO=RELEASE.2025-09-07T16-13-09Z-cpuv1
VERSION_RUSTFS=1.0.0

# ADMIN UI
VERSION_ADMINER=6.1.1-standalone
VERSION_PHPMYADMIN=5.2.3-apache
VERSION_MONGO_EXPRESS=1.0.2-20
```

#### example short `.env` (swarm)

```env
DOMAIN=<HOST>.home.local
```

#### example short `.env` (bridge)

```env
NETWORK_MODE=bridge
LB_SWARM=false

DOMAIN=<HOST>.home.local
```

### Optional external storage

The base Compose files use a named `data` volume. For NFS or SMB, deploy with
one matching overlay instead of editing the base file:

```sh
# Swarm, NFS:
docker-swarm-compose -f docker-compose.yaml -f docker-compose.nfs.yaml <STACK>
# Swarm, SMB:
docker-swarm-compose -f docker-compose.yaml -f docker-compose.smb.yaml <STACK>
# Plain Compose, NFS:
docker compose -f docker-compose.yaml -f docker-compose.nfs.yaml up -d
```

Set a unique `DATA_VOLUME_NAME` and the selected backend variables: `NFS_HOST`,
`NFS_PATH` (`NFS_NCON` optional), or `NAS_HOST`, `NAS_PATH`, and
`SMB_CREDENTIALS_FILE` (mode `0600`, absolute path on every eligible Docker
node; replace `.nfs.yaml` with `.smb.yaml` for SMB in plain Compose). The
overlays note the required `nfs-common`/`cifs-utils` packages. For an existing
stack, copy its data to the external share before deploying; the overlay creates
a separate volume. Use only one storage overlay.

### One-shot Swarm jobs

`replicated` keeps the requested number of tasks available. `replicated-job`
uses `replicas` as the total number of successful completions, then stops. Exit
code `0` completes a task; `on-failure` retries non-zero exits. With no
`max_attempts`, retries are unlimited. `x-basic-deploy-job` reuses common
placement/resources and sets the job mode and retry policy:

```yaml
db-setup:
  <<: *basic
  restart: on-failure # plain Compose; deploy.restart_policy is Swarm-only
  deploy:
    <<: *basic-deploy-job
```

`update_config` is omitted: Swarm already defaults to `stop-first`, and job modes
reject update/rollback settings ([Docker deploy spec](https://docs.docker.com/reference/compose-file/deploy/)).
The job command should be idempotent and wait/retry for dependencies; Swarm
doesn't honor `depends_on`. Swarm decides success from the process exit code, so
the command must exit non-zero on failure and zero only when setup is complete.
Updating a job service starts a new job iteration. Plain Compose ignores job mode
and has no completed-job state; use `docker compose run --rm db-setup` for an
explicit run and rerun it manually after failure.

---

## Guides & Insights

### Host requirements for the `opensearch` block

`vm.max_map_count` is **not** a namespaced sysctl, so compose cannot set it for
the container. Apply it on every node that runs the service, otherwise the node
dies on boot with `max virtual memory areas vm.max_map_count [65530] is too low`:

```sh
sysctl -w vm.max_map_count=262144
echo 'vm.max_map_count=262144' | sudo tee /etc/sysctl.d/99-opensearch.conf
```

`bootstrap.memory_lock: "true"` in the block pairs with the
`ulimits.memlock: -1/-1` of `x-basic`, so no extra work is needed for that one.

### OpenSearch ⇄ Elasticsearch swap

The two forks are **not** wire-compatible and there is no reindex path between
them. Keep the volume names apart (`opensearch_data` vs `elasticsearch_data`) so
a rollback cannot silently mount a foreign data dir, and expect the index to be
rebuilt by the application rather than migrated:

```sh
# 1. leave the old volume in place, do NOT delete it -- it is the only copy
docker stack rm <NAME>

# 2. the app re-ingests on the next start; check the index afterwards
docker exec -it "$(docker ps -q -f name=^<NAME>_opensearch)" \
  curl -s 'http://127.0.0.1:9200/_cat/indices?v'
```

Within OpenSearch itself, `2.x` → `3.x` drops `_type` and rewrites part of the
internal mapping, so a `2.x` data dir is not carried forward either.

### MongoDB credential rotation

The `mongodb` block reads `MONGO_INITDB_ROOT_PASSWORD_FILE` **only while
`/data/db` is empty**, i.e. on the very first start of a fresh volume. Rotating
the secret afterwards changes nothing on the running node:

```sh
docker exec -it "$(docker ps -q -f name=^<NAME>_mongodb)" \
  mongosh --authenticationDatabase admin -u root -p
# > db.changeUserPassword("root", passwordPrompt())
```

The same applies to `MONGO_INITDB_ROOT_USERNAME`. A `mongodump`/`mongorestore`
is only needed for a major-version jump; within one major series, a direct
version bump reuses the volume.

### Verify the healthcheck

```sh
docker inspect --format "{{json .State.Health }}" <CONTAINER_NAME> | jq
```

### Access docker in swarm mode

```sh
docker exec -it "$(docker ps -q -f name=^<SERVICE_NAME>\\.)" <COMMAND>
```

### Some more useful commands

```sh
# all non-running containers (exited + created)
docker ps -a -f "status=exited" -f "status=created"
# only stopped/exited containers
docker ps -a -f "status=exited"
# only never-started containers
docker ps -a -f "status=created"

# stop all containers
docker stop $(docker ps -a -q)
# remove all containers
docker rm $(docker ps -a -q)
# remove all stopped/exited containers
docker rm $(docker ps -a -q -f "status=exited")

# for debugs and faster cleanups also
# remove all containers
docker volume rm $(docker volume ls -qf dangling=true)
```

### PostgreSQL Major Version Upgrade Guide

_Example: Upgrading from PostgreSQL 17 to 18_
_NOTE: Naming assumes you started your stack with `docker-swarm-compose <NAME>`_

**1. Create a Backup of the Existing Database**

Run this command while the old container is still running:

```sh
docker exec -it --env-file .env "$(docker ps -q -f name=<NAME>_postgresql)" \
  bash -c \
  'PGPASSWORD=$POSTGRES_PASSWORD pg_dump -U ${POSTGRES_USER:-postgresql} -d ${POSTGRES_DB:-postgresql}' \
  > upgrade_backup.sql

# or

docker exec -it --env-file .env "$(docker ps -q -f name=odoo_postgresql)" \
  bash -c \
  'PGPASSWORD=$(cat /run/secrets/postgres_password_file) pg_dump -U ${POSTGRES_USER:-postgresql} -d ${POSTGRES_DB:-postgresql}' \
  > upgrade_backup.sql
```

- `-Fc`: Uses the custom format for the dump, which is more reliable for large databases.
  - TODO: add `-Fc` to command and below use `pg_restore` instead of `psql`
- The backup is saved to `upgrade_backup.sql` in your current directory.

**2. Stop All `<NAME>` Services**

```sh
docker stack rm <NAME>
```

**3. Spin Up a Temporary PostgreSQL Container**

```sh
source .env && docker run --rm \
  --name pg_upgrade_temp \
  -v <NAME>_postgresql_v18:/var/lib/postgresql/18/data \
  -e PGDATA=/var/lib/postgresql/18/data \
  -e POSTGRES_DB=${POSTGRES_DB:-postgresql} \
  -e POSTGRES_USER=${POSTGRES_USER:-postgresql} \
  # -e PGPASSWORD=$(cat ./config/secrets/postgres_password_file.txt) \
  # -e POSTGRES_PASSWORD=$(cat ./config/secrets/postgres_password_file.txt) \
  --env-file .env \
  postgres:${VERSION_POSTGRESQL:-18.6-alpine}
```

- Runs interactively in the terminal. Open a new terminal and proceed with step 4.
- `--rm`: Automatically removes the container when it exits.
- `-v <NAME>_postgresql_v18`: Persists the upgraded data in the new volume, as referenced in the updated `docker-compose.yaml`.

**4. Restore the Backup into the Temporary Container**

```sh
cat ./upgrade_backup.sql | docker exec -i pg_upgrade_temp \
  bash -c 'psql -U ${POSTGRES_USER:-postgresql} -d ${POSTGRES_DB:-postgresql}'
```

**5. Clean Up and Restart `<NAME>` Services**

Stop the temporary container with:

```sh
Ctrl+C
```

Restart your stack with the updated `docker-compose.yml`:

```sh
docker-swarm-compose <NAME>
```

---

## References

- <https://docs.docker.com/compose/compose-file/compose-file-v3/#configs>
- <https://docs.docker.com/engine/swarm/secrets/>
- <https://docs.docker.com/compose/use-secrets/>
- <https://docs.docker.com/engine/swarm/networking/>
