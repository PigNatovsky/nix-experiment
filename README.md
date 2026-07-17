# Nix-Nexus: Nix Package Manager in Corporate Closed Networks

Nix package manager for machines **without internet access**, using Sonatype Nexus as caching proxy. Nexus server has internet (or pre-populated cache), client machines connect to it over the internal corporate network.

```
                   INTERNET
                      |
         +------------v------------+
         |     Nexus Server :8081  |
         |                         |
         |  /repository/nixos/           -> cache.nixos.org
         |  /repository/nix-releases/    -> releases.nixos.org
         |  /repository/nix-channels/    -> channels.nixos.org
         +------------+------------+
                      |
            corporate network
              |             |
     +--------v---+   +----v-------+
     | Client A   |   | Client B   |
     | (offline)  |   | (offline)  |
     | nix-shell  |   | nix-shell  |
     |  -p nodejs |   |  -p python |
     +------------+   +------------+
```

Nix needs three upstream services. All three are proxied through Nexus raw proxy repositories:

| Nexus Repo | Upstream | Nexus Path | Purpose |
|------------|----------|------------|---------|
| `nixos` | `https://cache.nixos.org/` | `/repository/nixos/` | Pre-compiled packages (nar files) |
| `nix-releases` | `https://releases.nixos.org/` | `/repository/nix-releases/` | Nix installer tarball |
| `nix-channels` | `https://channels.nixos.org/` | `/repository/nix-channels/` | Package metadata (nixpkgs expressions) |

---

## Server Setup

### Quick Start (Docker/Podman)

```bash
cd nix-nexus
podman-compose up -d    # or docker-compose up -d
# Wait ~60s for Nexus to start
bash test-setup.sh      # Verify
```

This starts Nexus on port 8081, runs the provisioner (creates repos, sets password), and starts a demo Fedora client.

### Manual Nexus Configuration

If you already have a Nexus instance, create these three **Raw (Proxy)** repositories.

#### Repository: `nixos`

Proxies the Nix binary cache — all pre-compiled packages.

**Nexus UI**: Repositories > Create repository > raw (proxy)

| Setting | Value |
|---------|-------|
| Name | `nixos` |
| Remote URL | `https://cache.nixos.org/` |
| Blob Store | `default` |
| Strict Content Type Validation | **disabled** |
| Content Max Age | `1440` (minutes) |
| Metadata Max Age | `1440` |
| Negative Cache Enabled | yes |
| Negative Cache TTL | `1440` |

**REST API**:
```bash
curl -u admin:YOURPASSWORD -X POST \
  http://localhost:8081/service/rest/v1/repositories/raw/proxy \
  -H 'Content-Type: application/json' \
  -d '{
    "name": "nixos",
    "online": true,
    "storage": {
      "blobStoreName": "default",
      "strictContentTypeValidation": false
    },
    "proxy": {
      "remoteUrl": "https://cache.nixos.org/",
      "contentMaxAge": 1440,
      "metadataMaxAge": 1440
    },
    "negativeCache": {
      "enabled": true,
      "timeToLive": 1440
    },
    "httpClient": {
      "blocked": false,
      "autoBlock": true
    }
  }'
```

#### Repository: `nix-releases`

Proxies the Nix installer tarballs.

Same settings as `nixos`, except:

| Setting | Value |
|---------|-------|
| Name | `nix-releases` |
| Remote URL | `https://releases.nixos.org/` |

```bash
curl -u admin:YOURPASSWORD -X POST \
  http://localhost:8081/service/rest/v1/repositories/raw/proxy \
  -H 'Content-Type: application/json' \
  -d '{
    "name": "nix-releases",
    "online": true,
    "storage": {
      "blobStoreName": "default",
      "strictContentTypeValidation": false
    },
    "proxy": {
      "remoteUrl": "https://releases.nixos.org/",
      "contentMaxAge": 1440,
      "metadataMaxAge": 1440
    },
    "negativeCache": {
      "enabled": true,
      "timeToLive": 1440
    },
    "httpClient": {
      "blocked": false,
      "autoBlock": true
    }
  }'
```

#### Repository: `nix-channels`

