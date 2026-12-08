# Unreleased

These notes describe the changes since v2.3.0 that have not yet been released.
The [Changelog](../CHANGELOG.md) summarizes them.

<!--
This page and the Unreleased section of the Changelog always exist. Each change
adds its entries under the headings below, and leaves the headings in place.
The release that ships them renames this file to vX.Y.Z.md, fills in the
Overview, and creates a fresh copy of this page in the same pull request.
-->

## Overview

## Upgrading from v2.3.0

## Changes

### Added

- The new [`install_exporters`](../roles/install_exporters.md) and
  [`setup_exporters`](../roles/setup_exporters.md) roles deploy Prometheus
  exporters on every host of the cluster when `monitoring_enabled` is set
  under `all`. Each sample playbook runs them in a play of its own after
  `finalize_backrest`. See
  [Monitoring Configuration](../configuration/monitoring.md).

    - `node_exporter` runs on every host, unless `node_exporter_enabled` is
      `false`. The pgEdge nodes also run `postgres_exporter`, `sql_exporter`
      for Spock, and `pgbouncer_exporter` where the cluster pools. Each
      exporter comes from its upstream release archive, checked against the
      release's checksum file, and runs as a `pgedge-<exporter>` systemd
      service.
    - The exporters log in to Postgres as a `pg_monitor` role named by
      `monitor_user`, by peer authentication over the socket, so the role has
      no password. The role also gets `USAGE` on the `spock` schema and
      `SELECT` on `spock.lag_tracker`, `spock.exception_log` and
      `spock.resolutions` in every database in `db_names`, since Spock 5
      grants nothing to `pg_monitor`. Each zone's primary creates the role
      and its grants with Spock's DDL replication turned off.
    - `pgbouncer_exporter` runs as `monitor_user` too. `setup_pgbouncer` adds
      that account to the pooler's `stats_users` and admits it to the admin
      console by peer authentication over the socket, so the exporter can
      read the pooler's statistics but cannot change the pooler, and holds
      no password.
    - The Spock exporter reports subscription status, provider slot lag,
      `lag_tracker`'s lag, and the exception and conflict logs, from each
      zone's primary only. A Patroni replica's copy of Spock's state reports
      stale lag and subscriptions that look down.
    - etcd serves metrics on `etcd_metrics_port` over plain HTTP, HAProxy
      serves them at `/metrics` on its statistics listener, and Patroni and
      Lakekeeper serve them as they always have. `setup_haproxy` stops the
      run if HAProxy was built without its Prometheus exporter.
    - Each run prints the cluster's scrape targets in the format of
      Prometheus's file-based service discovery, records them with
      `set_stats` for AWX, and writes them to `prometheus_targets_file`
      beside the playbook.

    Turning monitoring on in a running cluster restarts each etcd member in
    turn, and restarts HAProxy and pgBouncer once. (EE-5)

### Changed

### Fixed
