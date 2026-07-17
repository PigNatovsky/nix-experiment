#!/bin/bash
set -e

# ============================================================================
# Nix Client Setup for Corporate Closed Network
# ============================================================================
# Run this script on any machine in the corporate network that can reach
# the Nexus server. No internet access required.
#
# Usage:
#   bash client-setup.sh http://nexus-server:8081
#
# Prerequisites:
#   - curl, tar, xz installed
#   - sudo access (for /nix directory and /etc/nix/nix.conf)
#   - Network access to the Nexus server
# ============================================================================

NEXUS_URL="${1:?Usage: $0 <nexus-url> (e.g. http://nexus-server:8081)}"
NEXUS_URL="${NEXUS_URL%/}"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

log_info()  { echo -e "${GREEN}[INFO]${NC} $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC} $*"; }
log_error() { echo -e "${RED}[ERROR]${NC} $*"; }

REPO_URL="${NEXUS_URL}/repository"

echo "=========================================="
echo "Nix Client Setup (Corporate Network)"
echo "=========================================="
echo ""
echo "Nexus server: $NEXUS_URL"
echo ""

# ----------------------------------------------------------
# Step 0: Verify Nexus is reachable
# ----------------------------------------------------------
log_info "Verifying Nexus connectivity..."
if ! curl -sf "${REPO_URL}/nixos/nix-cache-info" > /dev/null 2>&1; then
    log_error "Cannot reach Nexus at ${REPO_URL}/nixos/nix-cache-info"
    log_error "Make sure Nexus is running and the 'nixos' repository exists."
    exit 1
fi
log_info "Nexus is reachable."

# ----------------------------------------------------------
# Step 1: Install Nix (if not already installed)
# ----------------------------------------------------------
NIX_VERSION="2.35.1"

if command -v nix > /dev/null 2>&1; then
    log_info "Nix is already installed: $(nix --version)"
else
    log_info "Installing Nix ${NIX_VERSION} from Nexus..."

    # The official install script uses Nix store hash paths in --tarball-url-prefix
    # mode which don't exist on releases.nixos.org. We download the tarball directly.

    SYSTEM="$(uname -s).$(uname -m)"
    case "$SYSTEM" in
        Linux.x86_64)   ARCH="x86_64-linux" ;;
        Linux.i?86)     ARCH="i686-linux" ;;
        Linux.aarch64)  ARCH="aarch64-linux" ;;
        Linux.armv6l)   ARCH="armv6l-linux" ;;
        Linux.armv7l)   ARCH="armv7l-linux" ;;
        Linux.riscv64)  ARCH="riscv64-linux" ;;
        Darwin.x86_64)  ARCH="x86_64-darwin" ;;
        Darwin.arm64|Darwin.aarch64) ARCH="aarch64-darwin" ;;
        *) log_error "Unsupported platform: $SYSTEM"; exit 1 ;;
    esac

    TARBALL_URL="${REPO_URL}/nix-releases/nix/nix-${NIX_VERSION}/nix-${NIX_VERSION}-${ARCH}.tar.xz"
    TMPDIR=$(mktemp -d)
    trap "rm -rf '$TMPDIR'" EXIT

    log_info "Downloading: $TARBALL_URL"
    curl -fL "$TARBALL_URL" -o "${TMPDIR}/nix.tar.xz"

    log_info "Extracting..."
    tar -xJf "${TMPDIR}/nix.tar.xz" -C "$TMPDIR"

    log_info "Running installer..."
    INSTALLER=$(find "$TMPDIR" -name install -type f | head -1)
    if [ -z "$INSTALLER" ]; then
        log_error "Could not find install script in tarball"
        exit 1
    fi
    bash "$INSTALLER" --no-daemon --yes

    rm -rf "$TMPDIR"
    trap - EXIT

    export PATH="$HOME/.nix-profile/bin:$PATH"

    if ! command -v nix > /dev/null 2>&1; then
        log_error "Nix installation failed."
        exit 1
    fi
    log_info "Nix installed: $(nix --version)"
fi

export PATH="$HOME/.nix-profile/bin:$PATH"

# ----------------------------------------------------------
# Step 2: Configure substituter
# ----------------------------------------------------------
log_info "Configuring Nix to use Nexus..."

sudo mkdir -p /etc/nix
sudo tee /etc/nix/nix.conf > /dev/null <<EOF
substituters = ${REPO_URL}/nixos
trusted-public-keys = cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY=
sandbox = false
filter-syscalls = false
EOF

log_info "/etc/nix/nix.conf written"

# ----------------------------------------------------------
# Step 3: Configure nixpkgs channel
# ----------------------------------------------------------
log_info "Setting up nixpkgs channel..."

nix-channel --add "${REPO_URL}/nix-channels/nixpkgs-unstable" nixpkgs

log_info "Updating channel..."
if nix-channel --update 2>&1; then
    log_info "Channel updated."
else
    log_error "Channel update failed. Make sure Nexus has cached channel data."
    exit 1
fi

# ----------------------------------------------------------
# Step 4: Verify
# ----------------------------------------------------------
log_info "Verifying setup..."
echo ""
echo "  nix version:  $(nix --version)"
echo "  channels:     $(nix-channel --list)"
echo "  substituter:  ${REPO_URL}/nixos"
echo ""

log_info "Testing package resolution..."
if nix-shell -p hello --run hello 2>&1; then
    echo ""
    log_info "Nix is fully working through Nexus."
else
    log_warn "Package test failed (may not be cached yet)."
fi

echo ""
echo "=========================================="
echo "Setup Complete"
echo "=========================================="
echo ""
echo "Usage:"
echo "  nix-shell -p nodejs --run 'node --version'"
echo "  nix-shell -p python3 --run 'python3 --version'"
echo "  nix-shell -p git vim curl"
echo ""
echo "All packages fetched from: ${REPO_URL}/nixos"
echo "=========================================="
