# PgBackRest Issues

This page covers backup and recovery issues.

## Initial Backup Fails

**Symptom:** The stanza-create command or first full backup fails.

**Solution:** Verify that Postgres is running and test the backup
configuration:

```bash
sudo -u postgres pgbackrest --stanza=pgedge-demo-1 check
sudo -u postgres pgbackrest --stanza=pgedge-demo-1 backup --type=full
```

Review the PgBackRest logs for details:

```bash
sudo tail -f /var/log/pgbackrest/*.log
```

## SSH Backup Connection Fails

**Symptom:** PgBackRest cannot connect to the backup server over SSH.

**Solution:** Test SSH connectivity as the `postgres` user:

```bash
sudo -u postgres ssh backup-server
```

Verify that the public key in `~postgres/.ssh/id_<ssh_key_type>.pub` on the
Postgres node, `id_ecdsa.pub` by default, appears in the `authorized_keys` file
on the backup server. The collection's entry ends with the comment
`pgedge-ansible:<node>`.

If the connection fails with `Host key verification failed`, compare the host
key types `sshd` offers with the ones in the user's `known_hosts`:

```bash
ssh-keyscan backup-server
sudo -u postgres ssh-keygen -F backup-server
```

The deployment records the host keys `sshd` presents when the playbook runs.
Run the playbook again after changing the host keys `sshd` offers.

## SSH Key Already Exists

**Symptom:** In SSH mode, `init_server` stops with a message that a host
already has an SSH key for a user at `~/.ssh/id_<ssh_key_type>`.

**Cause:** The user already has a key at the path where `init_server` creates
one, and the collection will not replace it. This is usually
`backup_repo_user` on a backup server, which is the Ansible login user by
default and may have keys of its own. With `strict_ssh_keys` off, a key of
another type or size is not replaced. A key that cannot be read without a
passphrase, or at all, is never replaced. The run stops on that host before it
changes the key, which stays as it is.

**Solution:** Choose one of the following, setting the variable for that host
alone in the inventory:

- Use the existing key. If it is of the requested type and of a size the
  collection accepts, set `ssh_key_bits` to its size, as the message
  suggests. An ECDSA key of 256, 384 or 521 bits, or an RSA key of at least
  3072 bits, qualifies.

    ```yaml
    backup-1:
      ssh_key_bits: 256
    ```

- Use a key of another type. Set `ssh_key_type` to a type whose key file
  the user does not have, and `init_server` creates that key beside the
  existing one, which it leaves alone. This is the choice for a key that is
  too small or protected by a passphrase.

    ```yaml
    backup-1:
      ssh_key_type: ed25519
    ```

- Move the existing key aside. Rename the key and its `.pub` file, and
  `init_server` creates a new key at that path. Anything that still uses the
  old key must then name it, with `IdentityFile` in the user's SSH
  configuration.
- Turn `strict_ssh_keys` on, which lets the collection replace the key. The
  existing private key is lost. This does not apply to a key protected by a
  passphrase.

To avoid this on a new cluster, set `backup_repo_user` to a dedicated account
that has no SSH keys of its own. On a deployed cluster that also changes who
owns the repository, so it is not a quick way to get past the error.

## S3 Connection Fails

**Symptom:** PgBackRest cannot connect to the S3 backup repository.

**Solution:** Verify the S3 credentials and bucket access:

```bash
aws s3 ls s3://bucket-name --region us-west-2
```

Confirm network connectivity to the S3 endpoint and that the IAM policy
grants the required permissions.

## Backup User Cannot Authenticate

**Symptom:** The backup user fails to authenticate to Postgres.

**Solution:** Confirm that the backup user exists and has the correct
privileges:

```bash
sudo -u postgres psql -c "\du backrest"
```

Verify that `pg_hba.conf` includes an entry for the backup user and that the
`backup_password` in the inventory matches the user's password.
