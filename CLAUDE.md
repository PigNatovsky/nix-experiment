# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Purpose

Nix-Nexus enables Nix package manager on machines without internet access in corporate networks. Nexus serves as caching proxy for all upstream Nix services. Clients connect directly to Nexus — no Nginx or other intermediary.

## Common Commands

```bash
# --- Server (Nexus) ---
podman-compose up -d
podman-compose build --no-cache && podman-compose up -d   # after file changes
podman-compose down -v                                     # full teardown
bash test-setup.sh                                         # verify setup
podman-compose logs nexus-provisioner                      # debug repo creation

# --- Client (any machine) ---
bash client-setup.sh http://nexus-server:8081
nix-shell -p nodejs --run 'node --version'

# --- Demo client (in compose) ---
podman exec -u nixuser fedora-client bash -l -c "nix --version"
```

## Architecture

Nexus exposes three raw proxy repositories directly on port 8081:

- `/repository/nixos/` → `https://cache.nixos.org/` (binary packages)
- `/repository/nix-releases/` → `https://releases.nixos.org/` (Nix installer)
- `/repository/nix-channels/` → `https://channels.nixos.org/` (nixpkgs metadata)

docker-compose.yml runs: nexus, provisioner (one-shot repo setup), fedora-client (demo).

## Key Technical Details

- **Three repos required**: binary cache, installer, AND channels. Without channels, `nix-shell -p <pkg>` fails.
- **Official install script unusable for mirroring**: It uses Nix store hash paths with `--tarball-url-prefix` that don't exist on releases.nixos.org. `client-setup.sh` downloads tarball directly.
- **Login shell**: Use `bash -l` for Nix commands via `podman exec`.
- **Nexus credentials**: admin / admin123
- **Volume name**: `nix-nexus_nexus-data`
