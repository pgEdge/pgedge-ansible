# setup_patroni

The `setup_patroni` role configures and starts Patroni for high availability
Postgres cluster management. The role generates the Patroni configuration file
with connection details for the distributed configuration store and Postgres
settings, then orchestrates the startup sequence to ensure proper cluster
formation.

The role performs the following tasks on inventory hosts:

- Generate TLS certificates for communicating with etcd, when the cluster uses
  an etcd store.
- Install the replica method that restores from the backup repository, when
  `patroni_replica_from_backup` is enabled and a backup repository is
  configured.
- Install the bootstrap and replica method that creates a Debian cluster, on
  Debian-based systems.
- Generate the `patroni.yaml` configuration file from a template.
- Disable the native Postgres systemd service so Patroni takes control.
- Start Patroni on the primary node first, then on all replica nodes.
- Wait for the cluster to reach a running state before proceeding.
- Bring the Postgres parameters in the zone's configuration store up to date
  with the inventory's `pg_parameters` and the collection's defaults, removing
  any parameter the configuration no longer names.
- Restart, with `patronictl restart`, each member that Patroni reports as
  waiting on a restart: one member at a time, replicas before the leader, and
  then any replica the leader's restart left waiting, which is what lowering a
  parameter such as `max_worker_processes` does. When `pg_allow_restart` is
  `false`, report those members instead.
- Restart the primary once after Patroni first takes it over, whatever
  `pg_allow_restart` says, so that a new zone starts with its full
  configuration.

## Role Dependencies

This role requires the following roles for normal operation:

- `role_config` provides shared configuration variables to the role.
- `install_patroni` installs Patroni packages and creates the config directory.
- `setup_etcd` starts the etcd cluster for distributed consensus, and is
  required only when `patroni_dcs.type` is `etcd` or `etcd3`.
- `setup_postgres` initializes Postgres instances.

## When to Use

Execute this role on all pgedge hosts in high availability configurations
after setting up etcd and Postgres, when using the collection to manage
etcd directly.

In the following example, the playbook invokes the role after etcd and
Postgres setup:

```yaml
- hosts: pgedge
  collections:
    - pgedge.platform
  roles:
    - setup_postgres
    - setup_etcd
    - setup_patroni
```

## Configuration

This role uses the following parameters from the inventory file:

| Parameter | Use Case |
|-----------|----------|
| `custom_hba_rules` | Additional rules applied to `pg_hba.conf` on all nodes. |
| `db_names` | Databases to configure for the cluster. |
| `pg_port` | Postgres port for client connections. |
| `pg_data` | Postgres data directory path. |
| `pg_path` | Postgres binary directory path. |
| `pg_home` | Home directory for the postgres OS user. |
| `backup_user` | Backup user for pg_hba.conf rules. |
| `db_user` | Admin database user. |
| `db_password` | Password for the admin database user. |
| `pgedge_user` | pgEdge user for node-to-node Spock connections. |
| `replication_user` | User for Patroni streaming replication. |
| `replication_password` | Password for the replication user. |
| `patroni_tls_dir` | Directory for Patroni TLS certificate files. |
| `patroni_dcs` | Distributed configuration store type and connection settings. |
| `patroni_namespace` | Key prefix Patroni uses within the store. Set one per zone when a single store spans zones and the prefix is what must differ. |
| `patroni_replica_from_backup` | Rebuild replicas with a PgBackRest delta restore before cloning from the leader. |
| `patroni_scope` | Cluster name Patroni uses within the store. Set one per zone when a single store spans zones. |
| `pg_parameters` | Postgres configuration parameters, kept in the zone's configuration store. |
| `pg_allow_restart` | Restart members when a changed parameter needs it. |
| `synchronous_mode` | Enable synchronous replication mode. |
| `synchronous_mode_strict` | Require a synchronous replica for all commits. |
| `tls_validity_days` | Number of days TLS certificates remain valid. |

See the [Configuration Reference](../configuration.md) for descriptions and
defaults.

## How It Works

The role configures Patroni and orchestrates cluster formation.

### Patroni Configuration

The role performs the following steps:

1. Copy the CA certificate from `{{ etcd_tls_dir }}` and generate a Patroni
   client key and certificate for communicating with etcd. The role skips this
   step when `patroni_dcs.type` names a store other than `etcd` or `etcd3`,
   because an external store supplies its own credentials.
2. Generate the Patroni configuration file. On RHEL systems the file is named
   `patroni.yml`; on Debian systems the file is named
   `{{ pg_version }}-{{ cluster_name }}.yml`. Both files are stored in
   `/etc/patroni/`. On a zone that is already running, the worker and slot
   pools never shrink beneath what its leader uses; see
   [Sizing Floor](role_config.md#sizing-floor).
3. Disable the native Postgres systemd service so Patroni has exclusive control
   of the Postgres lifecycle.
4. Start Patroni on the designated primary node and wait for the cluster
   primary to become available.
5. Start Patroni on all replica nodes. Patroni rebuilds each replica from the
   primary using streaming replication.
6. Reload Patroni on any node where it was already running and the
   configuration file changed. Patroni reads the file only when it starts or
   reloads, and the file's local settings, such as the `pg_hba` rules, never
   pass through the zone's configuration store. The reload has Patroni
   rewrite `pg_hba.conf` and reload Postgres, so a database added to
   `db_names` is open to the other zones' subscriptions. When
   `monitoring_enabled` is set, the `pg_hba` rules also admit the
   `monitor_user` account over the socket by peer authentication, for the
   Prometheus exporters.
7. Wait for the zone's leader to reach a running state (up to 30 retries with
   a 10-second delay between attempts). The leader is whichever node Patroni
   reports, which after a failover is not the zone's first node.
