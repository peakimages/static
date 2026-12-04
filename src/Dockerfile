# syntax=docker/dockerfile:1.29.0@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
# https://github.com/moby/buildkit/releases/tag/dockerfile%2F1.29.0

# Dependencies
# https://hub.docker.com/r/peakimages/alpine/tags?name=3.25.0-builder-v0.2.0
ARG BASE_IMAGE=peakimages/alpine:3.25.0-builder-v0.2.0@sha256:d73c5bfb7b3bb31304edf2e9bda3a3def7528bc624df2bfa64f245d168ff93d2
ARG DISTRO=alpine-3.25
# https://pkgs.alpinelinux.org/package/v3.25/main/x86_64/alpine-baselayout-data
ARG ALPINE_BASELAYOUT_DATA_VERSION=3.8.0-r0
# https://pkgs.alpinelinux.org/package/v3.25/main/x86_64/ca-certificates-bundle
ARG CA_CERTIFICATES_VERSION=20261020-r0
# https://pkgs.alpinelinux.org/package/v3.25/main/x86_64/mailcap
ARG MAILCAP_VERSION=2.1.54-r0
# https://pkgs.alpinelinux.org/package/v3.25/main/x86_64/tzdata
ARG TZDATA_VERSION=2026f-r0

# Set by the build workflow
ARG FLAVOR
ARG IMAGE_VERSION
ARG SOURCE_DATE_EPOCH
ARG CREATED
ARG REVISION

# Every file of the image is data and the same on every platform, so no build runs under QEMU
FROM --platform=${BUILDPLATFORM} ${BASE_IMAGE} AS build

ARG ALPINE_BASELAYOUT_DATA_VERSION
ARG CA_CERTIFICATES_VERSION
ARG MAILCAP_VERSION
ARG TZDATA_VERSION
ARG FLAVOR

RUN apk add --no-cache alpine-baselayout-data=${ALPINE_BASELAYOUT_DATA_VERSION} ca-certificates-bundle=${CA_CERTIFICATES_VERSION} \
        mailcap=${MAILCAP_VERSION} tzdata=${TZDATA_VERSION}

WORKDIR /src
COPY --chmod=0644 rootfs.sh ./
RUN sh rootfs.sh

COPY --chmod=0644 sbom.sh ./
RUN if [ "${FLAVOR}" != slim ]; then set -- "apk|mailcap|/etc/mime.types" "apk|tzdata|/usr/share/zoneinfo"; fi \
    && sh sbom.sh peakimages/static "PeakImages static" \
        "apk|alpine-baselayout-data|/etc/protocols,/etc/services" \
        "apk|ca-certificates-bundle|/etc/ssl/certs/ca-certificates.crt" \
        "$@"

FROM scratch AS runtime

ARG DISTRO
ARG FLAVOR
ARG IMAGE_VERSION
ARG CREATED
ARG REVISION

COPY --from=build /rootfs/ /

LABEL org.opencontainers.image.title="static" \
    org.opencontainers.image.description="Minimal, hardened base image for statically linked programs." \
    org.opencontainers.image.version="${IMAGE_VERSION}${FLAVOR:+-}${FLAVOR}" \
    org.opencontainers.image.revision="${REVISION}" \
    org.opencontainers.image.created="${CREATED}" \
    org.opencontainers.image.licenses="AGPL-3.0-or-later" \
    org.opencontainers.image.authors="PeakImages" \
    org.opencontainers.image.vendor="PeakImages" \
    org.opencontainers.image.url="https://hub.docker.com/r/peakimages/static" \
    org.opencontainers.image.documentation="https://github.com/peakimages/static#readme" \
    org.opencontainers.image.source="https://github.com/peakimages/static" \
    org.opencontainers.image.base.name="" \
    org.opencontainers.image.base.digest="" \
    dev.peakimages.image.version="${IMAGE_VERSION}" \
    dev.peakimages.image.upstream.version="" \
    dev.peakimages.image.distro="${DISTRO}" \
    dev.peakimages.image.variant="runtime" \
    dev.peakimages.image.flavor="${FLAVOR}" \
    dev.peakimages.image.shell="" \
    dev.peakimages.image.package-manager=""

ENV PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    SSL_CERT_DIR=/etc/ssl/certs

WORKDIR /home/nonroot
USER 65532:65532
