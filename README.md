# static

[![Release](https://img.shields.io/github/actions/workflow/status/peakimages/static/release.yaml?branch=main&label=release)](https://github.com/peakimages/static/actions/workflows/release.yaml)
[![Version](https://img.shields.io/github/v/release/peakimages/static?label=version)](https://github.com/peakimages/static/releases)
[![License](https://img.shields.io/github/license/peakimages/static)](LICENSE)
[![Docker pulls](https://img.shields.io/docker/pulls/peakimages/static)](https://hub.docker.com/r/peakimages/static)
[![Image size](https://img.shields.io/docker/image-size/peakimages/static/latest?arch=amd64)](https://hub.docker.com/r/peakimages/static)

## Introduction

A minimal and hardened base image for statically linked programs, such as Go built with `CGO_ENABLED=0` or Rust built for `musl`. It is `scratch` with the few files such a program looks for, with a `slim` flavor and builds for nine platforms.

> [!IMPORTANT]
> `peakimages/static` is currently **v0** and subject to breaking changes prior to `v1.0.0`. Pin to a specific version like `peakimages/static:0.1.0` to avoid breaking changes.

### What Makes This Image Different?

A statically linked program runs on `scratch` alone, but most need the CA certificates for HTTPS, a user, the time zone data or `mime.types`. This image adds these files from Alpine packages and nothing else.

- ✅ Secure by Default: Runs as unprivileged user `65532` on `scratch`, no shell, no package manager, read-only root filesystem supported
- ✅ Slim Flavor: `slim` leaves out the time zone data and `mime.types` for programs that do not need them, none of the compared static images has one
- ✅ Verified Source: Every package is checked against the signed index of the Alpine repository by the apk of [peakimages/alpine](https://github.com/peakimages/alpine), whose minirootfs is checked against the signature of the Alpine release key
- ✅ Modern Architecture: OCI labels, reproducible builds, provenance and SBOM attestations
- ✅ Always Current: peakimages/alpine and the Alpine repository are checked every two hours, Alpine patches and package updates become patch versions of the image and Alpine minors minor versions
- ✅ Multi-Architecture: Builds for `linux/amd64`, `linux/arm64`, `linux/arm/v7`, `linux/arm/v6`, `linux/386`, `linux/riscv64`, `linux/ppc64le`, `linux/s390x` and `linux/loong64`
- ✅ Tested: Every release runs a statically linked program on all nine platforms before it is published

## Comparison

To see a comparison of this image with `scratch` and other static base images, see [docs/comparison.md](docs/comparison.md).

## Getting Started

Build the program in one stage and copy it into the image in the next. The image runs as `nonroot` in `/home/nonroot`, and every user can write `/tmp`.

### Docker Pull

```sh
docker pull peakimages/static:0.1.0
```

> [!NOTE]
> The layers of the image are compressed with zstd, pulling it needs Docker Engine 23.0 or later.

### Dockerfile

```dockerfile
FROM --platform=$BUILDPLATFORM golang:1.27-alpine AS build
ARG TARGETOS TARGETARCH TARGETVARIANT
WORKDIR /src
COPY . .
RUN CGO_ENABLED=0 GOOS=$TARGETOS GOARCH=$TARGETARCH GOARM=${TARGETVARIANT#v} go build -trimpath -ldflags '-s -w' -o /app .

FROM peakimages/static:0.1.0
COPY --from=build /app /usr/local/bin/app
ENTRYPOINT ["/usr/local/bin/app"]
```

Any other statically linked program works the same way, such as Rust built for a `musl` target or C linked with `gcc -static`.

## Available Image Variations

All tags follow this pattern, the default leaves out `-{{flavor}}`:

```sh
peakimages/static:{{image-version}}-{{flavor}}
```

| Flavor  | Variant   | Best For                                                          | Example                        |
| ------- | --------- | ----------------------------------------------------------------- | ------------------------------ |
| default | `runtime` | Programs that use local time, a `TZ` or MIME types, anyone unsure | `peakimages/static:0.1.0`      |
| `slim`  | `runtime` | Programs that work in UTC or embed their time zone data           | `peakimages/static:0.1.0-slim` |

### Contents

| Path                                 | Content                                                           | Flavors         |
| ------------------------------------ | ----------------------------------------------------------------- | --------------- |
| `/etc/ssl/certs/ca-certificates.crt` | CA bundle, from Alpine `ca-certificates-bundle`                   | default, `slim` |
| `/etc/services`, `/etc/protocols`    | Port and protocol names, from Alpine `alpine-baselayout-data`     | default, `slim` |
| `/etc/passwd`, `/etc/group`          | The users `root`, `nobody` and `nonroot` (65532)                  | default, `slim` |
| `/home/nonroot`, `/tmp`              | Home of `nonroot`, and a temporary directory every user can write | default, `slim` |
| `/usr/share/zoneinfo`                | Time zone data, from Alpine `tzdata`                              | default         |
| `/etc/mime.types`                    | MIME types of file extensions, from Alpine `mailcap`              | default         |

### Tags

| Tag                           | Meaning                                                               |
| ----------------------------- | --------------------------------------------------------------------- |
| `0.1.0`, `0.1.0-slim`         | Immutable: image v0.1.0, never rebuilt                                |
| `latest`                      | Newest release                                                        |
| `preview`                     | Newest prerelease, like `0.2.0-beta.1`, until its release replaces it |
| `latest-slim`, `preview-slim` | The same for the `slim` flavor                                        |

### Registries

| 📦 Registry                                                                             | 🐳 Image                                                                                                                    |
| --------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| [Docker Hub](https://hub.docker.com/r/peakimages/static)                                | ![peakimages/static](https://img.shields.io/github/v/release/peakimages/static?label=peakimages%2Fstatic)                   |
| [GitHub Container Registry](https://github.com/peakimages/static/pkgs/container/static) | ![ghcr.io/peakimages/static](https://img.shields.io/github/v/release/peakimages/static?label=ghcr.io%2Fpeakimages%2Fstatic) |

## Configuration

The image sets these environment variables, override them with `ENV` in your Dockerfile, `-e` or the `environment` section of a docker compose service.

| Variable        | Default                              | Meaning                                                                                                                                                                  |
| --------------- | ------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| `SSL_CERT_FILE` | `/etc/ssl/certs/ca-certificates.crt` | CA bundle for HTTPS. In Go, a file with your own CA adds it to the default CAs, as the files in `SSL_CERT_DIR` stay trusted                                              |
| `SSL_CERT_DIR`  | `/etc/ssl/certs`                     | Directories whose CA files Go trusts along with `SSL_CERT_FILE`, separated by `:`. A directory that does not exist, such as `/nonexistent`, trusts `SSL_CERT_FILE` alone |

## Attestations

Every image carries an SBOM and a provenance attestation.

The SBOM lists the Alpine packages the files of the image come from:

```sh
docker buildx imagetools inspect peakimages/static:latest --format '{{ json .SBOM }}'
```

The provenance records how the image was built:

```sh
docker buildx imagetools inspect peakimages/static:latest --format '{{ json .Provenance }}'
```

A scanner lists the same packages:

```sh
syft peakimages/static:latest
grype peakimages/static:latest
trivy image peakimages/static:latest
```

## Releases

Every Alpine patch and every newer package becomes a patch version of the image, every Alpine minor a minor version. A check for them runs every two hours.

The image version follows semantic versioning, a tag is the image version, such as `0.1.0`. Every release is listed in [CHANGELOG.md](CHANGELOG.md).

## Trademarks

This image is built and published by PeakImages. All third-party product names, logos and trademarks are the property of their respective owners and are used solely for identification. PeakImages claims no interest in those marks, and no affiliation, sponsorship or endorsement is implied.