8. Restart Postgres through Patroni to apply settings and clear the
   "Pending Restart" flag.

### Postgres Settings Managed by Patroni

Patroni configures PostgreSQL with the following settings for Spock
compatibility:

- WAL level set to `logical`.
- Shared preload libraries set to `pg_stat_statements`, `snowflake`, and
  `spock`.
- DDL replication enabled via Spock.
- Spock replication slots excluded from Patroni slot management to prevent
  conflicts.

!!! info "Configuration Management"
    Patroni manages most Postgres configuration and may overwrite direct edits
    to `postgresql.conf`. Use `patronictl` for cluster-wide setting changes.

!!! warning "pg_hba.conf"
    Patroni manages `pg_hba.conf` and will overwrite manual changes. Use
    `custom_hba_rules` in the inventory to add custom authentication rules.

## Usage Examples

In the following example, the playbook deploys an HA cluster with synchronous
replication enabled:

```yaml
- hosts: pgedge
  collections:
    - pgedge.platform
  vars:
    is_ha_cluster: true
    synchronous_mode: true
    synchronous_mode_strict: true
  roles:
    - setup_patroni
```

In the following example, the playbook adds custom `pg_hba.conf` rules through
the Patroni configuration:

```yaml
- hosts: pgedge
  collections:
    - pgedge.platform
  vars:
    is_ha_cluster: true
    custom_hba_rules:
      - contype: hostssl
        users: app_user
        databases: production
        source: 10.0.0.0/8
        method: scram-sha-256
  roles:
    - setup_patroni
```

## Artifacts

This role generates the following files on inventory hosts:

| File | New / Modified | Explanation |
|------|----------------|-------------|
| `/etc/patroni/patroni.yml` (RHEL) | New | Patroni configuration file with cluster settings and Postgres parameters. |
| `/etc/patroni/{{ pg_version }}-{{ cluster_name }}.yml` (Debian) | New | Patroni configuration file on Debian systems. |
| `{{ patroni_tls_dir }}/ca.crt` | New | Certificate authority for validating etcd server certificates. Created for etcd stores only. |
| `{{ patroni_tls_dir }}/patroni.key` | New | Private key for encrypting traffic to etcd. Created for etcd stores only. |
| `{{ patroni_tls_dir }}/patroni.crt` | New | Certificate for communicating with etcd as a client. Created for etcd stores only. |
| `{{ pg_home }}/.patroni_pgpass` | New | Password file for Patroni database connections with mode 600. |
| `/usr/local/bin/patroni_debian_cluster` | New | Bootstrap and replica method that creates the `/etc/postgresql` configuration directory with `pg_createcluster`, and for a replica then clones the leader with `pg_basebackup`. Installed on Debian-based systems only. |
| `/usr/local/bin/patroni_pgbackrest_replica` | New | Replica method that restores from the backup repository when the newest backup can become a replica of the leader, and on Debian then creates the `/etc/postgresql` configuration directory. Installed only when `patroni_replica_from_backup` is enabled and a backup repository is configured. |

## Platform-Specific Behavior

On Debian-based systems, the configuration file is named
`{{ pg_version }}-{{ cluster_name }}.yml`. For example, the default settings
produce a file named `/etc/patroni/17-demo.yml`. On RHEL-based systems, the
configuration file is named `patroni.yml`.

Debian keeps `postgresql.conf` in `/etc/postgresql/<version>/<cluster>`, which
neither `pg_basebackup` nor a PgBackRest restore creates, and Patroni cannot
start a replica without it. Debian replicas are therefore built with
`/usr/local/bin/patroni_debian_cluster`, which creates the directory with
`pg_createcluster` before it clones, and Patroni bootstraps a zone through the
same script. With `patroni_replica_from_backup` enabled, the restore runs
first through `/usr/local/bin/patroni_pgbackrest_replica`, which creates the
directory after restoring, and the clone is the fallback.

The role writes `pg_version` and `cluster_name` into both scripts, so neither
depends on `patroni_scope`. The `pg_createcluster_patroni` and
`pg_clonecluster_patroni` scripts that Debian's Patroni package provides are
not used, because they derive the cluster's name from the scope and create
the wrong cluster when the scope is set per zone.

## Idempotency

This role is idempotent and safe to re-run on a running cluster, including
one whose leaders Patroni has moved off each zone's first node. The role
regenerates the configuration file, reloads Patroni only where the file
changed, and restarts Postgres through `patronictl restart` only where Patroni
reports a restart pending.
