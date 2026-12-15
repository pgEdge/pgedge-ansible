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

The ColdFront roles now follow ColdFront 1.0.0; see [Changed](#changed). A
cluster where v2.3.0 or an earlier release set up ColdFront runs a beta of
ColdFront, because those releases cannot set up 1.0.0, and ColdFront cannot
bring a beta's database forward. Every beta and 1.0.0 call the extension's
version `1.0`, so `ALTER EXTENSION coldfront UPDATE` changes nothing, and
1.0.0's library calls SQL functions that a beta's database lacks. This
release does not check for such a cluster and cannot update one, so keep it
on v2.3.0, with its ColdFront packages at the beta. `update_software`
updates the `pgedge-` packages on a pgEdge node, ColdFront's among them, in
v2.3.0 as in this release, so leave `permit_software_updates` unset in any
run against that cluster.

Releases v2.1.0 through v2.3.0 wrote the configuration of ColdFront's
archiver, partitioner and compactor to `/etc/pgedge/coldfront/config.yaml`
on each pgEdge node, with `db_password` and the object store's access key
and secret key in it. Each run that changed the file kept the version it
replaced beside it, as `config.yaml.*~`. On RHEL the `pgedge-coldfront`
package of a beta before 1.0.0-beta3 installed the file as a configuration
file, so updating or removing that package renames it
`config.yaml.rpmsave`. This release neither reads nor removes any of these
files, and neither does `wipe_cluster`. Delete them by hand once a host no
longer runs a ColdFront beta. Change any scheduled run of a tool that passes
`--config` with that file to take its connection from the service file
instead, as [Changed](#changed) describes.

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
- [`setup_coldfront`](../roles/setup_coldfront.md) writes the connection
  that ColdFront's archiver, partitioner and compactor make to
  `/etc/pgedge/coldfront/pg_service.conf`, a libpq service file, as the
  service `coldfront`, in place of the `config.yaml` beside it. ColdFront
  1.0.0's tools read the tables they manage, the Iceberg catalog and the
  object-store credential from the server, and take only their connection
  from `--dsn` or from libpq's environment variables. They read a YAML file
  only where `--config` names one, and refuse a run where it disagrees with
  the server, and the compactor reads none. The service file holds no
  password, because its settings apply to every connection a tool opens,
  and in mesh mode the partitioner also connects to each peer, as
  `pgedge_user`, to detach a partition there. It names the password file
  `/etc/pgedge/coldfront/pgpass`, which holds `db_password` and, in mesh
  mode, `pgedge_password`. Run a tool as the `coldfront` OS user, the only
  one that can read the files, with
  `PGSERVICEFILE=/etc/pgedge/coldfront/pg_service.conf` and
  `PGSERVICE=coldfront`; `psql` reads the same two variables. The role
  creates `/etc/pgedge/coldfront`, which ColdFront's packages no longer
  install. (#86)
- [`install_coldfront`](../roles/install_coldfront.md) adds the `coldfront`
  OS user and group, a system account that cannot log in, which ColdFront's
  packages stopped creating in 1.0.0. On a host where an earlier package
  created the account, the role uses that account. (#86)
- ColdFront's mesh mode follows ColdFront 1.0.0:
    - `setup_postgres` writes `coldfront.loopback_dsn`, the Unix-socket
      connection the bakery runs its claims over, in place of
      `coldfront.dblink_self`, which 1.0.0 no longer has.
      `setup_coldfront_db` no longer creates the `dblink` extension, which
      the bakery no longer uses.
    - `setup_coldfront` calls `coldfront.ensure_replicated()`, upstream's
      mesh setup step, in place of `coldfront._ensure_claims_replicated()`
      and its own additions to Spock's `default` replication set. The call
      puts `coldfront.claim_acks` in the `default_insert_only` set and
      ColdFront's other replicated tables in `default`, and publishes in
      `coldfront.peer_slots` the slot of each of the node's subscriptions,
      which a peer's bakery needs before it takes a claim. Upstream asks for
      the call again whenever a node's subscriptions change, so the role
      makes it on every run, on each zone's primary, and reports a change
      only where the replication sets or this node's published slots
      differ after the call.
    - ColdFront 1.0.0 refuses a claim unless half of `wal_sender_timeout` is
      below `coldfront.peer_alive_window_ms`, because an idle peer replies
      only when its walsender asks, every half of that timeout. Among
      ColdFront's tuning defaults, `wal_sender_timeout` of `15s` replaces
      `wal_receiver_status_interval`, which plays no part in 1.0.0, and
      `coldfront.peer_alive_window_ms` defaults to `10000` rather than
      `5000`, the values upstream sets. An inventory that overrides either
      through `pg_parameters` has to keep half the timeout below the
      window. `setup_coldfront_db` reads both from Postgres and stops a
      run where half the timeout is not below the window, rather than
      leave ColdFront to refuse the first cold-tier write.

    The end-to-end tests check both replication sets, the slots each node
    has published, and connections through the tools' service file as the
    `coldfront` OS user, to the node's own database and to each peer as the
    partitioner makes them. (#86)
- `init_server` refuses `coldfront_db` in `db_names` outside mesh mode. That
  puts the database into Spock, and ColdFront 1.0.0 refuses every cold-tier
  write in a database that has Spock unless its bakery is on. (#86)
- `init_server` refuses a `coldfront_db` or `db_user` with a line break or
  with white space at either end, which the tools' service file cannot
  hold, and a `db_password`, or in mesh mode a `pgedge_password`, with a
  line break or with white space at its end, which their password file
  cannot hold. In mesh mode it also refuses a `db_user` or `pgedge_user` of
  `*`. The password file holds an entry for each of them, and libpq and pgx
  use the first entry that matches and treat a user of `*` as any user, so
  that role's password would be sent for the other role's connections.
  (#86)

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
- The ColdFront roles work with ColdFront 1.0.0. Since 1.0.0-beta3,
  ColdFront's packages install nothing under `/etc`, and since 1.0.0 they
  create no `coldfront` user, so `setup_coldfront` stopped on a new
  deployment, unable to write `/etc/pgedge/coldfront/config.yaml`. In mesh
  mode the roles also called `coldfront._ensure_claims_replicated()` and
  set `coldfront.dblink_self`, which 1.0.0-beta3 removed. See
  [Changed](#changed) for what the roles do instead. (#86)
- Running a playbook with `-vvv` no longer prints passwords. The tasks that
  write the `.pgpass` entries for `pgedge_user`, `replication_user` and
  `backup_user` kept the password out of `--diff` output, but a verbose run
  prints each task's arguments, and theirs carry the password. They now set
  `no_log`, which covers ColdFront's password file too, since the same tasks
  write it. (#86)
- `setup_lakekeeper` no longer fails on a Rocky Linux 9 host without
  `procps-ng`. The role restarts Lakekeeper when its environment file is
  newer than the running process, and it found when the process started with
  `ps`. `ps` comes from `procps-ng`, which is in Rocky Linux's core package
  group, so even a minimal install has it, but a host built from the Rocky
  Linux 9 container image does not, and there the deployment stopped with
  `ps: command not found`. It now reads the start time systemd records for
  Lakekeeper's main process. That needs `systemctl show --timestamp=unix`,
  which every supported system has. Rocky Linux 9.0 lacks it, but Rocky Linux
  updates only the current point release of each major version, and 9.0 has had
  no updates since November 2022. Rocky Linux 10 was not affected, because
  `procps-ng` is installed there as a dependency of the packages `init_server`
  installs. [Restarts](../roles/setup_lakekeeper.md#restarts) describes what
  happens if the clock is corrected shortly after a reboot. (#94)
