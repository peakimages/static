# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [v0.2.2] - 2026-12-21

### Changed

- `peakimages/alpine` image of the `build` stage from 3.25.1-builder-v0.2.3 to 3.25.1-builder-v0.2.4

## [v0.2.1] - 2026-12-17

### Changed

- `peakimages/alpine` image of the `build` stage from 3.25.0-builder-v0.2.0 to 3.25.1-builder-v0.2.3

## [v0.2.0] - 2026-12-04

### Changed

- Alpine from the 3.24 line to the 3.25 line with its packages, see its [release notes](https://alpinelinux.org/posts/alpine-3.25.0-released/)
- Build stage from the minirootfs of Alpine to the builder variant of [peakimages/alpine](https://github.com/peakimages/alpine)

## [v0.1.0] - 2026-12-02

### Added

- Minimal, hardened base image on `scratch` for statically linked programs
  - It holds the CA bundle, the time zone data, `/etc/mime.types`, `/etc/services`, `/etc/protocols` and the `nonroot` user `65532`
  - The `slim` flavor leaves out the time zone data and `/etc/mime.types`
  - The platforms are `amd64`, `arm64`, `arm/v7`, `arm/v6`, `386`, `riscv64`, `ppc64le`, `s390x` and `loong64`

