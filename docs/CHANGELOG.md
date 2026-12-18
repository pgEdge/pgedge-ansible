# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Unreleased

The [release notes](release_notes/unreleased.md#changes) describe each change
in full.

### Added

### Changed

### Fixed

## v2.4.0

This release deploys Prometheus exporters across the cluster when
`monitoring_enabled` is set. In SSH mode, `init_server` creates ECDSA P-384
keys by default in place of Ed25519, and `known_hosts` records every host key
type `sshd` presents. The ColdFront roles follow ColdFront 1.0.0. A cluster
running a ColdFront beta stays on v2.3.0; see
[Upgrading from v2.3.0](release_notes/v2.4.0.md#upgrading-from-v230).

The [release notes](release_notes/v2.4.0.md#changes) describe each change
in full.

### Added

- New `install_exporters` and `setup_exporters` roles deploy Prometheus
  exporters when `monitoring_enabled` is set on `all`: `node_exporter` on
  every host, and `postgres_exporter`, `sql_exporter` for Spock and
  `pgbouncer_exporter` on the pgEdge nodes. HAProxy and etcd serve their own
  metrics, and each run lists the cluster's scrape targets. The sample
  playbooks run both roles after `finalize_backrest`. (EE-5)

### Changed

- In SSH mode, `init_server` creates ECDSA P-384 keys by default, in place of
  Ed25519. The new `ssh_key_type` and `ssh_key_bits` parameters choose the
  type and size, and the new `strict_ssh_keys` parameter removes keys the
  collection has replaced from `authorized_keys` and lets `init_server`
  replace an existing key of another type or size; with it off,
  `init_server` stops on such a key instead. Set `ssh_key_type: ed25519` to
  keep the keys of an existing cluster. The collection now requires
  `community.crypto` 2.13.0 or later. (#89)
- `setup_coldfront` writes the connection ColdFront's archiver, partitioner
  and compactor make to the libpq service file
  `/etc/pgedge/coldfront/pg_service.conf`, as the service `coldfront`, and
  their passwords to the password file it names,
  `/etc/pgedge/coldfront/pgpass`. `install_coldfront` adds the `coldfront`
  OS user the files belong to. (#86)
- ColdFront's mesh mode follows ColdFront 1.0.0, so `coldfront.loopback_dsn`
  replaces `coldfront.dblink_self`, `setup_coldfront_db` no longer creates
  `dblink`, and `setup_coldfront` calls `coldfront.ensure_replicated()` on
  every run. Among the tuning defaults, `wal_sender_timeout` (`15s`) replaces
  `wal_receiver_status_interval`, and `coldfront.peer_alive_window_ms`
  defaults to `10000`. `setup_coldfront_db` stops a run where half the
  timeout is not below the window. (#86)
- `init_server` refuses `coldfront_db` in `db_names` outside mesh mode, a
  `coldfront_db` or `db_user` with a line break or with white space at
  either end, a password ColdFront's tools connect with that has a line
  break or white space at its end, and in mesh mode a `db_user` or
  `pgedge_user` of `*`. (#86)

### Fixed

- In SSH mode, `known_hosts` records the SSH host keys the backup server and
  the nodes present, of any type the connecting `ssh` accepts, not only the
  Ed25519 key, so a site that disables Ed25519 host keys can connect. (#89)
- The ColdFront roles work with ColdFront 1.0.0, whose packages create
  neither `/etc/pgedge/coldfront` nor the `coldfront` user, and whose mesh
  mode no longer has the function and the setting the roles used. (#86)
- Running a playbook with `-vvv` no longer prints the passwords the collection
  writes to password files. (#86)
- `install_lakekeeper` installs `procps-ng` (`procps` on Debian and Ubuntu),
  so `setup_lakekeeper` no longer fails on a host without `ps`, such as one
  built from the Rocky Linux 9 container image. (#94)

## v2.3.0

This release applies minor software updates to a deployed cluster: the new
`update_software` role updates one host at a time, and on Ultra-HA never
restarts a zone's primary in place. Rocky Linux 10 joins the validated
platforms. On Debian-based systems, Patroni replicas start with a per-zone
`patroni_scope`, and `init_server` refuses a `cluster_name` with a hyphen.
Hosts deployed by earlier releases keep the systemd lines those releases added;
see [Upgrading from v2.2.0](release_notes/v2.3.0.md#upgrading-from-v220).

The [release notes](release_notes/v2.3.0.md#changes) describe each change
in full.

### Added

- New `update_software` role applies minor updates to a deployed cluster's
  software when a run sets `permit_software_updates`: one node at a time,
  each zone's replicas before its leader, then HAProxy, then pgBackRest
  everywhere at once. The sample playbooks run it last. (#76)

### Changed

- `etcd_version` and `etcd_install_dir` move to `role_config`'s defaults,
  and `etcd_version` defaults to 3.6.17. (#76)
- `spock_version` defaults to `5.0` and is documented as reserved: it will
  name the Spock major version to install, and nothing reads it yet. (#76)
- `init_server` refuses a `cluster_name` that contains a hyphen on
  Debian-based systems, whose `postgresql@` service cannot start such a
  cluster. (EE-41)

### Fixed

- `init_server` writes its systemd settings to drop-in files, so it works on
  Rocky Linux 10, which installs no `logind.conf`, `coredump.conf` or
  `system.conf` in `/etc/systemd/`, and Rocky Linux 10 joins the validated
  platforms. Lines that earlier releases added to those files stay. (#80)
- The end-to-end tests pass the repository client certificate to every
  deployment: the Ultra-HA node-add and switchover steps, both workflows'
  zone-join jobs, and `tests/run-test.sh`, which reads it from
  `PGEDGE_CLIENT_CERT_SRC` and `PGEDGE_CLIENT_KEY_SRC`. (#73)
- Patroni replicas on Debian start when `patroni_scope` is set per zone.
  `setup_patroni` creates Debian clusters through a script of its own instead
  of the Patroni package's, which read the cluster's name out of the scope.
  (EE-41)
- `finalize_backrest` no longer fails on a zone whose timeline is 10 or
  later. It read the timeline's history file under a lowercase hex name.
  (#77)

## v2.2.0

This release lets a running cluster change shape. A zone can join a cluster
that already holds data while the other zones keep taking writes, and the new
`remove_zone` role takes one out again. A node can join a running Ultra-HA
zone, and databases added to `db_names` reach a running cluster. Running the
deployment playbook again against a deployed cluster now changes nothing,
even after Patroni has moved a zone's leader. `install_repos` installs the
client certificate that pgEdge's package repositories now require. Hosts
that install from those repositories need the certificate, and playbooks and
inventories that set different `db_names` on different nodes need changes;
see [Upgrading from v2.1.0](release_notes/v2.2.0.md#upgrading-from-v210).

The [release notes](release_notes/v2.2.0.md#changes) describe each change
in full.

### Added

- A zone can be added to a cluster that already holds data, on simple and
  Ultra-HA clusters, by listing its hosts in the inventory and running the
  deployment playbook with `-e pgedge_join_zones=<zone>`. `setup_pgedge`
  copies every database in `db_names` into the zone from an existing one
  while the other zones keep taking writes, accounts for every write made
  during the copy, and then completes the subscription mesh. A join that
  stops partway resumes when the same command is run again, even after its
  last subscription exists, because the zone records an unfinished join on
  each database until it is done; one that cannot resume releases what it
  held on the other zones. New
  `pgedge_join_wait_minutes` limits the join's waits for bookmarks. (EE-45)
- New `remove_zone` role and `sample-playbooks/remove-zone` playbook detach
  one zone from a running cluster: every other zone drops its subscriptions,
  replication slots, node and progress for the zone, and the zone's own
  subscriptions and databases are dropped when it can be reached, once
  every zone subscribing to it has applied all its writes. (EE-45)
- The end-to-end tests can add zones to a deployed cluster that holds data,
  under a steady trickle of writes on every existing zone, and verify that
  every zone ends with the same rows and no replication conflicts. A new
  `zone-join` job in the Simple Cluster and Ultra-HA workflows runs beside the
  existing one. Its `zone_join` input is `basic` by default, covering joins,
  an interrupted and resumed join, the gate and `remove_zone`, and `full`
  adds every refused join, interruption and AutoDDL during a join. (EE-45)
- A node added to the inventory of an Ultra-HA zone that already runs joins
  the zone when the deployment playbook runs again. Where the collection runs
  etcd, `setup_etcd` adds the node to the zone's etcd cluster as a learner,
  starts it, and promotes it once it has caught up, one node at a time.
  (#67)
- New `zone_primary` task file in `role_config` finds the node running each
  zone's primary, for any role that writes to the zone, and stops the run if
  that node is not in the play or the zone's nodes disagree on it. A built
  zone whose Patroni is stopped everywhere has Patroni started so its members
  elect a leader, rather than taking the first node as primary.
  `finalize_backrest` uses it in place of its own lookup. (EE-44) With
  `zone_primary_read_only`, it never starts Patroni and leaves the primary of
  such a zone, or of one whose Patroni runs without a leader, empty, for
  `remove_zone`. (EE-45)
- New `sizing_floor` task file in `role_config` reads back the worker and
  slot pool sizes each zone was last configured with, and the calculated
  sizes never go below them. (EE-44)
- New `unmanaged_db_names` parameter lists databases the collection does not
  manage, such as one removed from `db_names` and kept replicating, so that
  the worker and slot pools are sized for them as well. `init_server` refuses
  a name listed there and in `db_names` both. (EE-44)
- `init_server` refuses an inventory whose pgEdge nodes list different
  databases in `db_names` or `unmanaged_db_names`. (EE-44)
- `install_repos` installs a client certificate for pgEdge's package
  repositories, given inline in `pgedge_client_cert` and `pgedge_client_key`
  or as files in `pgedge_client_cert_src` and `pgedge_client_key_src`, and
  `pgedge-subscription-manager` enables the repositories with it. Without
  one, the repositories stay disabled and the role warns. (#59)

### Changed

- `setup_pgedge` reads every zone's Spock state before it creates anything,
  and stops a run that would subscribe a zone to a cluster that already holds
  data without copying that data, naming `pgedge_join_zones`. It also stops a
  run whose zones are not one fully subscribed cluster, and recognizes an
  existing subscription by the zone it comes from as well as by its name.
  (EE-45)
- `pgedge_seed_zone` is documented as recovery-only, and a run refuses it
  together with `pgedge_join_zones`. (EE-45)
- The playbook configuration guide states that running the playbooks with
  `--limit` is not supported: every run should cover the whole inventory.
  (EE-45)
- `install_repos` downloads `pgedge-release` and the RPM signing key from
  `downloads.pgedge.com`, which needs no certificate, and installs `openssl`
  on Debian-based systems. (#59)
- The Simple Cluster and Ultra-HA workflows need the
  `PGEDGE_REPO_CLIENT_CRT` and `PGEDGE_REPO_CLIENT_KEY` secrets, and stop
  when either is empty. (#59)

### Fixed

- The worker pool counts the Spock manager in `coldfront_db` where ColdFront
  is enabled outside mesh mode, which it previously missed. (EE-44)
- A database added to `db_names` reaches a running cluster. On Ultra-HA,
  `setup_postgres` and `setup_pgedge` write to each zone's current leader
  rather than its first node, and `setup_patroni` reloads Patroni so the new
  `pg_hba` rules take effect. On a simple cluster, `setup_postgres` reloads
  Postgres when `pg_hba.conf` changes. (EE-44)
- `setup_patroni` no longer times out on a zone whose leader has moved off its
  first node, and `setup_postgres` no longer rewrites the `pg_hba.conf` and
  `postgresql.conf` of a node Patroni manages. (EE-44)
- Removing a database from `db_names` no longer shrinks the calculated worker,
  walsender, slot and origin pools, which now only ever grow unless
  `pg_parameters` sets them. The documentation now lists what a database removed from `db_names` stops
  getting from the collection, and says to retire the database before
  removing its name, since Spock cannot drop a subscription's slot once
  `pg_hba.conf` no longer admits it. (EE-44)
- Running the deployment playbook again on a deployed cluster reports no
  changes, including after Patroni has moved a zone's leader off its first
  node. Tasks that reported a change they did not make now report none, and
  the end-to-end tests run every deployment a second time, once with the
  leaders moved, and fail on any change. In SSH mode, `known_hosts` entries
  come from the gathered host keys rather than an `ssh-keyscan` whose order
  varied between runs. (EE-49)
- A changed `pgedge_password`, `replication_password` or `backup_password`
  replaces the old `.pgpass` entry rather than being added after it, where
  the old entry kept being used. Colons and backslashes in passwords are now
  escaped there. (EE-49)
- On a simple cluster with a backup repository, a second deployment run no
  longer removes the backup server's `pg_hba.conf` rules and adds them back,
  reloading Postgres twice and refusing the backup server in between. (EE-49)
- After a failover, the backup server reads the timeline from the zone's
  primary rather than its first node, so a rerun can no longer take an
  unneeded full backup. The repository checks run on the zone's primary, so a
  replica rebuilt from scratch is no longer mistaken for a new cluster beside
  an existing repository, and Patroni forces a restart only on a zone it is
  bootstrapping. (EE-49)
- `recover_postgres` no longer pauses or aborts replay at WAL written after
  the pools grew past the size the restored node started with. (EE-49)

## v2.1.0

This release adds ColdFront tiered storage, which keeps recent data in native
Postgres partitions and archives older data to Apache Iceberg tables on
S3-compatible storage, to simple and Ultra-HA clusters. It also lets
`install_repos` use a mirror or caching proxy of the pgEdge package
repository, and adds Debian 13, Ubuntu 24.04 and Ubuntu 26.04 to the
compatibility list. Playbooks and inventories written for v2.0.0 need no
changes; see [Upgrading from v2.0.0](release_notes/v2.1.0.md#upgrading-from-v200).

The [release notes](release_notes/v2.1.0.md#changes) describe each change
in full.

### Added

- New `install_coldfront` and `setup_coldfront` roles add ColdFront tiered
  storage to pgEdge Distributed Postgres nodes, and new `install_lakekeeper`
  and `setup_lakekeeper` roles build the Lakekeeper catalog it commits
  through, keeping its warehouse's storage profile up to date. (EE-40)
- New `coldfront_enabled` parameter adds ColdFront's libraries and settings to
  the Postgres configuration. New `lakekeeper_*` and `coldfront_s3_*`
  parameters locate the catalog and the object store. (EE-40)
- `init_server` refuses ColdFront on an HA cluster without mesh mode, without
  a catalog or complete object store settings, or on an unsupported
  `pg_version`, and a Lakekeeper host with the default password or colliding
  ports. (EE-40)
- New `simple-cluster-coldfront` sample playbook and inventory deploy a simple
  cluster with ColdFront, and the end-to-end test can add ColdFront, with a
  ColdFront reconfiguration check. (EE-40)
- New `setup_coldfront_db` role creates ColdFront's role, database and
  extensions before `setup_pgedge`. (EE-40)
- `coldfront_mesh` orders ColdFront's cold-tier commits across every node of a
  Spock cluster. `init_server` refuses it unless `db_names` lists
  `coldfront_db`. (EE-40)
- ColdFront's tuning settings, `coldfront.iceberg_async_parquet`,
  `coldfront.peer_alive_window_ms` and `wal_receiver_status_interval`, are
  defaults `pg_parameters` may override. (EE-40)
- The simple-cluster end-to-end test can run ColdFront in mesh mode. (EE-40)
- ColdFront runs on HA clusters in mesh mode. `setup_coldfront` runs its SQL
  on each zone's leader, and each replica writes its own DuckDB secret.
  (EE-40)
- New `ultra-ha-coldfront` sample playbook and inventory deploy an Ultra-HA
  cluster with ColdFront in mesh mode, and the end-to-end test can add
  ColdFront. (EE-40)
- New `repo_url`, `repo_layout` and `repo_gpg_key` parameters point
  `install_repos` at a mirror or caching proxy of the site's own, in the
  pgEdge servers' layout or that of a proposed pgEdge mirror procedure, in
  place of the `pgedge-release` package. `init_server` refuses settings the role would
  otherwise ignore. (EE-43)

### Changed

- The collection tarball no longer includes `galaxy.template.yml`, the
  `Makefile` or `mkdocs.yml`, which an installed collection does not use.
  (EE-48)

### Fixed

- The configuration reference gives the Debian defaults of `pg_data`,
  `pg_config_dir`, `pg_service_name` and `patroni_service_name` as named after
  `cluster_name`, as the collection sets them, rather than after `main`, and
  names the RHEL Postgres service `pgedge-postgres-VERSION`.
- The compatibility list names Debian 13, Ubuntu 24.04 and Ubuntu 26.04,
  each validated by an end-to-end run, and drops Ubuntu 25.04. The test
  harness takes them as `debian13`, `ubuntu2404` and `ubuntu2604`. (EE-47)
- The end-to-end tests install the client host's psql from PGDG, at the
  release `client_pg_version` names, rather than whatever its distribution
  ships, and build the Rocky Linux 9 hosts from Rocky's current image rather
  than a stale 9.3. (EE-47)
- The `install_repos` documentation names the Debian keyring the role
  installs, `pgedge-rsa.gpg`, and the repository troubleshooting page fetches
  the signing key from the current pgEdge servers. (EE-43)

## v2.0.0

This release adds recovery of an existing cluster from its pgBackRest
repository, and reworks when the collection takes a backup so that redeploying a
cluster can never discard the recovery point its repository was holding.

**Playbooks written for v1.1.0 need changes.** A playbook without the new
`finalize_backrest` role deploys without errors but sets up no backups, and an
HA cluster deployed that way fills its disk with unarchived WAL.
`backup_repo_cipher` is now required, so the next run against an existing
cluster stops in `init_server` until it is set. See
[Upgrading from v1.1.0](release_notes/v2.0.0.md#upgrading-from-v110) before
upgrading.

The [release notes](release_notes/v2.0.0.md#changes) describe each change
in full.

### Added

- New `wipe_cluster` and `recover_postgres` roles, and the
  `sample-playbooks/wipe-cluster/` and `sample-playbooks/ultra-ha-recover/`
  playbooks, rebuild an HA cluster from its pgBackRest repositories, optionally
  to a point in time, and commit the result once it is right. See
  [Recovering a Cluster from Backup](recovery.md). (EE-39)
- New `pgedge_seed_zone` parameter has `setup_pgedge` fill empty zones from one
  that holds the cluster's data. (EE-39)
- New `finalize_backrest` role creates the backup user, stanza, first backup and
  cron schedule at the end of a deployment. (EE-39)
- A repository identity check stops a deployment that would build an empty
  cluster beside a repository holding a different one. (EE-39)
- New `patroni_replica_from_backup` parameter rebuilds replicas with a
  pgBackRest delta restore. (EE-39)
- New `etcd_ca_cert` and `etcd_ca_key` parameters supply the etcd certificate
  authority from Ansible Vault. (EE-39)
- New render, recovery and backup checks in the test suite. (EE-39)
- New `etcd_auto_compaction_mode`, `etcd_auto_compaction_retention` and
  `etcd_quota_backend_bytes` parameters. etcd now compacts key history older
  than an hour, where before it kept every revision until it reached its quota
  and stopped accepting writes. (EE-42)
- New etcd reconfiguration check in the test suite. (EE-42)
- New `uri_style`, `storage_ca_file`, `storage_port` and `storage_verify_tls`
  keys in `backup_repo_params` for S3-compatible stores such as MinIO. (EE-39)
- `init_server` validates S3 repository settings and refuses a backup server in
  an S3 zone. (EE-39)
- New `pg_parameters` parameter sets Postgres configuration parameters on simple
  and Ultra-HA clusters. It merges `shared_preload_libraries` with the
  collection's libraries and rejects parameters the collection controls.
  (EE-35)
- New `pg_allow_restart` parameter controls whether a run restarts Postgres to
  apply parameters that need a restart. (EE-35)
- New Postgres reconfiguration check in the test suite. (EE-35)
- `init_server` refuses `pg_parameters` that set a worker, slot, walsender or
  origin limit below what the cluster needs. (EE-36)
- Pushing a version tag builds the collection and attaches it, with a signed
  build provenance attestation, to a draft GitHub release. (EE-46)

### Changed

- `setup_etcd` applies a changed configuration to a running cluster, restarting
  one etcd member at a time. (EE-42)
- `setup_patroni` keeps the Postgres parameters in each zone's Patroni store up
  to date on every run, and restarts only members with a restart pending,
  replicas first. (EE-35)
- Simple clusters now set `ssl` and `spock.conflict_log_level` the same way
  Ultra-HA clusters do. (EE-35)
- `max_worker_processes`, `max_replication_slots`, `max_wal_senders` and, on
  Postgres 18, `max_active_replication_origins` default to values calculated
  from the zones, `db_names` and standbys, so clusters replicating several
  databases start replicating. Slots and walsenders never go below the previous
  `16`. (EE-36)
- The first backup is taken only when the repository holds none that can
  restore the cluster. (EE-39)
- `setup_backrest` writes files only and runs before `setup_postgres`. (EE-39)
- An HA cluster's archive and restore commands come from the Patroni
  configuration template. (EE-39)
- The Patroni template uses `create_replica_methods`. (EE-39)
- `setup_backrest` refuses to replace a `pgbackrest.conf` that can read the
  stanza with one that cannot. (EE-39)
- `setup_postgres` on Debian recreates a cluster whose configuration outlived
  its data directory, including one named `main`. (EE-39)

### Security

- `backup_repo_cipher` has no default and `init_server` requires it. (EE-39)
- A collection tarball built with `make build` no longer includes private keys
  left in the tree by local runs. (EE-39)
- Running a playbook with `--diff` no longer prints passwords or the repository
  cipher. (EE-39)

### Fixed

- `backup_repo_cipher_type: none` produces a configuration PgBackRest
  accepts. (EE-39)
- A non-HA cluster's `archive_command` no longer reverts to `/bin/true` each
  time `setup_postgres` runs before `finalize_backrest`. (EE-35)
- `backup_repo_user` and `backup_repo_path` no longer become `root` and
  `/home/root` when facts are gathered under `become`. (EE-39)
- S3 repositories get a client configuration. (EE-39)
- A controller without the cluster's etcd certificate authority no longer
  generates a new one. (EE-39)
- `setup_patroni` finds the primary when Postgres listens on a port other than
  5432. (EE-39)
- `make build` rebuilds the tarball when any shipped file changes or is
  deleted. (EE-39)
- `make build` works in a source tree downloaded from GitHub, which has no git
  history, and no longer takes its version from an enclosing repository. (EE-46)

## v1.1.0

This release adds optional pgBouncer connection pooling and support for an
externally managed Patroni configuration store. Both are opt-in: an inventory
that sets neither renders exactly the configuration v1.0.0 did, so existing
clusters upgrade in place.

### Added

- New `patroni_dcs` parameter selects the distributed configuration store
  Patroni uses and passes arbitrary connection settings to it, allowing an
  externally managed store such as Consul or ZooKeeper. Accepted types are
  `etcd3`, `etcd`, `consul`, `zookeeper`, and `exhibitor`. Patroni's
  `kubernetes` type is not accepted, because it discovers the API server from
  a pod environment or a kubeconfig rather than from a configured endpoint,
  and this collection installs Patroni on ordinary hosts. (EE-33)
- `install_patroni` now installs the Patroni client library that matches the
  configured `patroni_dcs` type. (EE-33)
- Ultra-HA end-to-end test now covers an externally managed Consul store in
  addition to the default etcd cluster. (EE-33)
- New `patroni_namespace` parameter sets the key prefix Patroni uses within
  the distributed configuration store, so a store shared by more than one zone
  can give each zone its own prefix. Defaults to `/db/`, which matches the
  previous hardcoded value. (EE-33)
- New `patroni_scope` parameter sets the cluster name Patroni uses within the
  distributed configuration store, so a store shared by more than one zone can
  give each zone its own scope instead of its own namespace prefix, which some
  stores make load-bearing. Defaults to `<pg_version>-<cluster_name>`, which
  matches the previous hardcoded value, and the `patronictl` invocations in
  `setup_patroni` and `setup_backrest` now name the cluster with it. (EE-33)
- `init_server` now asserts that `patroni_dcs.parameters` is present when
  `patroni_dcs.type` names a store the collection does not deploy, so a
  missing key fails before bootstrapping rather than while Patroni is
  configured. (EE-33)
- `role_config` gained a `pg_feature_checks` task file that asks the installed
  PostgreSQL binary which configuration parameters it recognizes.
  `setup_postgres` and `setup_patroni` include it so configuration can be
  gated on parameters that only some releases carry. (EE-34)
- New `install_pgbouncer` and `setup_pgbouncer` roles deploy a pgBouncer
  connection pooler on pgEdge nodes, giving each node a second endpoint on
  `pgbouncer_port` beside PostgreSQL's own. Pooling is opt-in through the new
  `pgbouncer_enabled` parameter, which is cluster-wide the way `is_ha_cluster`
  is: set it on the `pgedge` group and every node pools, leave it unset and
  the cluster renders exactly the configuration it did before. `init_server`
  rejects an inventory whose pgEdge nodes disagree, because a zone that pooled
  only some of its nodes would lose its pooled endpoint on the first failover
  to one of the others.
- Pooled connections authenticate through pgBouncer's `auth_query` rather than
  a maintained password list. `setup_postgres` creates a powerless
  `pgbouncer_auth` role and a `SECURITY DEFINER` lookup wherever the cluster
  pools, so every PostgreSQL role works through the pooled endpoint, including
  roles created after deployment, and a rotated password takes effect
  immediately. The lookup filters on the role's `VALID UNTIL`, so an expired
  password is refused at the pooler instead of being accepted there and failing
  the backend login. Only `pgbouncer_auth_password` is written to disk, and
  `init_server` refuses to deploy a pooled cluster while it is still the
  default.
- The pooler enforces its own client authentication rules, rendered into
  `/etc/pgbouncer/pg_hba.conf` from the same variables that drive the
  PostgreSQL rules. `custom_hba_rules` admits a client to both endpoints; the
  new `pgbouncer_hba_rules` admits it to the pooled endpoint alone.
  `init_server` validates both against the `pg_hba` subset pgBouncer can
  parse, since it skips a line it cannot parse rather than refusing to start.
  `pgbouncer_auth` reaches the pooler over its unix socket only: the rendered
  rules reject it on every address, ahead of the loopback and proxy rules that
  name every role, so the one account that can read stored verifiers is not
  also a network login.
- The pooled endpoint serves TLS from the same certificate PostgreSQL
  presents, staged from the controller rather than read out of `PGDATA` so an
  HA replica does not race Patroni's clone.
  `pgbouncer_client_tls_sslmode` defaults to `allow`, which accepts exactly
  what the direct endpoint accepts today.
- New `pooler_port` parameter fronts the poolers from the proxy layer, the way
  `proxy_port` fronts `pg_port`. Where the cluster pools, `setup_haproxy`
  emits a `pg-pooler` listener on it carrying every node of the zone — the
  same servers as the direct listener, differing only in the port —
  health-checked against Patroni's REST API like the direct listeners, and
  sizes the global connection ceiling to cover it. The existing listeners are
  unchanged, so Spock replication never routes through a pooler. `init_server`
  asserts the ports a host actually binds do not collide: the two proxy-layer
  ports against each other on any HAProxy node, and against `pg_port` and
  `pgbouncer_port` only where HAProxy shares a host with a pgEdge node, since
  that is the only topology where all four bind the same address.
- New documentation for pooling: role pages for both new roles, a Pooling
  Configuration reference, a pgBouncer troubleshooting page, the pooled
  listener and the port model in Proxy Configuration, `pgbouncer_enabled` in
  Inventory Structure, and an opt-in walkthrough in both tutorials.

### Fixed

- Spock replication no longer breaks on PostgreSQL releases carrying the fix
  for CVE-2026-6471, which refuse to load an output plugin that
  `output_plugin_libraries` does not name. Both simple and Ultra-HA clusters
  now set the parameter, and only on releases that recognize it, since earlier
  releases refuse to start when it appears. (EE-34)
- `init_server` now rejects an inventory that gives `proxy_port` the same value
  as `pg_port` on a host that runs HAProxy alongside a pgEdge node, a topology
  the proxy documentation supports. HAProxy could not bind its listener there,
  which surfaced as a service failure well after the playbook had configured
  the node rather than as a validation error before it started.
- `init_server` validations that read a host's own variables now run on the
  hosts that carry them rather than `run_once`. Ansible runs a `run_once` task
  on the first host of the play and evaluates its condition only there, so on an
  inventory that ordered a proxy, backup or client host first, these checks read
  variables that host did not have — reporting a failure against the wrong host,
  or skipping silently and reporting nothing at all. Affected the default
  password check, `pgbouncer_auth_password`, the pooler's TLS mode and HBA rule
  checks, the per-zone node check, the supported-OS check and both DCS checks.
  The two assertions that read the inventory as a whole, and so resolve the same
  from any host, still run once.
- `patroni_config_file` and `patroni_tls_dir` are now recognized by all roles.
- HA failover example in the usage guide now passes the Patroni scope the
  collection actually configures, which has included the PostgreSQL version
  since v1.0.0.
- Patroni replication user now connects to all databases for logical slot
  creation.
- `backup_repo_cipher` default is now properly deterministic.
- PostgreSQL contrib package is now installed explicitly on RHEL systems where
  it may be missing.

## v1.0.0

This release is a major overhaul that revises every role in the collection.
It replaces the pgEdge CLI component with standard RPM and DEB packages from
the pgEdge and PGDG package repositories. All local-user installation
semantics are removed in favor of the standard `postgres` OS user and
system-conventional paths.

**This is a breaking change.** Clusters deployed with v0.1 or v0.2 cannot be
upgraded in place. Re-provision all nodes from scratch before deploying to
production.

### Added

- New `install_repos` role installs the pgEdge and PGDG package repositories
  on each node before any software installation takes place. Add this role to
  all playbooks immediately after `init_server`. (EE-22)
- `custom_hba_rules` parameter accepts a list of custom `pg_hba.conf` rules
  to append to the default rule set.
- `backup_user` and `backup_password` parameters define a dedicated
  PostgreSQL user with `pg_checkpoint` privileges for backup operations.
- `backup_repo_user` parameter specifies the OS user that owns the PgBackRest
  repository in SSH backup mode.
- `proxy_port` parameter allows HAProxy to run on a pgEdge node by setting a
  proxy port separate from the PostgreSQL listen port.
- `pgedge_user` and `pgedge_password` parameters define the internal user
  used for node-to-node Spock connections.
- `tls_validity_days` parameter controls the validity period for generated
  TLS certificates.

### Fixed

- Patroni cluster initialization now waits for the primary to become
  available before performing administrative operations.

### Changed

- Switched to pgEdge distro-specific package repositories; `repo_name`
  default changed from `download` to `release`. (EE-22)
- PostgreSQL, etcd, Patroni, and PgBackRest are now installed from system
  packages rather than downloaded locally. The `install_base` and
  `cluster_path` parameters are removed.
- PostgreSQL now runs as the system `postgres` user. Data and configuration
  directories follow OS conventions: `/var/lib/postgresql/VERSION/main` and
  `/etc/postgresql/VERSION/CLUSTER` on Debian; `/var/lib/pgsql/VERSION/data`
  on RHEL.
- `pg_home`, `pg_path`, `pg_data`, and `pg_config_dir` are now computed
  from `pg_version` and OS family. The `cluster_path`-based path variables
  are removed.
- Default `pg_hba.conf` rules now use a least-privilege model and only
  include entries for known user and database combinations. Custom rules can
  be added via `custom_hba_rules`.
- `init_server` now disables `RemoveIPC` in systemd-logind, creates the
  `postgres` OS user on nodes that require SSH backup access, and validates
  configuration before any other tasks run.
- Updated default etcd version to 3.6.5.
- Spock extension is now always installed at the latest available version.
- Several parameters previously scattered across role defaults are now
  centralized in the `role_config` role.

## v0.2.0

### Added

- Ability to specify additional HAProxy listeners for specific Patroni node types. (EE-9)
- Restart Postgres in setup_patroni role to activate config changes. (EE-13)

### Changed

- Switched to upstream etcd and Patroni releases. (EE-15)
- Set default Spock version to 5.0.
- Set default Postgres version to 17.

## v0.1.0

The "real" release.

### Added

- Ability to specify multiple database names for subscription management. (EE-12)
- Ability to specify exception_behaviour as parameter. (EE-7)
- Can now specify proxy_node to override automatic haproxy zone target. (EE-3)

### Fixed

- Additional retries to circumvent Debian package management locks. (#15)
- replication_user and replication_password actually work now. (EE-14)
- Strip comments from ssh_keyscan output to avoid syntax errors. (#13)
- DDL replication now activates spock.allow_ddl_from_functions. (EE-10)
- Added lock_timeout parameter to all package tasks to avoid failures. (EE-8)
- Added explicit dependency to ansible.utils.ipaddr filter. (EE-1)

### Changed

- Renamed db_name role parameter to db_names to list multiple database names. (EE-12)

## v0.0.2

### Added

- Initial creation and setup roles for pgEdge cluster resources.
