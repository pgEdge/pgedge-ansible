# Role Reference

This page describes each role in the pgEdge Ansible Collection and provides
links to detailed documentation for each role.

## Role Execution Order

Roles must be applied in a specific order to satisfy dependencies. The
following list shows the correct execution sequence:

1. [`init_server`](roles/init_server.md) - Prepares all servers in the
   cluster.
2. [`install_repos`](roles/install_repos.md) - Installs the pgEdge and PGDG
   package repositories.
3. [`install_pgedge`](roles/install_pgedge.md) - Installs pgEdge packages on
   pgEdge nodes.
4. [`install_etcd`](roles/install_etcd.md) - Installs etcd on pgEdge nodes
   (HA only).
5. [`install_patroni`](roles/install_patroni.md) - Installs Patroni on pgEdge
   nodes (HA only).
6. [`install_backrest`](roles/install_backrest.md) - Installs PgBackRest on
   backup-capable nodes.
7. [`install_pgbouncer`](roles/install_pgbouncer.md) - Installs pgBouncer on
   pgEdge nodes (pooled clusters only).
8. [`setup_backrest`](roles/setup_backrest.md) - Writes the PgBackRest
   configuration.
9. [`setup_postgres`](roles/setup_postgres.md) - Initializes PostgreSQL on
   pgEdge nodes.
10. [`setup_etcd`](roles/setup_etcd.md) - Configures and starts etcd (HA only).
11. [`setup_patroni`](roles/setup_patroni.md) - Configures Patroni and starts
    the HA cluster (HA only).
12. [`setup_pgbouncer`](roles/setup_pgbouncer.md) - Configures and starts
    pgBouncer on pooled nodes.
13. [`setup_haproxy`](roles/setup_haproxy.md) - Configures HAProxy on haproxy
    nodes (HA only).
14. [`setup_pgedge`](roles/setup_pgedge.md) - Creates Spock nodes and
    establishes subscriptions.
15. [`finalize_backrest`](roles/finalize_backrest.md) - Initializes the backup
    repository and schedules backups.

`setup_backrest` comes before `setup_postgres`, and therefore before
`setup_patroni`, for two reasons. An HA cluster gets its `archive_command` from
the Patroni configuration, so Postgres starts archiving the moment Patroni
starts it, and a `pgbackrest.conf` written later leaves a window in which every
archive attempt fails. And `setup_postgres` asks the repository whether it
already holds a cluster before it initializes a data directory, which it can
only do once `pgbackrest.conf` names the repository. Nothing `setup_backrest`
does touches Postgres, so it can sit that early.

That question matters when the only thing that survived an outage is the backup
repository. Deploying onto replacement hardware with the original inventory
would otherwise build an empty cluster whose system identifier does not match
the stanza — one that can never archive to its own repository, while appearing
healthy. `setup_postgres` refuses instead and points at the recovery playbook.
The check is skipped during a recovery, where an empty data directory beside a
full repository is exactly what was intended.

`finalize_backrest` is last because everything it does needs a cluster that is up
and wired together. It takes a full backup only when the repository holds no
backup that can restore the cluster running now, so re-running a playbook
against a cluster whose repository already holds such backups adds nothing to it — which matters, because the default retention would
otherwise expire the recovery point the repository already had.

The two pgBouncer roles are the only optional pair in the sequence. Pooling is
opt-in per cluster, so both are gated on `pgbouncer_enabled`; a cluster that
does not pool omits them and is otherwise unchanged. See
[Pooling Configuration](configuration/pooling.md).

[`wipe_cluster`](roles/wipe_cluster.md) is not part of this sequence: it tears
a cluster down so the sequence can run again. Neither is
[`remove_zone`](roles/remove_zone.md), which detaches one zone from a running
cluster so that it can join again from scratch or be retired. A recovery runs
the same sequence with [`recover_postgres`](roles/recover_postgres.md) in place
of `setup_postgres` and stops short of `finalize_backrest` until the result is
committed. It also sets up the backup servers before the pgEdge nodes, since the
restore reads from them, and runs `setup_pgedge` with `pgedge_seed_zone` set to
the restored zone. See [Recovering a Cluster from Backup](recovery.md).

[`update_software`](roles/update_software.md) comes after the whole sequence,
in a play of its own, and does nothing unless a run sets
`permit_software_updates`. It then applies minor updates to the software the
sequence installed, restarting one host at a time.

## Role Categories

The roles in this collection fall into eight categories.

### Configuration Foundation

| Role | Description |
|------|-------------|
| [`role_config`](roles/role_config.md) | Provides shared variables and computed values to all other roles. You do not call this role directly. |

### Server Preparation

| Role | Description |
|------|-------------|
| [`init_server`](roles/init_server.md) | Initializes servers with required packages and system configuration. |
| [`install_repos`](roles/install_repos.md) | Configures the pgEdge and PGDG package repositories. |

### Software Installation

| Role | Description |
|------|-------------|
| [`install_pgedge`](roles/install_pgedge.md) | Installs Postgres with pgEdge extensions. |
| [`install_etcd`](roles/install_etcd.md) | Installs etcd for HA cluster coordination. |
| [`install_patroni`](roles/install_patroni.md) | Installs Patroni for HA management. |
| [`install_backrest`](roles/install_backrest.md) | Installs PgBackRest for backup and restore operations. |
| [`install_pgbouncer`](roles/install_pgbouncer.md) | Installs pgBouncer for connection pooling on pooled nodes. |

