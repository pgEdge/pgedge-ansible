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

- New [`install_ai_dba_workbench`](../roles/install_ai_dba_workbench.md) and
  [`setup_ai_dba_workbench`](../roles/setup_ai_dba_workbench.md) roles deploy
  the pgEdge AI DBA Workbench on the host in a new `ai_dba_workbench` inventory
  group, so the Workbench monitors the cluster from the same inventory and
  playbook run. They install its server, collector, alerter and web client
  from the pgEdge repository, give it a Postgres datastore of its own on that
  host, serve the web client and API over HTTPS through nginx, create the
  administrator, and register every pgEdge node at its own address. The
  datastore stays off the cluster, so its writes stay out of Spock replication
  and monitoring keeps working while the cluster is down. A node the inventory
  no longer lists stays registered, and `wipe_cluster` leaves the Workbench
  host alone. The server package published as 1.0.0-1 requires a knowledge
  base package of about 2.6 GB installed, except on Ubuntu 26.04. See
  [AI DBA Workbench Configuration](../configuration/ai_dba_workbench.md).
  (EE-50)

- The new
  [`setup_ai_dba_workbench_monitor`](../roles/setup_ai_dba_workbench_monitor.md)
  role prepares the pgEdge nodes for the Workbench. It installs the
  `system_stats` extension's package on every member, and on each zone's
  primary creates the monitoring role with `pg_monitor`, the
  `pg_stat_statements` and `system_stats` extensions, and read access to the
  client authentication views and Spock's status tables. It runs after
  `setup_pgedge`, and stops where the inventory has no `ai_dba_workbench`
  host. (EE-50)

- New `pg_required_hba_rules` in [`role_config`](../roles/role_config.md)
  holds the client authentication rules other components need, which
  `setup_postgres`, and `setup_patroni` on HA clusters, write without naming
  them, so a later run of either keeps them. It admits the Workbench host as
  the monitoring role to every database, and is empty where the inventory has
  no Workbench host, so `pg_hba.conf` and Patroni's configuration are as
  before. (EE-50)

- New `ai_dba_workbench_*` parameters set the Workbench's passwords, ports and
  certificate, and its optional language and embedding models. Without a
  model the Workbench monitors and raises alerts from its statistical tier
  alone. `init_server` refuses more than one Workbench host, one that is also
  a pgEdge node or the Lakekeeper host, default or empty passwords, monitoring
  users or passwords that differ within an HA zone, an administrator password
  outside the Workbench's limits, colliding ports, a certificate without its
  key, and incomplete model settings. (EE-50)

- New `simple-cluster-ai-dba-workbench` and `ultra-ha-ai-dba-workbench` sample
  playbooks and inventories deploy the two clusters with the Workbench. The
  end-to-end tests take it as a layer, through `tests/run-test.sh ...
  ai-dba-workbench` and both workflows' `ai_dba_workbench` input, and
  `tests/verify/verify-ai-dba-workbench.yml` checks that every node is
  registered and reached. The Ultra-HA recovery test and the tests that add
  nodes and zones to a running cluster do not run with it. The new
  `tests/render/check-ai-dba-workbench.py` renders the Workbench's
  configuration offline. (EE-50)

### Changed

### Fixed
