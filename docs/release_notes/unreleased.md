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

In SSH mode, `init_server` now gives the `postgres` user on each pgEdge node and
`backup_repo_user` on each backup server an ECDSA P-384 key, `~/.ssh/id_ecdsa`,
in place of the Ed25519 key earlier releases created; see [Changed](#changed).
The first run after upgrading creates the new keys and authorizes them. With
`strict_ssh_keys` on, the default, it then removes the old Ed25519 keys from the
`authorized_keys` files the collection manages. It also tags every
`authorized_keys` entry the collection manages and adds the host keys each
host's `sshd` presents to `known_hosts`. That run reports changes, and the runs
after it report none. The old key files stay on each host.

`backup_repo_user` is the Ansible login user by default. If that user already
has a key at `~/.ssh/id_ecdsa`, such as a 256-bit key `ssh-keygen` made by
default, the first run replaces it with a 384-bit key while `strict_ssh_keys`
is on, and the old private key is lost. Set `strict_ssh_keys: false` before
upgrading to have the run stop instead, and then follow
[SSH Key Already Exists](../troubleshooting/backup.md#ssh-key-already-exists).

To keep the Ed25519 keys, set `ssh_key_type: ed25519` under `all` before
upgrading. The first run still tags the existing entries and adds host keys,
but creates and removes no keys.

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

- In SSH mode, the SSH key `init_server` creates for the `postgres` user and
  for `backup_repo_user` is now ECDSA P-384 by default, as current NSA
  guidance names P-384 and RSA-3072 or larger, and not Curve25519, for
  classical algorithms. See
  [Backup Configuration](../configuration/backup.md#ssh_key_type) and
  [Upgrading from v2.3.0](#upgrading-from-v230). (#89)

    - The new `ssh_key_type` parameter is `ecdsa`, `rsa` or `ed25519`, and
      the new `ssh_key_bits` parameter sets the size: 384 by default for
      ECDSA and 4096 for RSA. `init_server` refuses an ECDSA size other than
      256, 384 or 521, and an RSA size below 3072.
    - Each `authorized_keys` entry the collection adds now carries the
      comment `pgedge-ansible:<host>`, naming the inventory host whose key it
      is. A key that two hosts hold has one entry, named for the first of
      them.
    - The new `strict_ssh_keys` parameter, on by default, removes keys the
      collection authorized and has since replaced. It finds them by that
      comment, and finds the Ed25519 keys of earlier releases by the contents
      of `~/.ssh/id_ed25519.pub`. Since earlier releases added no comment, an
      entry holding one of those keys is removed whatever its comment, even
      one the site added itself. Entries for any other key that the
      collection did not add are not touched.
    - With `strict_ssh_keys` on, `init_server` replaces a key already at
      `~/.ssh/id_<ssh_key_type>` that is of another type or size, and that
      private key is lost. With it off, `init_server` stops on that host
      before it changes the key and says how to proceed: use the existing key
      by setting `ssh_key_bits` for that host, use another type, move the key
      aside, or turn `strict_ssh_keys` on. A key protected by a passphrase is never
      replaced.
    - The collection now requires `community.crypto` 2.13.0 or later, the
      first release whose `openssh_keypair` creates a missing key while
      refusing to replace an existing one.

### Fixed

- In SSH mode, a backup server and the pgEdge nodes it serves now record in
  `known_hosts` the SSH host keys the other's `sshd` presents, of any type,
  not only its Ed25519 key. `init_server` reads them on each host with
  `sshd -T`. A site that disabled Ed25519 host keys in `sshd` had a
  repository that could not connect: where the key file remained, the
  deployment recorded a key `sshd` never offered, and where it did not, the
  scan for one returned nothing. A `backup_host` outside the inventory is
  scanned for every key type. Each host records only the types its own `ssh`
  client accepts, as `ssh -G` reports them, since `ssh` removes a key of a
  type it refuses from `known_hosts` after connecting, and the next run would
  add it back. The run stops if a host has no key of a type the client
  accepts. See [SSH Host Keys](../configuration/backup.md#ssh-host-keys). (#89)
