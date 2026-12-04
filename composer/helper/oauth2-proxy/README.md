# SETUP

## basic

> designed to work with traefik, with support for multiple independent
> instances in one folder.

Each instance is one OIDC client (one app or one group of apps) with its own
client id, client secret and cookie secret. Give it a short `INST` id, e.g.
`o1`, `o2`, and keep that instance's settings in its own `.env` file. All
traefik router, service, middleware, secret-mount and cookie names include
`INST`, so the instances cannot collide.

### create your `secrets`:

Run this once per instance, replacing `o1` with your `INST`:

```sh
INST=o1
printf '%s' '<CLIENT_ID_FROM_POCKET_ID>' > config/secrets/${INST}_oauth2_proxy_client_id.txt
printf '%s' '<CLIENT_SECRET_FROM_POCKET_ID>' > config/secrets/${INST}_oauth2_proxy_client_secret.txt
openssl rand 32 > config/secrets/${INST}_oauth2_proxy_cookie_secret.bin
chmod 0644 config/secrets/${INST}_oauth2_proxy_*
```

The client id and client secret must contain no trailing newline (`printf '%s'`,
not `echo`). The cookie secret must be raw binary, exactly 16, 24 or 32 bytes.

`chmod 0644` is required: the container runs as uid 65532 with
`cap_drop: ["ALL"]`, so a `0600` file owned by another uid is unreadable.

If you prefer to keep the client id as a plain env value, set
`CLIENT_ID_IN_SECRET=false` and put `OAUTH2_PROXY_CLIENT_ID=<id>` in that
instance's `.env`.

### create `.env` files

Create one `.env.<INST>` per instance. The full example below uses `o1`; copy it
to `.env.o2` and change `INST`, `DOMAIN` and the OIDC values for the next one.

```env
# GENERAL variables (mostly by default, change as needed)
# ______________________________________________________________________________
NODE_ROLE=manager
NETWORK_MODE=overlay # overlay | bridge

# INSTANCE identity: unique per instance
# ______________________________________________________________________________
INST=o1
DOMAIN=home.local
# /oauth2/ routes on one-level subdomains of DOMAIN (e.g. app.home.local).
# Use one domain per instance; nested subdomains need a matching HostRegexp rule.
# CLIENT_ID_IN_SECRET=true reads the id from the secret file; false uses
# OAUTH2_PROXY_CLIENT_ID below.
CLIENT_ID_IN_SECRET=true
OAUTH2_PROXY_CLIENT_ID=

# GENERAL traefik variables (set by default, change as needed)
# ______________________________________________________________________________
LB_SWARM=true
PROTOCOL=http
PORT=4180
# the /oauth2/ router serves login pages and must be reachable from the internet
MIDDLEWARE_SECURED=public-secured@file

# GENERAL sources to be used (set by default, change as needed)
# ______________________________________________________________________________
RESOURCES_LIMITS_CPUS=1
RESOURCES_LIMITS_MEMORY=256m
RESOURCES_RESERVATIONS_CPUS=0.001
RESOURCES_RESERVATIONS_MEMORY=32m

# APPLICATION version for easy update
# ______________________________________________________________________________
VERSION=v7.15.6-alpine

# APPLICATION general variable to adjust the apps
# ______________________________________________________________________________
CERT_RESOLVER=certificates

TZ=Europe/Berlin
OAUTH2_PROXY_OIDC_ISSUER_URL=https://auth.home.local
OAUTH2_PROXY_EMAIL_DOMAINS=*
# if the Pocket ID client has PKCE enabled, keep S256 so code_challenge is sent
OAUTH2_PROXY_CODE_CHALLENGE_METHOD=S256
# defaults to .<DOMAIN>, allowing rd= redirects to this instance's subdomains.
# Add comma-separated domains here if this instance protects other domains too.
OAUTH2_PROXY_WHITELIST_DOMAINS=.home.local
# narrow this to the proxy network's subnet in production
OAUTH2_PROXY_TRUSTED_PROXY_IPS=127.0.0.0/8,10.0.0.0/8,172.16.0.0/12,fe80::/10,::1/128
OAUTH2_PROXY_SKIP_PROVIDER_BUTTON=true
```

Optional overrides for the secret file names (defaults are shown):

```env
CLIENT_ID_FILE=config/secrets/${INST}_oauth2_proxy_client_id.txt
CLIENT_SECRET_FILE=config/secrets/${INST}_oauth2_proxy_client_secret.txt
COOKIE_SECRET_FILE=config/secrets/${INST}_oauth2_proxy_cookie_secret.bin
```

