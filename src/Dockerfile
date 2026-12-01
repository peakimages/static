# syntax=docker/dockerfile:1.29.0@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
# https://github.com/moby/buildkit/releases/tag/dockerfile%2F1.29.0

# Set by scripts/check-upstream.sh
ARG ALPINE_VERSION=3.24.4

# Dependencies
# https://hub.docker.com/_/alpine/tags?name=3.24.4
ARG BASE_IMAGE=alpine:3.24.4@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf
# https://pkgs.alpinelinux.org/package/v3.24/main/x86_64/alpine-baselayout-data
ARG ALPINE_BASELAYOUT_DATA_VERSION=3.7.2-r1
# https://pkgs.alpinelinux.org/package/v3.24/main/x86_64/ca-certificates-bundle
ARG CA_CERTIFICATES_VERSION=20261020-r0
# https://pkgs.alpinelinux.org/package/v3.24/main/x86_64/mailcap
ARG MAILCAP_VERSION=2.1.54-r0
# https://pkgs.alpinelinux.org/package/v3.24/main/x86_64/tzdata
ARG TZDATA_VERSION=2026f-r0

# Set by the build workflow
ARG FLAVOR
ARG IMAGE_VERSION
ARG SOURCE_DATE_EPOCH
ARG CREATED
ARG REVISION

FROM --platform=${BUILDPLATFORM} ${BASE_IMAGE} AS build-minirootfs

ARG ALPINE_VERSION
ARG BUILDPLATFORM

# gpgv and jq are only used to check the minirootfs, so they are not pinned to a specific version
# hadolint ignore=DL3018
RUN apk add --no-cache gpgv jq

WORKDIR /src
COPY --chmod=0644 upstream.json alpine.asc verify.sh ./
RUN jq --arg version "$ALPINE_VERSION" '.alpine[] | select(.version == $version)' upstream.json > alpine.json \
    && url="$(jq -r --arg platform "$BUILDPLATFORM" '.platforms[$platform].url // empty' alpine.json)" \
    && wget -q "$url" \
    && wget -q "$url.asc" \
    && sh verify.sh alpine.json "$BUILDPLATFORM"

# Every file of the image is data and the same on every platform, so no build runs under QEMU
FROM --platform=${BUILDPLATFORM} scratch AS rootfs

COPY --from=build-minirootfs /minirootfs/ /

ARG ALPINE_VERSION
ARG ALPINE_BASELAYOUT_DATA_VERSION
ARG CA_CERTIFICATES_VERSION
ARG MAILCAP_VERSION
ARG TZDATA_VERSION
ARG FLAVOR

RUN apk add --no-cache alpine-baselayout-data=${ALPINE_BASELAYOUT_DATA_VERSION} ca-certificates-bundle=${CA_CERTIFICATES_VERSION} \
        mailcap=${MAILCAP_VERSION} tzdata=${TZDATA_VERSION}

WORKDIR /src
COPY --chmod=0644 rootfs.sh /src/
RUN sh /src/rootfs.sh

COPY --chmod=0644 sbom.sh /src/
RUN if [ "${FLAVOR}" != slim ]; then set -- "apk|mailcap|/etc/mime.types" "apk|tzdata|/usr/share/zoneinfo"; fi \
    && sh /src/sbom.sh peakimages/static "PeakImages static" \
        "apk|alpine-baselayout-data|/etc/protocols,/etc/services" \
        "apk|ca-certificates-bundle|/etc/ssl/certs/ca-certificates.crt" \
        "$@"

FROM scratch AS runtime

ARG ALPINE_VERSION
ARG FLAVOR
ARG IMAGE_VERSION
ARG CREATED
ARG REVISION

COPY --from=rootfs /rootfs/ /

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
    dev.peakimages.image.distro="alpine-${ALPINE_VERSION%.*}" \
    dev.peakimages.image.variant="runtime" \
    dev.peakimages.image.flavor="${FLAVOR}" \
    dev.peakimages.image.shell="" \
    dev.peakimages.image.package-manager=""

ENV PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    SSL_CERT_DIR=/etc/ssl/certs

WORKDIR /home/nonroot
USER 65532:65532
