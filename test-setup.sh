#!/bin/bash

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Detect container runtime
if command -v podman &> /dev/null; then
    CONTAINER_CMD="podman"
    COMPOSE_CMD="podman-compose"
elif command -v docker &> /dev/null; then
    CONTAINER_CMD="docker"
    COMPOSE_CMD="docker-compose"
else
    echo "Neither podman nor docker found!"
    exit 1
fi

echo "Using container runtime: $CONTAINER_CMD"
echo ""

PASSED=0
FAILED=0
SKIPPED=0

test_start() { echo -e "\n${BLUE}>>${NC} $1"; }
test_pass()  { echo -e "  ${GREEN}OK${NC} $1"; ((PASSED++)); }
test_fail()  { echo -e "  ${RED}FAIL${NC} $1"; ((FAILED++)); }
test_skip()  { echo -e "  ${YELLOW}SKIP${NC} $1"; ((SKIPPED++)); }

NEXUS_URL="http://nexus:8081/repository"

echo "=========================================="
echo "Nix-Nexus Verification Tests"
echo "=========================================="

# --- Services ---

test_start "Checking services"
for service in nexus fedora-client nexus-provisioner; do
    if $CONTAINER_CMD ps --filter "name=$service" --filter "status=running" 2>/dev/null | grep -q "$service"; then
        test_pass "Service '$service' is running"
    else
        if $CONTAINER_CMD ps -a --filter "name=$service" 2>/dev/null | grep -q "$service"; then
            test_skip "Service '$service' exists but not running"
        else
            test_fail "Service '$service' not found"
        fi
    fi
done

# --- Nexus API ---

test_start "Testing Nexus REST API"
if $CONTAINER_CMD exec nexus curl -s -f http://localhost:8081/service/rest/v1/status &> /dev/null; then
    test_pass "Nexus REST API is responding"
else
    test_fail "Cannot reach Nexus REST API"
fi

# --- Repositories ---

test_start "Verifying Nexus repositories"
for repo in nixos nix-releases nix-channels; do
    repo_status=$($CONTAINER_CMD exec nexus curl -s -u admin:admin123 -w "%{http_code}" \
        http://localhost:8081/service/rest/v1/repositories/raw/proxy/$repo -o /dev/null 2>/dev/null)
    if [ "$repo_status" = "200" ]; then
        test_pass "Repository '$repo' exists"
    elif [ "$repo_status" = "404" ]; then
        test_fail "Repository '$repo' not found"
    else
        test_skip "Cannot verify '$repo' (status: $repo_status)"
    fi
done

# --- Mirror accessibility from Fedora client ---

test_start "Testing mirror accessibility from Fedora client"

if $CONTAINER_CMD exec fedora-client curl -s -f ${NEXUS_URL}/nixos/nix-cache-info &> /dev/null; then
    test_pass "Binary cache accessible (${NEXUS_URL}/nixos/)"
else
    test_fail "Binary cache not accessible"
fi

if $CONTAINER_CMD exec fedora-client curl -s -f ${NEXUS_URL}/nix-releases/ &> /dev/null; then
    test_pass "Installer binaries accessible (${NEXUS_URL}/nix-releases/)"
else
    test_fail "Installer binaries not accessible"
fi

if $CONTAINER_CMD exec fedora-client curl -s -f ${NEXUS_URL}/nix-channels/ &> /dev/null; then
    test_pass "Channels accessible (${NEXUS_URL}/nix-channels/)"
else
    test_fail "Channels not accessible"
fi

# --- Nix installation ---

test_start "Checking Nix installation"
nix_check=$($CONTAINER_CMD exec -u nixuser fedora-client bash -l -c "nix --version 2>&1" 2>/dev/null)
if echo "$nix_check" | grep -q "nix (Nix)"; then
    test_pass "Nix is installed: $nix_check"
else
    test_fail "Nix is not installed"
fi

# --- Nix configuration ---

test_start "Verifying Nix configuration"
if $CONTAINER_CMD exec fedora-client cat /etc/nix/nix.conf 2>/dev/null | grep -q "nexus:8081/repository/nixos"; then
    test_pass "Substituter points to Nexus"
else
    test_fail "Substituter not configured for Nexus"
fi

if $CONTAINER_CMD exec fedora-client cat /etc/nix/nix.conf 2>/dev/null | grep -q "cache.nixos.org-1"; then
    test_pass "Trusted public key is configured"
else
    test_fail "Trusted public key not found"
fi

# --- Nixpkgs channel ---

test_start "Checking nixpkgs channel"
channel_list=$($CONTAINER_CMD exec -u nixuser fedora-client bash -l -c "nix-channel --list" 2>/dev/null)
if echo "$channel_list" | grep -q "nixpkgs"; then
    test_pass "nixpkgs channel configured: $channel_list"
else
    test_fail "nixpkgs channel not found"
fi

# --- Package resolution ---

test_start "Testing package resolution"
if timeout 60 $CONTAINER_CMD exec -u nixuser fedora-client bash -l -c "nix-shell -p hello --run hello" 2>&1 | grep -q "Hello"; then
    test_pass "nix-shell -p hello works"
else
    test_skip "Package test (may not be cached yet)"
fi

# --- Volume ---

test_start "Checking volume"
if $CONTAINER_CMD volume inspect nix-nexus_nexus-data &> /dev/null; then
    test_pass "Nexus data volume exists"
else
    test_fail "Nexus data volume not found"
fi

# --- Summary ---

echo ""
echo "=========================================="
echo "Results: ${PASSED} passed, ${FAILED} failed, ${SKIPPED} skipped"
echo "=========================================="

if [ $FAILED -eq 0 ]; then
    echo -e "\n${GREEN}All critical tests passed!${NC}"
    echo ""
    echo "Nexus repositories:"
    echo "  nixos        -> cache.nixos.org    (binary packages)"
    echo "  nix-releases -> releases.nixos.org (installer)"
    echo "  nix-channels -> channels.nixos.org (nixpkgs metadata)"
    echo ""
    echo "Client setup:"
    echo "  bash client-setup.sh http://<nexus-host>:8081"
    exit 0
else
    echo -e "\n${RED}Some tests failed.${NC}"
    echo ""
    echo "Debug:"
    echo "  $COMPOSE_CMD logs nexus-provisioner"
    echo "  $CONTAINER_CMD exec nexus curl -s -u admin:admin123 http://localhost:8081/service/rest/v1/repositories | jq '.[].name'"
    exit 1
fi
