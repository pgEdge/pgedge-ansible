#!/bin/bash
# Run the deployment playbook asking for SSH keys of another size, with
# strict_ssh_keys off, and fail unless init_server refuses to replace the keys
# the deployment created. Run after a deployment in SSH mode has finished,
# against the same inventory, and before an idempotence check, which then
# shows the refused run left nothing changed.
#
#   tests/check-ssh-key-refusal.sh <inventory> <deployment-playbook> [args...]
#
# The deployment gave every user a 384-bit ECDSA key. Asking for 521 bits
# without strict_ssh_keys must stop the run before any key is replaced, with a
# message that names the key it found and offers to use it as it is.
#
# Any further arguments -- --private-key, -e ... -- are passed through, and the
# two settings this check is about are given after them, so they win.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

INVENTORY="${1:-}"
DEPLOY_PLAYBOOK="${2:-}"

if [ -z "$INVENTORY" ] || [ -z "$DEPLOY_PLAYBOOK" ]; then
  echo "Usage: $0 <inventory> <deployment-playbook> [ansible-playbook args...]"
  exit 1
fi

shift 2

if OUTPUT=$(ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" \
  ansible-playbook \
  "$DEPLOY_PLAYBOOK" \
  -i "$INVENTORY" \
  "$@" \
  -e ssh_key_bits=521 \
  -e strict_ssh_keys=false 2>&1); then
  echo "$OUTPUT"
  echo ""
  echo "ERROR: the run asking for 521-bit SSH keys with strict_ssh_keys off"
  echo "       succeeded. init_server should have refused to replace the"
  echo "       384-bit keys the deployment created."
  exit 1
fi

# Ansible folds long messages across lines in its output; compare on one.
FLAT=$(tr -s ' \n' ' ' <<<"$OUTPUT")

for pattern in \
  "already has an SSH key for the user postgres" \
  "ECDSA, 384 bits. ssh_key_type and ssh_key_bits ask for ECDSA, 521 bits." \
  "strict_ssh_keys is off, so it is not replaced." \
  "set ssh_key_bits: 384 for this host"; do
  if ! grep -qF -- "$pattern" <<<"$FLAT"; then
    echo "$OUTPUT"
    echo ""
    echo "ERROR: the run failed, but without \"$pattern\"."
    exit 1
  fi
done

grep -E 'fatal:' <<<"$OUTPUT" | head -n 3 || true
echo ""
echo "    init_server refused to replace the existing SSH keys, as it should."
