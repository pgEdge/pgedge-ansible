# Monitoring Configuration

The collection can deploy Prometheus exporters on every host of the cluster,
and turn on the metrics endpoints that HAProxy and etcd serve themselves. The
[`install_exporters`](../roles/install_exporters.md) and
[`setup_exporters`](../roles/setup_exporters.md) roles manage the parameters
described on this page. The collection does not deploy Prometheus itself.

Monitoring is off by default. Set `monitoring_enabled` under `all` in the
inventory, then run the playbook:

```yaml
all:
  vars:
    monitoring_enabled: true
```

The parameter belongs under `all` rather than under `pgedge`. The HAProxy,
backup and Lakekeeper hosts also run an exporter, and `setup_haproxy` and
`setup_etcd` read the parameter to open their own metrics endpoints.

## Metrics Endpoints

With monitoring on, the cluster serves Prometheus metrics at the following
endpoints. Every endpoint serves its metrics at `/metrics`.

| Endpoint | Hosts | Port | Source |
|----------|-------|------|--------|
| node_exporter | Every host | 9100 | Installed by `install_exporters`. |
| postgres_exporter | pgEdge nodes | 9187 | Installed by `install_exporters`. |
| sql_exporter | pgEdge nodes | 9399 | Installed by `install_exporters`; reads Spock. |
| pgbouncer_exporter | Pooled pgEdge nodes | 9127 | Installed by `install_exporters`. |
| Patroni | pgEdge nodes (HA) | 8008 | Patroni's REST API, which always serves metrics. |
| etcd | pgEdge nodes (HA) | 2381 | etcd, through a metrics listener `setup_etcd` adds. |
| HAProxy | HAProxy hosts | 7000 | HAProxy's statistics listener, through its built-in exporter. |
| Lakekeeper | Lakekeeper host | 9000 | Lakekeeper, which always serves metrics. |

Every endpoint listens on all interfaces without authentication, as Patroni's
REST API and HAProxy's statistics page already do. Restrict access to these
ports with a firewall where that matters.

Turning monitoring on in a running cluster restarts some services once. Each
etcd member restarts in turn to open its metrics listener. HAProxy restarts to
read its new configuration, which drops the connections it holds. On a pooled
cluster, pgBouncer restarts to admit `pgbouncer_exporter` to its admin console,
which drops the pooled connections.

## Scrape Targets

