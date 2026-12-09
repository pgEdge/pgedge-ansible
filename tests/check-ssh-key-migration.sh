#!/bin/bash
# Take a deployed SSH-mode cluster from ECDSA keys to Ed25519 keys and back,
# by the routes strict_ssh_keys removes replaced keys by, and fail if a
# replaced key is left authorized. Run after a deployment with backup servers
# has finished, against the same inventory, and before an idempotence check,
# which then shows the cluster settled.
#
#   tests/check-ssh-key-migration.sh <inventory> <deployment-playbook> [args...]
#
# 1. A run with ssh_key_type=ed25519 gives every user an Ed25519 key. The
#    ECDSA entries it replaces carry the collection's marker, and must go.
# 2. The markers are taken off the Ed25519 entries, which leaves them as a
#    cluster deployed by v2.3.0 had them: unmarked Ed25519 keys.
# 3. A run with the defaults goes back to the ECDSA keys, still on each host.
#    The unmarked Ed25519 entries can only be found by the contents of the
#    id_ed25519.pub each host still has, and must go too.
#
# The verification that follows the deployment takes backups over SSH, which
# shows the keys left authorized are the ones that work.
#
# Any further arguments -- --private-key, -e ... -- are passed through.
# REPO_USER names backup_repo_user, the login user unless the inventory sets
# another.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

INVENTORY="${1:-}"
DEPLOY_PLAYBOOK="${2:-}"

if [ -z "$INVENTORY" ] || [ -z "$DEPLOY_PLAYBOOK" ]; then
  echo "Usage: $0 <inventory> <deployment-playbook> [ansible-playbook args...]"
  exit 1
fi

shift 2

REPO_USER="${REPO_USER:-ansible}"

deploy() {
  ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" \
    ANSIBLE_DISPLAY_OK_HOSTS=false \
    ANSIBLE_DISPLAY_SKIPPED_HOSTS=false \
    ansible-playbook "$DEPLOY_PLAYBOOK" -i "$INVENTORY" "$@"
}

# Run a shell snippet as root on the hosts of a pattern. $FILES in it is the
# authorized_keys files the collection manages there: the postgres user's and
# the repository user's, where each exists.
on_hosts() {
  local pattern="$1" snippet="$2"
  ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" \
    ansible "$pattern" -i "$INVENTORY" "${PASS_ARGS[@]}" -b -m shell -a "
      FILES=
      for user in postgres $REPO_USER; do
        home=\$(getent passwd \$user | cut -d: -f6) || continue
        [ -f \"\$home/.ssh/authorized_keys\" ] &&
          FILES=\"\$FILES \$home/.ssh/authorized_keys\"
      done
      $snippet"
}

PASS_ARGS=("$@")

echo "==> Moving every user to an Ed25519 key..."
deploy "$@" -e ssh_key_type=ed25519

echo "==> Checking the replaced ECDSA keys are no longer authorized..."
on_hosts 'pgedge:backup' \
  "! grep -E '^ecdsa-sha2-[^ ]+ [^ ]+ pgedge-ansible:' \$FILES"
on_hosts backup "grep -qE '^ssh-ed25519 [^ ]+ pgedge-ansible:' \$FILES"

echo "==> Taking the markers off the Ed25519 entries, as v2.3.0 left them..."
on_hosts 'pgedge:backup' \
  "sed -i -E 's/^(ssh-ed25519 [^ ]+) pgedge-ansible:[^ ]+\$/\\1/' \$FILES"

echo "==> Moving every user back to its ECDSA key..."
deploy "$@"

echo "==> Checking the old unmarked Ed25519 keys are no longer authorized..."
on_hosts 'pgedge:backup' "! grep -E '^ssh-ed25519 ' \$FILES"
on_hosts backup "grep -qE '^ecdsa-sha2-nistp384 [^ ]+ pgedge-ansible:' \$FILES"

echo ""
echo "    Replaced SSH keys were removed by their marker and by their contents."
