# The two scripts on alpine, which brings the nsenter that steps out of the container to the NAS.
# REGISTRY is where the base image comes from: Google's mirror of Docker Hub, unless a build says otherwise.
ARG ALPINE_VERSION=3.24
ARG REGISTRY=mirror.gcr.io/library

FROM ${REGISTRY}/alpine:${ALPINE_VERSION}
COPY standby-aware-smart-check.sh /usr/local/share/standby-aware-smart-check.sh
COPY entrypoint.sh /usr/local/share/entrypoint.sh
ENTRYPOINT ["sh", "/usr/local/share/entrypoint.sh"]
