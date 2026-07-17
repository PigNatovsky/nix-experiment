FROM docker.io/library/fedora:40

# Install dependencies needed by Nix installer and typical command-line utilities
RUN dnf install -y xz tar curl sudo shadow-utils procps-ng && dnf clean all

# Create a non-root user 'nixuser'
RUN useradd -m -s /bin/bash nixuser && \
    echo "nixuser ALL=(ALL) NOPASSWD: ALL" >> /etc/sudoers

# Create the /nix directory and set ownership to nixuser for single-user installation
RUN mkdir -m 0755 /nix && chown nixuser /nix

# Copy the Nix installer script
COPY install-nix.sh /home/nixuser/install-nix.sh
RUN chmod +x /home/nixuser/install-nix.sh && chown nixuser:nixuser /home/nixuser/install-nix.sh

# Copy the entrypoint/setup script
COPY setup.sh /home/nixuser/setup.sh
RUN chmod +x /home/nixuser/setup.sh && chown nixuser:nixuser /home/nixuser/setup.sh

WORKDIR /home/nixuser