Every run that sets up the exporters lists the cluster's endpoints as
Prometheus scrape targets, in the format of Prometheus's
[file-based service discovery](https://prometheus.io/docs/prometheus/latest/configuration/configuration/#file_sd_config).
Each target carries four labels, with the exception of Lakekeeper targets:

| Label | Value |
|-------|-------|
| `cluster` | The cluster's `cluster_name`. |
| `zone` | The host's zone. Empty for Lakekeeper hosts, which do not have a `zone`. |
| `group` | The host's inventory group: `pgedge`, `haproxy`, `backup` or `lakekeeper`. |
| `exporter` | The exporter or service serving the endpoint, as named in the table above. |

The run publishes the list in three ways:

- The run's output shows it, in the task named *Show the cluster's scrape
  targets*.
- The run records it with `set_stats`, as `prometheus_targets`. AWX keeps
  this as the job's artifacts, which a later job in an AWX workflow can read.
- The run writes it on the controller to `prometheus_targets_file`, beside the
  playbook by default.

The run publishes the list only when every host in the play reached this
step. When a host fails earlier in the run, the run stops before publishing,
and the file keeps the last complete list. Without this check, the list would
omit the failed host's endpoints, and Prometheus would stop scraping them.

AWX discards anything a job writes on its controller, so the file is of no use
there. Read the targets from the job output or artifacts instead, and set
`prometheus_targets_file` to an empty string to skip writing it.

The following Prometheus configuration scrapes the cluster from the file:

```yaml
scrape_configs:
  - job_name: pgedge
    file_sd_configs:
      - files:
          - /etc/prometheus/targets/prometheus-targets.json
```

## Postgres and Spock Access

`setup_exporters` creates a Postgres role named `monitor_user` on each zone's
primary, and grants it the following:

- Membership in `pg_monitor`, which covers what `postgres_exporter` reads.
- `USAGE` on the `spock` schema, in every database in `db_names`.
- `SELECT` on `spock.lag_tracker`, `spock.exception_log` and
  `spock.resolutions`, in every database in `db_names`.

Spock 5 grants nothing in its schema to `pg_monitor`, so the role needs the
schema and table grants. `USAGE` on the schema also lets the role call Spock's
management functions, which still check the caller's privileges.

Spock replicates DDL, including `CREATE ROLE` and `GRANT`. Each zone's
primary creates the role and its grants for itself, with replication turned
off for those statements, so no zone receives them from another.

The exporters run as an operating system account with the same name as the
role. A `pg_hba.conf` rule admits that account over Postgres's socket with peer
authentication, so the role has no password. On an HA cluster the rule is part
of the Patroni configuration.

`pgbouncer_exporter` reads pgBouncer's admin console. `setup_pgbouncer` adds
`monitor_user` to the pooler's `stats_users`, which can run `SHOW` commands
and nothing that changes the pooler, and admits it to the console by peer
authentication over pgBouncer's socket. The exporter runs as `monitor_user`
like the others, and needs no password. On RHEL-based systems, `setup_exporters`
gives the account search permission on pgBouncer's `0700` socket directory
with an ACL entry.

Because the exporter does not run as the pooler's account, it reports
`pgbouncer_process_open_fds` only on Linux 6.2 and later. Older kernels let
only the process's own account count its open files. The pooler's other
process metrics are reported on every kernel.

## Spock Metrics

`sql_exporter` reads Spock's state in each database in `db_names`. Each series
carries a `datname` label with the database name. `sql_exporter` also adds
`job="spock"` and `target="<database>"`, which Prometheus stores as
`exported_job` and `target`.

Only a zone's primary reports Spock metrics. A Patroni replica holds a physical
copy of Spock's state, but replicates nothing itself. On a replica, Spock
reports lag that grows without end and every subscription as down.

| Metric | Labels | Description |
|--------|--------|-------------|
| `spock_subscription_replicating` | `subscription_name`, `provider_node`, `status` | 1 when the subscription's status is `replicating`, and 0 otherwise. |
| `spock_slot_lag_bytes` | `slot_name` | WAL the provider holds that the subscriber has not confirmed, in bytes. |
| `spock_slot_active` | `slot_name` | 1 when a subscriber is connected to the replication slot. |
| `spock_lag_tracker_lag_bytes` | `origin_name`, `receiver_name` | Replication lag in bytes, as `spock.lag_tracker` reports it on the subscriber. |
| `spock_lag_tracker_lag_seconds` | `origin_name`, `receiver_name` | Time since the last commit received from the origin, as `spock.lag_tracker` reports it. |
| `spock_lag_tracker_commit_timestamp_seconds` | `origin_name`, `receiver_name` | When the origin committed the last transaction the subscriber received. |
| `spock_exception_log_rows` | | Rows in `spock.exception_log`. |
| `spock_resolutions_last_id` | | The highest ID in `spock.resolutions`. Its rate is the rate of resolved conflicts. |

Alert on `spock_slot_lag_bytes` for replication lag. It grows whenever a
subscriber falls behind or stops. The `spock_lag_tracker_*` metrics change only
when a transaction arrives, so a subscriber that stops receiving keeps
reporting the lag it last had. `spock_lag_tracker_lag_seconds` also grows
while the origin is idle.

`postgres_exporter` and `sql_exporter` keep their connections to Postgres
open. The first scrape after Postgres restarts, as it does on a node whose
Patroni leadership moves, fails on the stale connection: `pg_up` or `up`
reports 0 once, and the exporter reconnects for the next scrape. Give alerts on
those series a `for` duration longer than one scrape interval.

## Turning Monitoring Off

Setting `monitoring_enabled` back to `false` closes the HAProxy and etcd metrics
endpoints and removes the `pg_hba.conf` rule on the next run. The exporters,
their services and the monitoring role remain. Stop and disable the
`pgedge-*-exporter` services to stop the exporters.

## monitoring_enabled

- Type: Boolean
- Default: `false`
- Description: This parameter deploys the exporters and opens the HAProxy and
  etcd metrics endpoints. Set it under `all`.

## monitor_user

- Type: String
- Default: `pgedge_monitor`
- Description: This parameter names the operating system account the
  exporters run as, and the Postgres role they log in as.

## node_exporter_enabled

- Type: Boolean
- Default: `true`
- Description: This parameter installs `node_exporter` on every host. Set it
  to `false` on hosts that already run their own `node_exporter`, which would
  hold the same port.

## exporter_install_dir

- Type: String
- Default: `/usr/local/prometheus`
- Description: This parameter specifies the directory the exporter releases
  are unpacked into. Each release has its own directory, named for its version.

## Exporter Versions

- Type: String
- Description: These parameters specify the release of each exporter.

| Parameter | Default |
|-----------|---------|
| `node_exporter_version` | `1.13.1` |
| `postgres_exporter_version` | `0.21.1` |
| `sql_exporter_version` | `0.24.14` |
| `pgbouncer_exporter_version` | `0.12.1` |

A changed version is installed on the next run, beside the release in use. The
run then restarts the exporter on the new release and removes the old one.
`update_software` does not update the exporters.

## Exporter Download Locations

- Type: String
- Description: These parameters specify where each exporter's release archive
  and its `sha256sums.txt` checksum file are downloaded from. The defaults are
  the exporters' GitHub releases. Point them at a copy of the same files to
  install on a network with no route to GitHub.

| Parameter | Default |
|-----------|---------|
| `node_exporter_base_url` | `https://github.com/prometheus/node_exporter/releases/download/v{{ node_exporter_version }}` |
| `postgres_exporter_base_url` | `https://github.com/prometheus-community/postgres_exporter/releases/download/v{{ postgres_exporter_version }}` |
| `sql_exporter_base_url` | `https://github.com/burningalchemist/sql_exporter/releases/download/{{ sql_exporter_version }}` |
| `pgbouncer_exporter_base_url` | `https://github.com/prometheus-community/pgbouncer_exporter/releases/download/v{{ pgbouncer_exporter_version }}` |

## Exporter Ports

- Type: Integer
- Description: These parameters specify the port each exporter listens on.

| Parameter | Default |
|-----------|---------|
| `node_exporter_port` | `9100` |
| `postgres_exporter_port` | `9187` |
| `sql_exporter_port` | `9399` |
| `pgbouncer_exporter_port` | `9127` |

## etcd_metrics_port

- Type: Integer
- Default: `2381`
- Description: This parameter specifies the port etcd serves its metrics on,
  over plain HTTP. etcd's client port also serves metrics, but only to clients
  that hold a certificate from the cluster's certificate authority.

## exporter_extra_args

- Type: Dictionary
- Default: `{}`
- Description: This parameter adds command-line options to an exporter, keyed
  by the exporter's name. Each entry reaches the exporter as one argument,
  exactly as written, including any spaces, quotes, `$` or `%`. The role
  quotes and escapes each entry for systemd, so do not add shell or systemd
  quoting.

In the following example, the inventory turns on `node_exporter`'s systemd
collector:

```yaml
exporter_extra_args:
  node_exporter:
    - --collector.systemd
```

## exporter_config_dir

- Type: String
- Default: `/etc/prometheus-exporters`
- Description: This parameter specifies the directory for the exporters'
  configuration files.

## prometheus_targets_file

- Type: String
- Default: `{{ playbook_dir }}/prometheus-targets.json`
- Description: This parameter specifies where the run writes the scrape
  targets on the controller. An empty string writes no file.