### Service Configuration

| Role | Description |
|------|-------------|
| [`setup_postgres`](roles/setup_postgres.md) | Initializes and configures Postgres instances. |
| [`setup_etcd`](roles/setup_etcd.md) | Configures and starts etcd clusters. |
| [`setup_patroni`](roles/setup_patroni.md) | Configures and starts Patroni. |
| [`setup_pgbouncer`](roles/setup_pgbouncer.md) | Configures and starts pgBouncer on pooled nodes. |
| [`setup_haproxy`](roles/setup_haproxy.md) | Installs and configures HAProxy. |
| [`setup_pgedge`](roles/setup_pgedge.md) | Establishes Spock replication between nodes. |
| [`setup_backrest`](roles/setup_backrest.md) | Writes the PgBackRest configuration. |
| [`finalize_backrest`](roles/finalize_backrest.md) | Initializes the backup repository and schedules backups. |

### Recovery

| Role | Description |
|------|-------------|
| [`recover_postgres`](roles/recover_postgres.md) | Builds the cluster's Postgres from a backup, in place of `setup_postgres`. |
| [`wipe_cluster`](roles/wipe_cluster.md) | Tears down every cluster component except the backups, ahead of a redeployment or a recovery. |
| [`remove_zone`](roles/remove_zone.md) | Detaches one zone from a running cluster, clearing it from every other zone and resetting its databases. |

### Maintenance

| Role | Description |
|------|-------------|
| [`update_software`](roles/update_software.md) | Applies minor updates to a deployed cluster's software, restarting one host at a time. |

### ColdFront Tiered Storage

These roles are optional and not part of the numbered execution order
above. `install_lakekeeper` and `setup_lakekeeper` build a dedicated
Lakekeeper host, independent of any pgEdge cluster, after `init_server`
and `install_repos` have run there as on every host. In the `pgedge` play,
`install_coldfront` comes before `setup_postgres`, which preloads
ColdFront's libraries where `coldfront_enabled` is set.
`setup_coldfront_db` creates ColdFront's role, database and extensions
after `setup_postgres`, or `setup_patroni` on an HA cluster, and before
`setup_pgedge`. `setup_coldfront` comes after `setup_pgedge`, once
Lakekeeper is serving. The `sample-playbooks/simple-cluster-coldfront` and
`sample-playbooks/ultra-ha-coldfront` playbooks run all five in that order,
with Lakekeeper in a play for the `lakekeeper` group; the plain
`simple-cluster` and `ultra-ha` playbooks leave ColdFront out.

| Role | Description |
|------|-------------|
| [`install_lakekeeper`](roles/install_lakekeeper.md) | Installs Lakekeeper and the Postgres packages for its catalog. |
| [`setup_lakekeeper`](roles/setup_lakekeeper.md) | Creates Lakekeeper's catalog instance and bootstraps the warehouse. |
| [`install_coldfront`](roles/install_coldfront.md) | Installs the ColdFront tiered-storage extension. |
| [`setup_coldfront_db`](roles/setup_coldfront_db.md) | Creates ColdFront's role, database and extensions. |
| [`setup_coldfront`](roles/setup_coldfront.md) | Configures the ColdFront tiered-storage extension. |

See the [ColdFront Configuration](configuration/coldfront.md) reference
for how these roles fit together.

### AI DBA Workbench

These roles are optional and not part of the numbered execution order above.
`install_ai_dba_workbench` and `setup_ai_dba_workbench` build the pgEdge AI DBA
Workbench on the one host in the `ai_dba_workbench` group, after `init_server`
and `install_repos` have run there as on every host, and after the pgEdge nodes
are built, since `setup_ai_dba_workbench` registers them with the Workbench.
Before that, `setup_ai_dba_workbench_monitor` prepares the nodes, on the
`pgedge` group after `setup_pgedge`, so that every database the Workbench
reads exists by then. It installs the `system_stats` extension, and creates
the role the Workbench monitors the nodes as and the extensions its probes
read. The nodes admit the Workbench host through the rules `setup_postgres`
writes on a simple cluster and `setup_patroni` writes on an HA one, which
`role_config` gives them. The
`sample-playbooks/simple-cluster-ai-dba-workbench` and
`sample-playbooks/ultra-ha-ai-dba-workbench` playbooks run
`setup_ai_dba_workbench_monitor` after `setup_pgedge`, and the other two roles
in a play for the `ai_dba_workbench` group after the pgEdge plays; the plain
`simple-cluster` and `ultra-ha` playbooks leave the Workbench out.

| Role | Description |
|------|-------------|
| [`setup_ai_dba_workbench_monitor`](roles/setup_ai_dba_workbench_monitor.md) | Creates the Workbench's monitoring role, extensions and grants on the pgEdge nodes. |
| [`install_ai_dba_workbench`](roles/install_ai_dba_workbench.md) | Installs the AI DBA Workbench and the Postgres packages for its datastore. |
| [`setup_ai_dba_workbench`](roles/setup_ai_dba_workbench.md) | Configures and starts the Workbench, and registers every pgEdge node with it. |

See the [AI DBA Workbench Configuration](configuration/ai_dba_workbench.md) reference
for how these roles fit together.
