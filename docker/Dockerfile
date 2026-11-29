# Reproducible dev container with pinned sops v3.10.2 + age v1.2.1.
# For full reproducibility, pin the base image by digest, e.g.
#   FROM debian:trixie-slim@sha256:<digest>
FROM debian:trixie-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      bash ca-certificates curl git make direnv openssh-client jq tar less nano \
 && rm -rf /var/lib/apt/lists/*

# Install the pinned tools with the same checksum-verified installer used on
# workstations, from the same tools.lock.
COPY tools.lock /opt/sops-age/tools.lock
COPY scripts/lib.sh scripts/install-tools.sh /opt/sops-age/scripts/
RUN INSTALL_BIN_DIR=/usr/local/bin bash /opt/sops-age/scripts/install-tools.sh \
 && sops --version && age --version

# Non-root user whose UID/GID match the host user, so bind-mounted files
# (including the age key secret, mode 600) stay readable.
ARG UID=1000
ARG GID=1000
RUN groupadd -o -g "${GID}" dev \
 && useradd -o -m -u "${UID}" -g "${GID}" -s /bin/bash dev \
 && mkdir -p /home/dev/.local/share/direnv \
 && chown -R dev:dev /home/dev \
 && echo 'eval "$(direnv hook bash)"' >> /home/dev/.bashrc

COPY docker/entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 0755 /usr/local/bin/entrypoint.sh

USER dev
WORKDIR /workspace
ENV SOPS_AGE_KEY_FILE=/run/secrets/age_key \
    APP_ENV=dev
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["sleep", "infinity"]
