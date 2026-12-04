# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [v0.2.0] - 2026-12-04

### Changed

- Alpine from v3.24.4 to v3.25.0, see its [release notes](https://alpinelinux.org/posts/alpine-3.25.0-released/)
- alpine-baselayout-data from 3.7.2-r1 to 3.8.0-r0, see its [package](https://pkgs.alpinelinux.org/package/v3.25/main/x86_64/alpine-baselayout-data)

## [v0.1.0] - 2026-12-02

### Added

- Minimal, hardened base image on `scratch` for statically linked programs
  - It holds the CA bundle, the time zone data, `/etc/mime.types`, `/etc/services`, `/etc/protocols` and the `nonroot` user `65532`
  - The `slim` flavor leaves out the time zone data and `/etc/mime.types`
  - The platforms are `amd64`, `arm64`, `arm/v7`, `arm/v6`, `386`, `riscv64`, `ppc64le`, `s390x` and `loong64`