`TRAEFIK_PROVIDER` is the provider suffix Traefik uses for this service's
service reference in the errors middleware: `swarm` (default) or `docker` for
plain compose. Set it to `docker` in bridge mode.

#### example short `.env` (swarm, client id from secret)

```env
INST=o1
DOMAIN=home.local
OAUTH2_PROXY_OIDC_ISSUER_URL=https://auth.home.local
```

#### example short `.env` (bridge, plain client id)

```env
NETWORK_MODE=bridge
LB_SWARM=false
TRAEFIK_PROVIDER=docker

INST=o1
DOMAIN=home.local
CLIENT_ID_IN_SECRET=false
OAUTH2_PROXY_CLIENT_ID=<client id from Pocket ID>
OAUTH2_PROXY_OIDC_ISSUER_URL=https://auth.home.local
```

### deploy one instance

`docker-swarm-compose` accepts `--env-file`, so point it at the instance's env
file and use the same id as the stack name:

```sh
cd composer/helper/oauth2-proxy
docker-swarm-compose --env-file .env.o1 o1
docker-swarm-compose --env-file .env.o2 o2
```

The stack name and `INST` do not have to match, but keeping them equal makes
service and secret names easy to recognize. Compose uses `--env-file` for
`${...}` interpolation only; the container's environment comes from the
service's `env_file:`, which defaults to `.env`. Add this line to each instance
env file so the container receives the same values:

```env
ENV_FILE=.env.o1
```

The same applies to plain compose:

```sh
docker compose --env-file .env.o1 -d up
```

---

## Guides & Insights

### Protect an app with an instance

1. In Pocket ID create one OIDC client per instance. Add a callback URL
   `https://<APP_DOMAIN>/oauth2/callback` for each host this instance protects;
   `callbackURLs` is a list, so one client is enough. This callback is separate
   from the post-login `rd` destination, which the whitelist setting allows.
   Note its client id and client secret and put them in that instance's secret
   files above.
2. In each protected app's `.env`, set the middleware names for this instance:

   ```env
   MIDDLEWARE_SECURED=oauth2-errors-o1@swarm,oauth2-auth-o1@swarm,public-secured@file
   ```

   Replace `o1` with the `INST` whose Pocket ID client the app should use. Use
   `default-secured@file` instead when the app is internal-only. The order
   matters: `forwardAuth` returns 401, then `errors` rewrites it to a 302 to
   `/oauth2/sign_in?rd={url}`. Note that `errors` also catches a 401/403
   returned by the app itself.

3. Redeploy the app. Its router stays a plain `Host(...)` catch-all; the
   `Host(`\*.${DOMAIN}`) && PathPrefix(`/oauth2/`)` router of the instance has
   priority 1000 and takes the callback and sign-in paths before the app's
   router sees them. This matches one-level subdomains such as
   `app.home.local`.
4. Users get a `__Host-oauth2-o1` cookie scoped to the app host, so each host is
   a separate login session and each instance has its own cookie. The
   `X-Auth-Request-{User,Email,Groups,Preferred-Username}` headers are passed to
   the app; the app must only trust them when reached through Traefik.

### Multiple instances checklist

- Use a distinct `INST` per instance; it scopes all traefik names, the cookie
  name, the secret mount targets and the default secret filenames.
- Keep `DOMAIN` unique per instance. The built-in rule covers one-level
  subdomains; supporting another domain suffix or nested hosts requires
  customizing that instance's router rule and redirect whitelist.
- Give each instance a distinct Pocket ID client and cookie secret. Sharing a
  cookie secret across clients lets one instance mint cookies for another.
- If an app should use instance `o2`, its `MIDDLEWARE_SECURED` must reference
  `oauth2-auth-o2@swarm` / `oauth2-errors-o2@swarm`.

### plain compose (no swarm)

With `TRAEFIK_PROVIDER=docker` set, replace `@swarm` with `@docker` in the
protected app's middleware names too, then run:

```sh
docker compose --env-file .env.o1 up -d
```

---

## References

- <https://oauth2-proxy.github.io/oauth2-proxy/configuration/overview/>
- <https://oauth2-proxy.github.io/oauth2-proxy/configuration/integrations/traefik/>
- <https://pocket-id.org/docs/guides/proxy-services>
- <https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/forwardauth/>
- <https://doc.traefik.io/traefik/reference/routing-configuration/http/middlewares/errorpages/>
- <https://github.com/oauth2-proxy/oauth2-proxy>