Proxies the nixpkgs channel metadata. Without this, `nix-shell -p <package>` fails with "file 'nixpkgs' was not found".

`channels.nixos.org` returns HTTP redirects to `releases.nixos.org`. Nexus follows these server-side and caches the final content.

Same settings as `nixos`, except:

| Setting | Value |
|---------|-------|
| Name | `nix-channels` |
| Remote URL | `https://channels.nixos.org/` |

```bash
curl -u admin:YOURPASSWORD -X POST \
  http://localhost:8081/service/rest/v1/repositories/raw/proxy \
  -H 'Content-Type: application/json' \
  -d '{
    "name": "nix-channels",
    "online": true,
    "storage": {
      "blobStoreName": "default",
      "strictContentTypeValidation": false
    },
    "proxy": {
      "remoteUrl": "https://channels.nixos.org/",
      "contentMaxAge": 1440,
      "metadataMaxAge": 1440
    },
    "negativeCache": {
      "enabled": true,
      "timeToLive": 1440
    },
    "httpClient": {
      "blocked": false,
      "autoBlock": true
    }
  }'
```

#### Enable Anonymous Access

Clients read packages without authentication:

```bash
curl -u admin:YOURPASSWORD -X PUT \
  http://localhost:8081/service/rest/v1/security/anonymous \
  -H 'Content-Type: application/json' \
  -d '{
    "enabled": true,
    "userId": "anonymous",
    "realmName": "NexusAuthorizingRealm"
  }'
```

#### Verify

```bash
# List repositories
curl -u admin:YOURPASSWORD http://localhost:8081/service/rest/v1/repositories | jq '.[].name'
# "nixos"
# "nix-releases"
# "nix-channels"

# Test binary cache
curl http://localhost:8081/repository/nixos/nix-cache-info
# StoreDir: /nix/store
# WantMassQuery: 1
# Priority: 40

# Test installer
curl -I http://localhost:8081/repository/nix-releases/nix/nix-2.35.1/nix-2.35.1-x86_64-linux.tar.xz
# HTTP/1.1 200 OK

# Test channels
curl -I http://localhost:8081/repository/nix-channels/nixpkgs-unstable
# HTTP/1.1 200 OK
```

---

## Client Setup

Run on any machine in the corporate network. Needs network access to Nexus, **no internet**.

### Automated

Copy `client-setup.sh` to the target machine and run:

```bash
bash client-setup.sh http://nexus-server:8081
```

The script:
1. Verifies Nexus connectivity
2. Downloads Nix tarball from `/repository/nix-releases/`
3. Installs Nix (single-user, `--no-daemon`)
4. Writes `/etc/nix/nix.conf` with substituter pointing to `/repository/nixos`
5. Adds nixpkgs channel via `/repository/nix-channels/nixpkgs-unstable`
6. Runs `nix-channel --update`
7. Verifies with `nix-shell -p hello --run hello`

Prerequisites: `curl`, `tar`, `xz`, `sudo` access, a non-root user.

### Manual

#### 1. Create `/nix` directory

```bash
sudo mkdir -m 0755 /nix
sudo chown $USER /nix
```

#### 2. Download and install Nix

```bash
NEXUS=http://nexus-server:8081
VERSION=2.35.1
ARCH=x86_64-linux   # or aarch64-linux, aarch64-darwin, etc.

curl -fL $NEXUS/repository/nix-releases/nix/nix-$VERSION/nix-$VERSION-$ARCH.tar.xz \
  -o /tmp/nix.tar.xz
mkdir /tmp/nix-unpack
tar -xJf /tmp/nix.tar.xz -C /tmp/nix-unpack
bash /tmp/nix-unpack/nix-$VERSION-$ARCH/install --no-daemon --yes
```

**Do NOT use** the official `install` script from `releases.nixos.org` with `--tarball-url-prefix`. It constructs paths using Nix store hashes (`k6lygsiw1m.../nix-2.35.1-x86_64-linux.tar.xz`) which don't exist on `releases.nixos.org`. Download the tarball directly.

#### 3. Add Nix to PATH

```bash
. ~/.nix-profile/etc/profile.d/nix.sh
# Or start a new login shell
```

#### 4. Configure substituter

