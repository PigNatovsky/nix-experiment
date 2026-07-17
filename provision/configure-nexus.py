import os
import sys
import time
import json
import urllib.request
import base64
from urllib.error import URLError, HTTPError

NEXUS_URL = "http://nexus:8081"
PASS_FILE = "/nexus-data/admin.password"

def make_request(url, method="GET", data=None, headers=None, auth=None):
    if headers is None:
        headers = {}
    if data is not None:
        if isinstance(data, dict) or isinstance(data, list):
            data = json.dumps(data).encode("utf-8")
            headers["Content-Type"] = "application/json"
        elif isinstance(data, str):
            data = data.encode("utf-8")
            if "Content-Type" not in headers:
                headers["Content-Type"] = "text/plain"
    
    req = urllib.request.Request(url, data=data, method=method, headers=headers)
    if auth:
        auth_str = f"{auth[0]}:{auth[1]}"
        auth_bytes = auth_str.encode("utf-8")
        auth_b64 = base64.b64encode(auth_bytes).decode("utf-8")
        req.add_header("Authorization", f"Basic {auth_b64}")
        
    try:
        with urllib.request.urlopen(req, timeout=10) as response:
            return response.status, response.read().decode("utf-8")
    except HTTPError as e:
        try:
            content = e.read().decode("utf-8")
        except Exception:
            content = ""
        return e.code, content
    except Exception as e:
        return -1, str(e)

def wait_for_nexus():
    print("Waiting for Nexus REST API to become ready...")
    max_attempts = 60
    attempt = 0
    while attempt < max_attempts:
        status, content = make_request(f"{NEXUS_URL}/service/rest/v1/status")
        if status == 200:
            print("✓ Nexus is ready!")
            return True
        attempt += 1
        remaining = max_attempts - attempt
        print(f"✗ Nexus not ready yet (status={status}). Retrying ({attempt}/{max_attempts})...")
        time.sleep(5)

    print(f"ERROR: Nexus failed to start after {max_attempts * 5} seconds")
    return False

