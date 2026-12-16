# The two scripts on alpine, which brings the nsenter that steps out of the container to the NAS.
# make docker passes VERSION/COMMIT from git, for the startup line; a bare `docker build .` reports "dev".
# REGISTRY is where the base image comes from: Google's mirror of Docker Hub, unless a build says otherwise.
ARG ALPINE_VERSION=3.24
ARG REGISTRY=mirror.gcr.io/library

FROM ${REGISTRY}/alpine:${ALPINE_VERSION}
ARG VERSION=dev
ARG COMMIT=unknown
# the base image trails alpine's own fixes, so take the patched packages at build time
RUN apk upgrade --no-cache
COPY standby-aware-smart-check.sh /usr/local/share/standby-aware-smart-check.sh
COPY entrypoint.sh /usr/local/share/entrypoint.sh
ENV STANDBY_AWARE_VERSION=${VERSION} STANDBY_AWARE_COMMIT=${COMMIT}
# the source label is also what ties the published image to this repository on ghcr.io
LABEL org.opencontainers.image.title="truenas-standby-aware-smart-check" org.opencontainers.image.description="Lets sleeping disks stay asleep on TrueNAS: its 90-minute SMART check skips a disk in standby" org.opencontainers.image.source="https://github.com/katbyte/truenas-standby-aware-smart-check" org.opencontainers.image.version="${VERSION}" org.opencontainers.image.revision="${COMMIT}" org.opencontainers.image.licenses="AGPL-3.0-only"
ENTRYPOINT ["sh", "/usr/local/share/entrypoint.sh"]