```bash
sudo mkdir -p /etc/nix
sudo tee /etc/nix/nix.conf > /dev/null <<EOF
substituters = http://nexus-server:8081/repository/nixos
trusted-public-keys = cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=
sandbox = false
filter-syscalls = false
EOF
```

`trusted-public-keys` is the official NixOS cache signing key. Required because packages are signed by `cache.nixos.org` even when served from Nexus.

#### 5. Configure nixpkgs channel

```bash
nix-channel --add http://nexus-server:8081/repository/nix-channels/nixpkgs-unstable nixpkgs
nix-channel --update
```

On first run, Nexus fetches from `channels.nixos.org` (which redirects to `releases.nixos.org`), follows the redirect, and caches the content. Subsequent clients get it from cache.

#### 6. Verify

```bash
nix --version
nix-channel --list
nix-shell -p hello --run hello
nix-shell -p nodejs --run 'node --version'
```

---

## Request Flow

### Package installation (`nix-shell -p nodejs`)

```
Client                         Nexus (:8081)                    cache.nixos.org
  |                               |                                |
  | GET /repository/nixos/<hash>.narinfo                           |
  |------------------------------>|                                |
  |                               | (cache miss, first request)   |
  |                               | GET /<hash>.narinfo            |
  |                               |------------------------------->|
  |                               |<---------- 200 OK ------------|
  |                               | (caches in blob store)        |
  |<---------- 200 OK -----------|                                |
  |                               |                                |
  | GET /repository/nixos/nar/<hash>.nar.xz  (same flow)          |
  ...

Subsequent requests from any client -> served from Nexus cache, no upstream contact.
```

### Channel update (`nix-channel --update`)

```
Client                         Nexus                          channels.nixos.org
  |                               |                                |
  | GET /repository/nix-channels/nixpkgs-unstable/nixexprs.tar.xz |
  |------------------------------>|                                |
  |                               | GET /nixpkgs-unstable/nixexprs.tar.xz
  |                               |------------------------------->|
  |                               | 302 -> releases.nixos.org/... |
  |                               | (follows redirect server-side)|
  |                               |<---------- 200 OK ------------|
  |<---------- 200 OK -----------|                                |
```

---

## Troubleshooting

### `nix-shell -p <package>`: "file 'nixpkgs' was not found"

nixpkgs channel not configured:
```bash
nix-channel --add http://nexus-server:8081/repository/nix-channels/nixpkgs-unstable nixpkgs
nix-channel --update
```

### `nix-channel --update` fails

Nexus can't reach `channels.nixos.org`. Check from the Nexus host:
```bash
curl -I https://channels.nixos.org/nixpkgs-unstable
```

### Package download fails: "unable to download"

```bash
# Check substituter config
cat /etc/nix/nix.conf

# Test Nexus from client
curl http://nexus-server:8081/repository/nixos/nix-cache-info
```

### 404 for a package

Package not cached yet. Nexus caches on first request. If the server has internet, retry and it will fetch from upstream. If offline, only previously-cached packages work.

### Installer tarball 404

Make sure the path is correct: `/repository/nix-releases/nix/nix-2.35.1/nix-2.35.1-x86_64-linux.tar.xz`. Do NOT use the official install script with `--tarball-url-prefix` (wrong paths).

---

## Files

| File | Purpose |
|------|---------|
| `docker-compose.yml` | Nexus + provisioner + demo client |
| `provision/configure-nexus.py` | Automated Nexus setup (repos, auth, EULA) |
| `client-setup.sh` | Client machine setup script |
| `test-setup.sh` | Test suite (auto-detects podman/docker) |
| `fedora/setup.sh` | Demo client entrypoint |
| `fedora/install-nix.sh` | Modified Nix installer for demo container |

---

## Production Considerations

- Change the admin password from `admin123`
- Use HTTPS between clients and Nexus
- Set up DNS: e.g. `nexus.corp.internal` pointing to the Nexus server
- Monitor Nexus disk usage (binary cache grows with each new package)
- Consider setting `contentMaxAge` / `metadataMaxAge` to `-1` (never expire) if the server won't always have internet
- Back up the Nexus data volume for disaster recovery