def main():
    print("=" * 60)
    print("Nexus Repository Configuration")
    print("=" * 60)

    if not wait_for_nexus():
        sys.exit(1)

    # Check if we can already authenticate using the target password 'admin123'
    print("\nChecking if 'admin' user is already configured with password 'admin123'...")
    status, _ = make_request(f"{NEXUS_URL}/service/rest/v1/repositories", auth=("admin", "admin123"))

    if status == 200:
        print("✓ Successfully authenticated as admin using 'admin123'")
        password_changed = True
    else:
        print(f"✗ Authentication with 'admin123' returned status={status}")
        password_changed = False
        
    if not password_changed:
        if os.path.exists(PASS_FILE):
            print(f"✓ Found initial password file at {PASS_FILE}")
            with open(PASS_FILE, "r") as f:
                old_password = f.read().strip()

            print("Changing admin password to 'admin123' via REST API...")
            status, content = make_request(
                f"{NEXUS_URL}/service/rest/v1/security/users/admin/change-password",
                method="PUT",
                data="admin123",
                auth=("admin", old_password)
            )
            if status in (200, 204):
                print("✓ Admin password changed successfully to 'admin123'")
            else:
                print(f"✗ Failed to change admin password: status={status}")
                print(f"  Details: {content}")
                sys.exit(1)
        else:
            print("✗ ERROR: Initial password file not found!")
            sys.exit(1)
            
    # Accept EULA if required
    print("\nChecking EULA acceptance status...")
    status, content = make_request(
        f"{NEXUS_URL}/service/rest/v1/system/eula",
        method="GET",
        auth=("admin", "admin123")
    )
    if status == 200:
        try:
            eula_status = json.loads(content)
            if not eula_status.get("accepted"):
                print("  EULA not yet accepted. Accepting...")
                eula_status["accepted"] = True
                status_post, content_post = make_request(
                    f"{NEXUS_URL}/service/rest/v1/system/eula",
                    method="POST",
                    data=eula_status,
                    auth=("admin", "admin123")
                )
                if status_post in (200, 204):
                    print("  ✓ EULA accepted successfully")
                else:
                    print(f"  ✗ Failed to accept EULA: status={status_post}")
            else:
                print("  ✓ EULA is already accepted")
        except Exception as e:
            print(f"  ✗ Error handling EULA: {e}")
    else:
        print(f"  ⚠ EULA endpoint returned status={status}, skipping")

    # Enable anonymous access globally
    print("\nEnabling anonymous access globally...")
    anon_config = {
        "enabled": True,
        "userId": "anonymous",
        "realmName": "NexusAuthorizingRealm"
    }
    status, content = make_request(
        f"{NEXUS_URL}/service/rest/v1/security/anonymous",
        method="PUT",
        data=anon_config,
        auth=("admin", "admin123")
    )
    if status in (200, 204):
        print("✓ Anonymous access enabled successfully")
    else:
        print(f"✗ Failed to enable anonymous access: status={status}")
        print(f"  Details: {content}")
        
    # Repository 1: Binary cache repository
    print("\nConfiguring 'nixos' repository (binary cache)...")
    status, content = make_request(
        f"{NEXUS_URL}/service/rest/v1/repositories/raw/proxy/nixos",
        method="GET",
        auth=("admin", "admin123")
    )

    if status == 200:
        print("✓ Repository 'nixos' already exists")
    elif status == 404:
        print("✗ Repository 'nixos' does not exist. Creating...")
        print("  - Type: Raw proxy repository")
        print("  - Remote URL: https://cache.nixos.org/")
        print("  - Exposed at: /repository/nixos/")
        print("  - Purpose: Nix binary cache")

        repo_config = {
            "name": "nixos",
            "online": True,
            "storage": {
                "blobStoreName": "default",
                "strictContentTypeValidation": False
            },
            "proxy": {
                "remoteUrl": "https://cache.nixos.org/",
                "contentMaxAge": 1440,
                "metadataMaxAge": 1440
            },
            "negativeCache": {
                "enabled": True,
                "timeToLive": 1440
            },
            "httpClient": {
                "blocked": False,
                "autoBlock": True
            }
        }

        status, content = make_request(
            f"{NEXUS_URL}/service/rest/v1/repositories/raw/proxy",
            method="POST",
            data=repo_config,
            auth=("admin", "admin123")
        )
        if status in (200, 201, 204):
            print("✓ Repository 'nixos' created successfully")
        else:
            print(f"✗ Failed to create 'nixos' repository: status={status}")
            print(f"  Details: {content}")
            sys.exit(1)
    else:
        print(f"✗ Unexpected status when checking repository: status={status}")
        print(f"  Details: {content}")
        sys.exit(1)


    # Repository 2: Nix releases repository (for installer binaries)
    print("\nConfiguring 'nix-releases' repository (installer binaries)...")
    status, content = make_request(
        f"{NEXUS_URL}/service/rest/v1/repositories/raw/proxy/nix-releases",
        method="GET",
        auth=("admin", "admin123")
    )

    if status == 200:
        print("✓ Repository 'nix-releases' already exists")
    elif status == 404:
        print("✗ Repository 'nix-releases' does not exist. Creating...")
        print("  - Type: Raw proxy repository")
        print("  - Remote URL: https://releases.nixos.org/")
        print("  - Exposed at: /repository/nix-releases/")
        print("  - Purpose: Nix installer binaries")

        repo_config = {
            "name": "nix-releases",
            "online": True,
            "storage": {
                "blobStoreName": "default",
                "strictContentTypeValidation": False
            },
            "proxy": {
                "remoteUrl": "https://releases.nixos.org/",
                "contentMaxAge": 1440,
                "metadataMaxAge": 1440
            },
            "negativeCache": {
                "enabled": True,
                "timeToLive": 1440
            },
            "httpClient": {
                "blocked": False,
                "autoBlock": True
            }
        }

        status, content = make_request(
            f"{NEXUS_URL}/service/rest/v1/repositories/raw/proxy",
            method="POST",
            data=repo_config,
            auth=("admin", "admin123")
        )
        if status in (200, 201, 204):
            print("✓ Repository 'nix-releases' created successfully")
        else:
            print(f"✗ Failed to create 'nix-releases' repository: status={status}")
            print(f"  Details: {content}")
            sys.exit(1)
    else:
        print(f"✗ Unexpected status when checking repository: status={status}")
        print(f"  Details: {content}")
        sys.exit(1)

    # Repository 3: Nix channels repository (for nixpkgs channel resolution)
    print("\nConfiguring 'nix-channels' repository (channel metadata)...")
    status, content = make_request(
        f"{NEXUS_URL}/service/rest/v1/repositories/raw/proxy/nix-channels",
        method="GET",
        auth=("admin", "admin123")
    )

    if status == 200:
        print("✓ Repository 'nix-channels' already exists")
    elif status == 404:
        print("✗ Repository 'nix-channels' does not exist. Creating...")
        print("  - Type: Raw proxy repository")
        print("  - Remote URL: https://channels.nixos.org/")
        print("  - Exposed at: /repository/nix-channels/")
        print("  - Purpose: Nix channel metadata (nixpkgs expressions)")

        repo_config = {
            "name": "nix-channels",
            "online": True,
            "storage": {
                "blobStoreName": "default",
                "strictContentTypeValidation": False
            },
            "proxy": {
                "remoteUrl": "https://channels.nixos.org/",
                "contentMaxAge": 1440,
                "metadataMaxAge": 1440
            },
            "negativeCache": {
                "enabled": True,
                "timeToLive": 1440
            },
            "httpClient": {
                "blocked": False,
                "autoBlock": True
            }
        }

        status, content = make_request(
            f"{NEXUS_URL}/service/rest/v1/repositories/raw/proxy",
            method="POST",
            data=repo_config,
            auth=("admin", "admin123")
        )
        if status in (200, 201, 204):
            print("✓ Repository 'nix-channels' created successfully")
        else:
            print(f"✗ Failed to create 'nix-channels' repository: status={status}")
            print(f"  Details: {content}")
            sys.exit(1)
    else:
        print(f"✗ Unexpected status when checking repository: status={status}")
        print(f"  Details: {content}")
        sys.exit(1)

    print("\n" + "=" * 60)
    print("✓ Nexus provisioning completed successfully!")
    print("=" * 60)
    print("\nRepositories Configured:")
    print(f"  1. 'nixos' - Nix Binary Cache")
    print(f"     - Remote: https://cache.nixos.org/")
    print(f"     - URL: {NEXUS_URL}/repository/nixos/")
    print(f"  2. 'nix-releases' - Nix Installer Binaries")
    print(f"     - Remote: https://releases.nixos.org/")
    print(f"     - URL: {NEXUS_URL}/repository/nix-releases/")
    print(f"  3. 'nix-channels' - Nix Channel Metadata")
    print(f"     - Remote: https://channels.nixos.org/")
    print(f"     - URL: {NEXUS_URL}/repository/nix-channels/")
    print("\nAll Nix downloads (installer + packages + channels) go directly through Nexus.")
    print("\nCredentials:")
    print("  - Username: admin")
    print("  - Password: admin123")
    print("=" * 60)

if __name__ == "__main__":
    main()
