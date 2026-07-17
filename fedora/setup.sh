#!/bin/bash
set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log_info() { echo -e "${GREEN}[INFO]${NC} $*"; }
log_warn() { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }

NEXUS_URL="http://nexus:8081/repository"

echo "=========================================="
echo "Nix & Nexus Closed Network Setup"
echo "=========================================="
echo ""

# Wait for Nexus to be reachable
log_info "Waiting for Nexus to start..."
max_attempts=60
attempt=0
while [ $attempt -lt $max_attempts ]; do
    if curl -s -f http://nexus:8081/service/rest/v1/status > /dev/null 2>&1; then
        log_info "Nexus is reachable!"
        break
    fi
    attempt=$((attempt + 1))
    if [ $attempt -eq $max_attempts ]; then
        log_error "Nexus failed to start after $max_attempts attempts"
        exit 1
    fi
    sleep 2
done

# Wait for repository to be provisioned
log_info "Waiting for Nexus repositories..."
max_attempts=30
attempt=0
while [ $attempt -lt $max_attempts ]; do
    if curl -s -f "${NEXUS_URL}/nixos/nix-cache-info" > /dev/null 2>&1; then
        log_info "Nexus repositories are ready!"
        break
    fi
    attempt=$((attempt + 1))
    if [ $attempt -eq $max_attempts ]; then
        log_warn "Repositories not yet accessible, proceeding anyway..."
    fi
    sleep 2
done

# Check if Nix is already installed
if [ -d /home/nixuser/.nix-profile ]; then
    log_info "Nix is already installed, skipping installation"
else
    log_info "Installing Nix via Nexus mirror..."
    log_info "Installer URL: ${NEXUS_URL}/nix-releases/"

    max_retries=10
    retry=0
    while [ $retry -lt $max_retries ]; do
        if sudo -u nixuser -i bash -c "bash /home/nixuser/install-nix.sh --tarball-url-prefix ${NEXUS_URL}/nix-releases --no-daemon --yes < /dev/null"; then
            log_info "Nix installation successful!"
            break
        fi

        retry=$((retry + 1))
        if [ $retry -eq $max_retries ]; then
            log_error "Nix installation failed after $max_retries attempts"
            exit 1
        fi
        log_warn "Nix installation failed (attempt $retry/$max_retries). Retrying in 15 seconds..."
        sleep 15
    done
fi

# Configure Nix to use Nexus directly as substituter
log_info "Configuring Nix to use Nexus..."
mkdir -p /etc/nix
cat <<EOF > /etc/nix/nix.conf
substituters = ${NEXUS_URL}/nixos
trusted-public-keys = cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=
sandbox = false
filter-syscalls = false
EOF
log_info "Nix configuration written to /etc/nix/nix.conf"

# Set up nixpkgs channel through Nexus
log_info "Configuring nixpkgs channel via Nexus..."
sudo -u nixuser -i bash -c "nix-channel --add ${NEXUS_URL}/nix-channels/nixpkgs-unstable nixpkgs"

log_info "Updating nixpkgs channel (downloading package metadata from Nexus)..."
max_retries=5
retry=0
while [ $retry -lt $max_retries ]; do
    if sudo -u nixuser -i bash -c "nix-channel --update" 2>&1; then
        log_info "nixpkgs channel updated successfully!"
        break
    fi

    retry=$((retry + 1))
    if [ $retry -eq $max_retries ]; then
        log_warn "nixpkgs channel update failed after $max_retries attempts."
        log_warn "Run manually: nix-channel --update"
    else
        log_warn "Channel update failed (attempt $retry/$max_retries). Retrying in 10 seconds..."
        sleep 10
    fi
done

channel_list=$(sudo -u nixuser -i bash -c "nix-channel --list" 2>&1)
if echo "$channel_list" | grep -q "nixpkgs"; then
    log_info "nixpkgs channel configured: $channel_list"
else
    log_warn "nixpkgs channel not found in channel list"
fi

# Set up automatic path configuration for all shell sessions
log_info "Configuring shell profiles..."
cat <<'EOF' > /etc/profile.d/nix.sh
if [ -f /home/nixuser/.nix-profile/etc/profile.d/nix.sh ]; then
  source /home/nixuser/.nix-profile/etc/profile.d/nix.sh
fi
EOF

# Verify Nix installation
log_info "Verifying Nix installation..."
if sudo -u nixuser -i bash -c "nix --version > /dev/null 2>&1"; then
    nix_version=$(sudo -u nixuser -i bash -c "nix --version")
    log_info "Nix installed successfully: $nix_version"
else
    log_error "Nix verification failed"
    exit 1
fi

echo ""
echo "=========================================="
echo -e "${GREEN}Setup Complete!${NC}"
echo "=========================================="
echo ""
echo "All traffic goes directly through Nexus:"
echo "  Installer:  ${NEXUS_URL}/nix-releases/"
echo "  Packages:   ${NEXUS_URL}/nixos/"
echo "  Channels:   ${NEXUS_URL}/nix-channels/"
echo "=========================================="
echo ""

# Keep container running
exec tail -f /dev/null
