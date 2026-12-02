# install_exporters

The `install_exporters` role installs the Prometheus exporters a host runs when
`monitoring_enabled` is set. No repository the collection uses packages them,
so each exporter comes from its upstream release archive, as etcd does.

The role installs the following exporters:

- `node_exporter` on every host, unless `node_exporter_enabled` is `false`.
- `postgres_exporter` and `sql_exporter` on pgEdge nodes.
- `pgbouncer_exporter` on pgEdge nodes where `pgbouncer_enabled` is set.

The role performs the following tasks on inventory hosts:

- Create the account the exporters run as, named by `monitor_user`.
- Download each exporter's release archive and check it against the release's
  checksum file.
- Unpack the archive into a directory named for the exporter's version.

The role does not start any exporter. The
[`setup_exporters`](setup_exporters.md) role configures and starts them.

## Role Dependencies

This role requires the following role for normal operation:

- `role_config` provides shared configuration variables to the role.

## When to Use

Execute this role on every host of the cluster once the cluster is deployed,
followed by `setup_exporters`. The sample playbooks run both roles in a play of
their own, gated on `monitoring_enabled`.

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
| `monitor_user` | Name the account the exporters run as. |
| `node_exporter_enabled` | Leave `node_exporter` off hosts that run their own. |
| `exporter_install_dir` | Set the directory the releases are unpacked into. |
| `*_exporter_version` | Choose each exporter's release. |
| `*_exporter_base_url` | Download each release from a copy on an isolated network. |

See [Monitoring Configuration](../configuration/monitoring.md) for defaults.

## How It Works

The role installs only the releases a host does not already have.

1. Create the `monitor_user` system account, with no home directory and no
   login shell.
2. Look for each exporter's binary in the directory its configured release
   unpacks to.
3. For each exporter whose release is missing, download the archive into the
   login user's `~/tmp`, checking it against `sha256sums.txt` from the same
   location.
4. Unpack the archive into `exporter_install_dir`, owned by root.

The architecture in the archive's name follows the host's: `amd64` on x86_64
hosts and `arm64` on aarch64 hosts.

## Artifacts

This role creates the following files on inventory hosts:

| File | New / Modified | Explanation |
|------|----------------|-------------|
| `{{ exporter_install_dir }}/<exporter>-<version>.linux-<arch>/` | New | The unpacked release of each exporter. |
| `~/tmp/<exporter>-<version>.linux-<arch>.tar.gz` | New | The downloaded release archive, in the login user's home. |

## Idempotency

This role is idempotent and safe to re-run on inventory hosts. A host that
already has an exporter's configured release downloads nothing.

A changed version is installed beside the release in use.
`setup_exporters` moves the exporter onto it and then removes the old release.
`update_software` does not update the exporters.
