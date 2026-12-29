# SETUP

## basic

> defined to work with traefik

### create `.env` file following:

```env
# GENERAL variables (mostly by default, change as needed)
# ______________________________________________________________________________
NODE_ROLE=manager
NETWORK_MODE=overlay # overlay | bridge

# GENERAL traefik variables (set by default, change as needed)
# ______________________________________________________________________________
LB_SWARM=true
DOMAIN=beszel.home.local # not set in docker-compose, needs to be copied to .env
PROTOCOL=http
PORT=8090
# default-secured@file | public-secured@file | authentik@file
MIDDLEWARE_SECURED=default-secured@file

# GENERAL sources to be used (set by default, change as needed)
# ______________________________________________________________________________
RESOURCES_LIMITS_CPUS=1
RESOURCES_LIMITS_MEMORY=1g
RESOURCES_RESERVATIONS_CPUS=0.001
RESOURCES_RESERVATIONS_MEMORY=32m

# APPLICATION version for easy update
# ______________________________________________________________________________
VERSION=0.22.0
VERSION_AGENT=0.22.0-alpine

# APPLICATION general variable to adjust the apps
# ______________________________________________________________________________
CERT_RESOLVER=certificates
MFA_OTP=true # you need first setup SMTP inside PocketBase

# agent: the public SSH key shown when adding a system in the hub
# (required by the same-system agent in docker-compose.yaml)
KEY=ssh-ed25519 AAAAC3Nza... user@host

# Agent GPU variants
# GPU agents need TWO matching changes: uncomment one `image:` line in the
# compose file AND set HWACCEL to the matching override (see docker-compose-agent.override.yaml):
#   image: ghcr.io/henrygd/beszel/beszel-agent-nvidia / beszel-agent-intel
HWACCEL=none # none|gpu-amd|gpu-nvidia|gpu-intel

# Optional hub settings (add/change as needed)
# CSP=default-src 'self'                    # set a Content-Security-Policy header
# HEARTBEAT_URL=https://hc-ping.com/<uuid>  # dead-man's-switch ping
# HEARTBEAT_INTERVAL=60
# HEARTBEAT_METHOD=POST
# TRUSTED_AUTH_HEADER=Cf-Access-Authenticated-User-Email      # forwarded auth SSO
# TRUSTED_PROXY_IPS=127.0.0.0/8,10.0.1.0/24,fe80::/10,::1/128 # proxy overlay subnet
# OAUTH_DISABLE_POPUP=false
# OAUTH_DEFAULT_USER_ROLE=user # user|readonly for OAuth-created users (0.21.1+)

# If you setup with SSO
MFA_OTP=false
SHARE_ALL_SYSTEMS=true
DISABLE_PASSWORD_AUTH=true
USER_CREATION=true
```

#### example short .env (swarm)

```env
DOMAIN=beszel.home.local
KEY=ssh-ed25519 AAAAC3Nza... user@host
```

#### example short .env (bridge)

```env
NETWORK_MODE=bridge
LB_SWARM=false

DOMAIN=beszel.home.local
KEY=ssh-ed25519 AAAAC3Nza... user@host
```

## Proxmox (PVE)

Beszel 0.22+ monitors **Proxmox VE** guests (VMs/LXCs) via the agent (same
system page as the node metrics).

- **Hub runs on the PVE node (this stack):** add `PROXMOX_TOKEN` (and optionally
  `PROXMOX_URL`/`PROXMOX_INSECURE_TLS`) to the existing `beszel-agent` in
  `docker-compose.yaml` - no extra agent needed.
- **Remote PVE node:** deploy `docker-compose-agent-proxmox.yaml` (WebSocket
  agent: set `HUB_URL`, `TOKEN`, `KEY`, `PROXMOX_TOKEN`, `PROXMOX_URL` in
  `.env.proxmox`).

Create a read-only PVE API token (run on the PVE node; secret is printed once):

```sh
pveum user add beszel@pve --comment "Beszel monitoring"
pveum acl modify / --users beszel@pve --roles PVEAuditor
pveum user token add beszel@pve monitor --privsep 1
pveum acl modify / --tokens 'beszel@pve!monitor' --roles PVEAuditor
# token -> PROXMOX_TOKEN=beszel@pve!monitor=<SECRET>
```

PBS read-only audit token (run on the PBS node; secret is printed once):

```sh
proxmox-backup-manager user create beszel@pbs --comment "Read-only monitoring"
proxmox-backup-manager user generate-token beszel@pbs monitor
proxmox-backup-manager acl update / Audit --auth-id 'beszel@pbs'
proxmox-backup-manager acl update / Audit --auth-id 'beszel@pbs!monitor'
```

### `.env.proxmox` (remote agent)

```env
HUB_URL=https://beszel.home.local
KEY=ssh-ed25519 AAAAC3Nza... user@host
TOKEN=<registration token>
PROXMOX_TOKEN=<USER@REALM!TOKENID=SECRET>
PROXMOX_URL=https://<pve-ip>:8006
# PROXMOX_INSECURE_TLS=true # default false in this compose; set true for self-signed PVE cert
```

## FAQ

### Reset SuperUser password

```sh
docker exec -it "$(docker ps -q -f name=^beszel_beszel\\.)" /beszel superuser upsert <MAIL> <PASSWORD>
```

---

## References

- <https://github.com/henrygd/beszel>
- <https://github.com/henrygd/beszel/blob/main/supplemental/docker/same-system/docker-compose.yml>
- <https://beszel.dev/guide/environment-variables>
- <https://beszel.dev/guide/proxmox>
