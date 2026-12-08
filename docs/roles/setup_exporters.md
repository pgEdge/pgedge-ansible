# setup_exporters

The `setup_exporters` role configures and starts the Prometheus exporters that
[`install_exporters`](install_exporters.md) installed, and lists the cluster's
metrics endpoints as Prometheus scrape targets.

The role performs the following tasks on inventory hosts:

- Create the Postgres role the database exporters log in as, on each zone's
  primary, and grant it what the exporters read.
- Write each exporter's configuration and systemd service, and start it.
- Remove exporter releases the host no longer runs.
- Print the cluster's scrape targets, record them with `set_stats`, and write
  them to `prometheus_targets_file` on the controller.

## Role Dependencies

This role requires the following role for normal operation:

- `role_config` provides shared configuration variables and the
  `zone_primary` task file to the role.

## When to Use

Execute this role on every host of the cluster after `install_exporters`, once
the cluster is wired together. The Spock exporter's role is granted access in
every database Spock runs in, so `setup_pgedge` has to have run first. The
sample playbooks run it after `finalize_backrest`.

Every pgEdge node has to be in the play, because the role finds each zone's
primary and writes there. Every host has to be in the play for the scrape
targets to list the whole cluster.

In the following example, the playbook installs and starts the exporters on
an Ultra-HA cluster:

```yaml
- hosts: pgedge:haproxy:backup
  collections:
    - pgedge.platform
  roles:
    - role: install_exporters
      when: monitoring_enabled | bool
    - role: setup_exporters
      when: monitoring_enabled | bool
```

## Configuration

This role uses the following parameters from the inventory file:

| Parameter | Use Case |
|-----------|----------|
| `monitoring_enabled` | Gate the role in the sample playbooks. |
| `monitor_user` | Name the exporters' account and their Postgres role. |
| `db_names` | Choose the databases the Spock exporter reads. |
| `*_exporter_port` | Set the port each exporter listens on. |
| `exporter_extra_args` | Add command-line options to an exporter. |
| `exporter_config_dir` | Set the directory for the exporters' configuration. |
| `prometheus_targets_file` | Set where the scrape targets are written, or skip the file. |

See [Monitoring Configuration](../configuration/monitoring.md) for defaults.

## How It Works

### Postgres Role

On each zone's primary, which `role_config`'s `zone_primary` task file finds,
the role does the following:

1. Create the `monitor_user` role with `LOGIN` and no password.
2. Grant the role membership in `pg_monitor`.
3. In every database in `db_names`, grant the role `USAGE` on the `spock`
   schema and `SELECT` on `spock.lag_tracker`, `spock.exception_log` and
   `spock.resolutions`.

Each statement runs with `spock.enable_ddl_replication` off, so that Spock does
not copy the role or its grants to the other zones, which create their own.
Patroni's replicas receive the role from their primary.

### Exporters

For each exporter the host runs, the role does the following:

1. Write the exporter's configuration files into `exporter_config_dir`.
2. Write a systemd service named `pgedge-<exporter>`, for example
   `pgedge-node-exporter`, that runs the configured release.
3. Start the service, or restart it when its configuration or service changed.
4. Remove the directories of the exporter's other releases.

`postgres_exporter` and `sql_exporter` connect over Postgres's socket as
`monitor_user`, and Postgres admits them by peer authentication.
`sql_exporter` connects to each database in `db_names`.
`pgbouncer_exporter` connects over pgBouncer's socket to its admin console as
`monitor_user`. `setup_pgbouncer` names that account in `stats_users` and
admits it by peer authentication, so the exporter can read the console but
cannot reload, pause or stop the pooler. Every exporter runs as `monitor_user`,
and none of them holds a password.

On RHEL-based systems, pgBouncer's package creates its socket directory,
`/run/pgbouncer`, with mode `0700`. The role gives `monitor_user` search
permission on that directory with an ACL entry in a `tmpfiles.d` file, which
systemd applies again at every boot. The entry lets the exporter reach the
socket and the pid file. It does not let the account list the directory.

### Scrape Targets

Each host notes the endpoints it serves: its exporters, Patroni and etcd on an
HA pgEdge node, HAProxy's statistics listener on a proxy host, and Lakekeeper's
metrics port on a Lakekeeper host. The role then gathers the endpoints of
every host in the play into one list in the format of Prometheus's file-based
service discovery. The role publishes nothing when a host in the play has
failed, so a failed run cannot drop that host's endpoints from the list. See
[Scrape Targets](../configuration/monitoring.md#scrape-targets).

## Usage Examples

In the following example, the inventory turns monitoring on and moves
`node_exporter` to another port:

```yaml
all:
  vars:
    monitoring_enabled: true
    node_exporter_port: 9200
```

In the following example, the inventory skips the targets file, as an AWX job
would:

```yaml
all:
  vars:
    monitoring_enabled: true
    prometheus_targets_file: ""
```

## Artifacts

This role creates the following files on inventory hosts:

| File | New / Modified | Explanation |
|------|----------------|-------------|
| `/etc/systemd/system/pgedge-<exporter>.service` | New | The systemd service for each exporter. |
| `{{ exporter_config_dir }}/sql_exporter.yml` | New | The `sql_exporter` configuration, with one target per database. |
| `{{ exporter_config_dir }}/spock.collector.yml` | New | The Spock queries `sql_exporter` runs. |
| `/etc/tmpfiles.d/pgedge-pgbouncer-exporter.conf` | New | On RHEL-based pooled nodes, the ACL entry that lets `monitor_user` reach pgBouncer's socket. |

It also writes the following file on the controller:

| File | New / Modified | Explanation |
|------|----------------|-------------|
| `{{ prometheus_targets_file }}` | New | The cluster's scrape targets. |

## Idempotency

This role is idempotent and safe to re-run on inventory hosts. An exporter is
restarted only when its configuration or service changed, and the Postgres
role and its grants are changed only where they are missing. The role finds
each zone's primary on every run, so a run after Patroni has moved a zone's
leader changes nothing either.

The targets file on the controller is rewritten only when the cluster's
endpoints change. A controller that keeps nothing between runs, such as AWX's,
writes it on every run.
