#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

usage() {
  echo "Usage: $0 <scenario> <os> [dcs] [backup] [coldfront] [mesh] [repo]"
  echo "       [ai-dba-workbench] [--keep]"
  echo "  scenario: simple-cluster | ultra-ha"
  echo "  os:       debian12 | debian13 | ubuntu2404 | ubuntu2604 | rocky9 | rocky10"
  echo "  dcs:      etcd3 (default) | consul"
  echo "  backup:   ssh (default) | s3 -- the repository; s3 is ultra-ha only"
  echo "  coldfront: add ColdFront and Lakekeeper, in mesh mode on ultra-ha"
  echo "  mesh:     with coldfront, run ColdFront in mesh mode"
  echo "  repo:     repo-upstream | repo-mirror -- install from a repo_url of"
  echo "            the site's own, in that layout, instead of pgEdge's servers"
  echo "  ai-dba-workbench: add a pgEdge AI DBA Workbench host"
  echo "  --keep:   don't tear down containers after test"
  echo ""
  echo "The pgEdge repositories need a client certificate. Point these at its"
  echo "files on this host:"
  echo "  PGEDGE_CLIENT_CERT_SRC  the certificate, leaf then intermediate"
  echo "  PGEDGE_CLIENT_KEY_SRC   its private key"
  exit 1
}

SCENARIO="${1:-}"
OS="${2:-}"
DCS="etcd3"
BACKUP="ssh"
COLDFRONT=false
KEEP=false
MESH=false
REPO_LAYOUT=""
AI_DBA_WORKBENCH=false

# Everything after the OS is recognised by its value, so the DCS and the backup
# type can each be given without the other.
for arg in "${@:3}"; do
  case "$arg" in
    --keep) KEEP=true ;;
    ssh|s3) BACKUP="$arg" ;;
    coldfront) COLDFRONT=true ;;
    mesh) MESH=true ;;
    repo-upstream|repo-mirror) REPO_LAYOUT="${arg#repo-}" ;;
    ai-dba-workbench) AI_DBA_WORKBENCH=true ;;
    *) DCS="$arg" ;;
  esac
done

if [ -z "$SCENARIO" ] || [ -z "$OS" ]; then
  usage
fi

if [ "$MESH" = true ] && [ "$COLDFRONT" = false ]; then
  echo "ERROR: mesh applies only with coldfront"
  exit 1
fi

# No sample playbook deploys both ColdFront and the AI DBA Workbench. The
# workflows layer both onto tests/playbooks instead.
if [ "$COLDFRONT" = true ] && [ "$AI_DBA_WORKBENCH" = true ]; then
  echo "ERROR: no sample playbook deploys coldfront with ai-dba-workbench"
  exit 1
fi

COMPOSE_FILE="$SCRIPT_DIR/compose/${SCENARIO}-${OS}.yml"
INVENTORY="$SCRIPT_DIR/inventories/${SCENARIO}.yml"
# ColdFront and the AI DBA Workbench are optional, so their sample playbooks
# live beside the plain ones rather than inside them.
if [ "$COLDFRONT" = true ]; then
  PLAYBOOK="$PROJECT_DIR/sample-playbooks/${SCENARIO}-coldfront/playbook.yaml"
elif [ "$AI_DBA_WORKBENCH" = true ]; then
  PLAYBOOK="$PROJECT_DIR/sample-playbooks/${SCENARIO}-ai-dba-workbench/playbook.yaml"
else
  PLAYBOOK="$PROJECT_DIR/sample-playbooks/${SCENARIO}/playbook.yaml"
fi
VERIFY_PLAYBOOK="$SCRIPT_DIR/verify/verify-${SCENARIO}.yml"
PROJECT_NAME="pgedge-test-${SCENARIO}-${OS}"

if [ ! -f "$COMPOSE_FILE" ]; then
  echo "ERROR: Compose file not found: $COMPOSE_FILE"
  exit 1
fi

if [ ! -f "$INVENTORY" ]; then
  echo "ERROR: Inventory not found: $INVENTORY"
  exit 1
fi

if [ ! -f "$PLAYBOOK" ]; then
  echo "ERROR: Playbook not found: $PLAYBOOK"
  exit 1
fi

COMPOSE_ARGS=(-f "$COMPOSE_FILE")
EXTRA_VARS=()

if [ "$DCS" != "etcd3" ]; then
  DCS_COMPOSE="$SCRIPT_DIR/compose/dcs-${DCS}.yml"
  DCS_VARS="$SCRIPT_DIR/vars/dcs-${DCS}.yml"

  if [ ! -f "$DCS_COMPOSE" ]; then
    echo "ERROR: DCS compose overlay not found: $DCS_COMPOSE"
    exit 1
  fi

  if [ ! -f "$DCS_VARS" ]; then
    echo "ERROR: DCS variable file not found: $DCS_VARS"
    exit 1
  fi

  COMPOSE_ARGS+=(-f "$DCS_COMPOSE")
  EXTRA_VARS+=(-e "@$DCS_VARS")
  PROJECT_NAME="${PROJECT_NAME}-${DCS}"
fi

# The repository. SSH layers the backup servers onto the inventory; S3 adds the
# MinIO container and the variables pointing at it, and has no backup servers,
# which init_server would refuse in an S3 zone. A scenario without an SSH layer
# deploys no backup servers at all, which is the simple cluster's normal case.
SSH_INVENTORY="$SCRIPT_DIR/inventories/${SCENARIO}-ssh.yml"
INVENTORY_ARGS=(-i "$INVENTORY")

case "$BACKUP" in
  ssh)
    if [ -f "$SSH_INVENTORY" ]; then
      INVENTORY_ARGS+=(-i "$SSH_INVENTORY")
    fi
    ;;
  s3)
    if [ "$SCENARIO" != "ultra-ha" ]; then
      echo "ERROR: an S3 repository is only tested with ultra-ha"
      exit 1
    fi
    COMPOSE_ARGS+=(-f "$SCRIPT_DIR/compose/backup-s3.yml")
    EXTRA_VARS+=(-e "@$SCRIPT_DIR/vars/backup-s3.yml")
    PROJECT_NAME="${PROJECT_NAME}-s3"
    ;;
  *)
    echo "ERROR: unknown backup type: $BACKUP"
    usage
    ;;
esac

# ColdFront. The compose overlay adds the Lakekeeper host, and SeaweedFS for
# the object store. The inventory layer adds the Lakekeeper host,
# coldfront_enabled, and the settings that point both at each other.
# init_server refuses ColdFront on an HA cluster without mesh mode, so the
# Ultra-HA scenario always runs it in mesh mode.
COLDFRONT_INVENTORY="$SCRIPT_DIR/inventories/coldfront.yml"

if [ "$COLDFRONT" = true ]; then
  COMPOSE_ARGS+=(-f "$SCRIPT_DIR/compose/coldfront-${OS}.yml")
  INVENTORY_ARGS+=(-i "$COLDFRONT_INVENTORY")
  PROJECT_NAME="${PROJECT_NAME}-coldfront"
  if [ "$SCENARIO" = "ultra-ha" ]; then
    MESH=true
  fi
fi

# Mesh mode adds the ColdFront database to db_names and turns on
# coldfront_mesh, on top of the ColdFront layer.
if [ "$MESH" = true ]; then
  EXTRA_VARS+=(-e "@$SCRIPT_DIR/vars/coldfront-mesh.yml")
  PROJECT_NAME="${PROJECT_NAME}-mesh"
fi

# A package repository of the site's own. The compose overlay adds a proxy
# that answers in either of install_repos' layouts from pgEdge's own servers,
# and the variables point repo_url at it in the layout asked for.
if [ -n "$REPO_LAYOUT" ]; then
  COMPOSE_ARGS+=(-f "$SCRIPT_DIR/compose/repo-proxy.yml")
  EXTRA_VARS+=(-e "@$SCRIPT_DIR/vars/repo-${REPO_LAYOUT}.yml")
  PROJECT_NAME="${PROJECT_NAME}-repo-${REPO_LAYOUT}"
fi

# The pgEdge AI DBA Workbench. The compose overlay adds its host, and the
# inventory layer puts that host in the ai_dba_workbench group with the
# passwords it needs, which also has setup_ai_dba_workbench_monitor create the
# monitoring role on the nodes.
AI_DBA_WORKBENCH_INVENTORY="$SCRIPT_DIR/inventories/ai-dba-workbench.yml"

if [ "$AI_DBA_WORKBENCH" = true ]; then
  COMPOSE_ARGS+=(-f "$SCRIPT_DIR/compose/ai-dba-workbench-${OS}.yml")
  INVENTORY_ARGS+=(-i "$AI_DBA_WORKBENCH_INVENTORY")
  PROJECT_NAME="${PROJECT_NAME}-ai-dba-workbench"
fi

# The client certificate the pgEdge repositories require, passed as paths, as
# the workflows pass it, so no key material reaches the process arguments.
# Without it install_repos leaves the repositories disabled and the first
# package install fails, well into the run, so stop here instead.
if [ -z "${PGEDGE_CLIENT_CERT_SRC:-}" ] || [ -z "${PGEDGE_CLIENT_KEY_SRC:-}" ]; then
  echo "ERROR: set PGEDGE_CLIENT_CERT_SRC and PGEDGE_CLIENT_KEY_SRC to the"
  echo "       pgEdge repository client certificate and key"
  usage
fi
for cert_file in "$PGEDGE_CLIENT_CERT_SRC" "$PGEDGE_CLIENT_KEY_SRC"; do
  if [ ! -r "$cert_file" ]; then
    echo "ERROR: cannot read $cert_file"
    exit 1
  fi
done
# As a JSON object rather than key=value, which Ansible splits at spaces and
# strips quotation marks from, so any path survives intact.
CERT_VARS="$(python3 -c '
import json, os, sys
print(json.dumps({
    "pgedge_client_cert_src": os.path.realpath(sys.argv[1]),
    "pgedge_client_key_src": os.path.realpath(sys.argv[2]),
}))' "$PGEDGE_CLIENT_CERT_SRC" "$PGEDGE_CLIENT_KEY_SRC")"
EXTRA_VARS+=(-e "$CERT_VARS")

# Set by Step 8b when it stages the etcd authority for the reconfigure run,
# and passed on to Step 10, which re-runs setup_patroni too.
CA_VARS=""
RECONFIGURE_VARS=()

cleanup() {
  if [ -n "$CA_VARS" ]; then
    rm -f "$CA_VARS"
  fi
  if [ "$KEEP" = false ]; then
    echo "==> Tearing down containers..."
    docker compose -p "$PROJECT_NAME" "${COMPOSE_ARGS[@]}" down -v --remove-orphans 2>/dev/null || true
  else
    echo "==> Keeping containers running (use 'docker compose -p $PROJECT_NAME ${COMPOSE_ARGS[*]} down -v' to clean up)"
  fi
}

trap cleanup EXIT

# Step 0: Offline template checks. No containers involved, so run them first:
# they are the only tests that can observe a topology this harness does not
# deploy, in particular a cluster with pgbouncer_enabled unset.
echo "==> Step 0: Checking rendered templates..."
python3 "$SCRIPT_DIR/render/check-haproxy.py"
python3 "$SCRIPT_DIR/render/check-patroni.py"
python3 "$SCRIPT_DIR/render/check-pgbackrest.py"
python3 "$SCRIPT_DIR/render/check-etcd.py"
python3 "$SCRIPT_DIR/render/check-validate.py"
python3 "$SCRIPT_DIR/render/check-repos.py"
python3 "$SCRIPT_DIR/render/check-ai-dba-workbench.py"

# Step 1: Generate SSH keypair and copy to Docker build context
echo "==> Step 1: Ensuring SSH keypair exists..."
mkdir -p "$SCRIPT_DIR/.ssh"
if [ ! -f "$SCRIPT_DIR/.ssh/id_ed25519" ]; then
  ssh-keygen -t ed25519 -f "$SCRIPT_DIR/.ssh/id_ed25519" -N "" -q
  echo "    Generated new SSH keypair"
else
  echo "    Using existing SSH keypair"
fi
cp "$SCRIPT_DIR/.ssh/id_ed25519.pub" "$SCRIPT_DIR/docker/authorized_keys"

# Step 2: Build containers
echo "==> Step 2: Building Docker images..."
docker compose -p "$PROJECT_NAME" "${COMPOSE_ARGS[@]}" build

# Step 3: Start containers
echo "==> Step 3: Starting containers..."
docker compose -p "$PROJECT_NAME" "${COMPOSE_ARGS[@]}" up -d

# Step 4: Wait for SSH
echo "==> Step 4: Waiting for SSH on all containers..."
# Extract IPs from the inventories in use
HOSTS=$(ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" \
  ansible all "${INVENTORY_ARGS[@]}" --list-hosts | tail -n +2)
MAX_WAIT=60

for host in $HOSTS; do
  ELAPSED=0
  while ! ssh -i "$SCRIPT_DIR/.ssh/id_ed25519" \
    -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null \
    -o ConnectTimeout=2 \
    -o BatchMode=yes \
    ansible@"$host" true 2>/dev/null; do
    ELAPSED=$((ELAPSED + 2))
    if [ $ELAPSED -ge $MAX_WAIT ]; then
      echo "ERROR: Timed out waiting for SSH on $host"
      exit 1
    fi
    sleep 2
  done
  echo "    SSH ready on $host"
done

# Step 4b: Wait for the external DCS to elect a leader
if [ "$DCS" = "consul" ]; then
  echo "==> Step 4b: Waiting for Consul to elect a leader..."
  ELAPSED=0
  until [ -n "$(curl -sf http://192.168.6.20:8500/v1/status/leader |
                tr -d '"')" ]; do
    ELAPSED=$((ELAPSED + 2))
    if [ $ELAPSED -ge 60 ]; then
      echo "ERROR: Consul did not elect a leader within 60s"
      exit 1
    fi
    sleep 2
  done
  echo "    Consul leader elected"
fi

# Step 4c: Wait for the object store and hand its CA to the nodes
if [ "$BACKUP" = "s3" ]; then
  echo "==> Step 4c: Preparing the S3 repository..."
  "$SCRIPT_DIR/prepare-s3.sh" "$PROJECT_NAME" "${COMPOSE_ARGS[@]}" -- \
    "${INVENTORY_ARGS[@]}" --private-key "$SCRIPT_DIR/.ssh/id_ed25519"
fi

# Step 4d: Wait for ColdFront's object store bucket
# The compose overlay creates the bucket from a side container, which can
# still be running once every host answers SSH. setup_lakekeeper writes
# to the bucket to prove the warehouse credentials work, and fails
# rather than waits if the bucket is not there yet. Each check gives up
# after 2s, so a filer that accepts the connection but never answers
# cannot keep the loop waiting indefinitely.
if [ "$COLDFRONT" = true ]; then
  FILER=$(sed -n 's/^ *seaweedfs_filer: *//p' "$COLDFRONT_INVENTORY")
  BUCKET=$(sed -n 's/^ *coldfront_s3_bucket: *//p' "$COLDFRONT_INVENTORY")
  echo "==> Step 4d: Waiting for the $BUCKET bucket..."
  ELAPSED=0
  until curl -sf --max-time 2 -o /dev/null "$FILER/buckets/$BUCKET/"; do
    ELAPSED=$((ELAPSED + 2))
    if [ $ELAPSED -ge 60 ]; then
      echo "ERROR: Bucket $BUCKET did not appear within 60s"
      exit 1
    fi
    sleep 2
  done
  echo "    Bucket $BUCKET ready"
fi

# Step 5: Build and install Ansible collection
echo "==> Step 5: Building and installing Ansible collection..."
cd "$PROJECT_DIR"
make clean install

# Step 6: Install Galaxy dependencies
echo "==> Step 6: Installing Galaxy dependencies..."
ansible-galaxy collection install -r "$PROJECT_DIR/galaxy.template.yml" --force 2>/dev/null || \
  echo "    Warning: Some Galaxy dependencies may not have installed"

# Step 7: Run the sample playbook
echo "==> Step 7: Running playbook: $PLAYBOOK"
ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" ansible-playbook \
  "$PLAYBOOK" \
  "${INVENTORY_ARGS[@]}" \
  --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
  "${EXTRA_VARS[@]}" \
  -v

# Step 7b: A second consecutive run of the deployment must change nothing.
echo "==> Step 7b: Checking a second deployment run changes nothing..."
"$SCRIPT_DIR/check-idempotence.sh" \
  "$INVENTORY" \
  "$PLAYBOOK" \
  "${INVENTORY_ARGS[@]:2}" \
  --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
  "${EXTRA_VARS[@]}"

# Step 7b2: Nor must one after a switchover, which leaves each zone's leader
# somewhere other than its first node. The leaders go back afterwards, so the
# steps below see the cluster as deployed.
if [ "$SCENARIO" = "ultra-ha" ]; then
  echo "==> Step 7b2: Checking a deployment run after a switchover changes nothing..."
  move_leaders() {
    ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" ansible-playbook \
      "$SCRIPT_DIR/playbooks/move-leaders.yml" \
      "${INVENTORY_ARGS[@]}" \
      --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
      "${EXTRA_VARS[@]}" \
      -e leaders_to="$1"
  }
  move_leaders second
  "$SCRIPT_DIR/check-idempotence.sh" \
    "$INVENTORY" \
    "$PLAYBOOK" \
    "${INVENTORY_ARGS[@]:2}" \
    --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
    "${EXTRA_VARS[@]}"
  move_leaders first
fi

# Step 7c: Everything was installed from the site's repository, nothing still
# points at pgEdge's own servers, and re-applying install_repos changes nothing.
if [ -n "$REPO_LAYOUT" ]; then
  echo "==> Step 7c: Checking the ${REPO_LAYOUT}-layout repository was used..."
  "$SCRIPT_DIR/check-repo.sh" "$PROJECT_NAME" "${COMPOSE_ARGS[@]}" -- \
    "${INVENTORY_ARGS[@]}" \
    --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
    "${EXTRA_VARS[@]}"
fi

# Step 8: Run verification
if [ -f "$VERIFY_PLAYBOOK" ]; then
  echo "==> Step 8: Running verification playbook..."
  ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" ansible-playbook \
    "$VERIFY_PLAYBOOK" \
    "${INVENTORY_ARGS[@]}" \
    --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
    "${EXTRA_VARS[@]}" \
    -v
else
  echo "==> Step 8: No verification playbook found, skipping"
fi

# Step 8a: ColdFront's own checks, on top of the scenario's.
if [ "$COLDFRONT" = true ]; then
  echo "==> Step 8a: Running the ColdFront verification playbook..."
  ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" ansible-playbook \
    "$SCRIPT_DIR/verify/verify-${SCENARIO}-coldfront.yml" \
    "${INVENTORY_ARGS[@]}" \
    --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
    "${EXTRA_VARS[@]}" \
    -v
fi

# Step 8a2: Minor software updates reach a running cluster. The test makes up
# an update for every host, applies it, and on Ultra-HA moves each zone's leader
# back to its first node; a deployment run with the gate still set must then
# find nothing left to update. Before the steps that run tests/playbooks, which
# stage their certificates beside themselves rather than beside the sample
# playbook, so the deployment run this checks with would replace them.
if [ "$SCENARIO" = "simple-cluster" ] || [ "$SCENARIO" = "ultra-ha" ]; then
  echo "==> Step 8a2: Checking minor software updates are applied..."
  ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" ansible-playbook \
    "$SCRIPT_DIR/playbooks/update-software.yml" \
    "${INVENTORY_ARGS[@]}" \
    --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
    "${EXTRA_VARS[@]}" \
    -v
  "$SCRIPT_DIR/check-idempotence.sh" \
    "$INVENTORY" \
    "$PLAYBOOK" \
    "${INVENTORY_ARGS[@]:2}" \
    --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
    "${EXTRA_VARS[@]}" \
    -e permit_software_updates=true
fi

# Step 8b: Changed Postgres parameters reach a running cluster, through
# postgresql.conf on a simple cluster and Patroni's store on an HA one,
# restarting only the nodes that need it.
#
# On an HA cluster the playbook re-runs setup_patroni, which signs each node's
# etcd client certificate against the authority the deployment staged beside
# its own playbook, in sample-playbooks/<scenario>/tls -- not beside this one.
# Hand the authority over the way an inventory would, as run-recovery-test.sh
# does.
if [ "$SCENARIO" = "simple-cluster" ] || [ "$SCENARIO" = "ultra-ha" ]; then
  echo "==> Step 8b: Checking changed Postgres parameters are applied..."
  CA_DIR="$(dirname "$PLAYBOOK")/tls/etcd"
  if [ "$SCENARIO" = "ultra-ha" ] && [ "$DCS" = "etcd3" ] && \
     [ -f "$CA_DIR/ca.crt" ]; then
    CA_VARS="$(mktemp)"
    python3 - "$CA_DIR" "$CA_VARS" <<'PY'
import json, pathlib, sys
src = pathlib.Path(sys.argv[1])
pathlib.Path(sys.argv[2]).write_text(json.dumps({
    "etcd_ca_cert": (src / "ca.crt").read_text(),
    "etcd_ca_key": (src / "ca.key").read_text(),
}))
PY
    RECONFIGURE_VARS+=(-e "@$CA_VARS")
  fi
  ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" ansible-playbook \
    "$SCRIPT_DIR/playbooks/pg-reconfigure.yml" \
    "${INVENTORY_ARGS[@]}" \
    --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
    "${EXTRA_VARS[@]}" \
    "${RECONFIGURE_VARS[@]}" \
    -v
fi

# Step 8c: Re-applying the ColdFront and Lakekeeper roles changes nothing, and
# ColdFront turned on for a running cluster restarts each node to load it.
if [ "$COLDFRONT" = true ] && [ "$SCENARIO" = "simple-cluster" ]; then
  echo "==> Step 8c: Checking the ColdFront roles on a running cluster..."
  ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" ansible-playbook \
    "$SCRIPT_DIR/playbooks/coldfront-reconfigure.yml" \
    "${INVENTORY_ARGS[@]}" \
    --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
    "${EXTRA_VARS[@]}" \
    -v
fi

# Step 8d: The AI DBA Workbench's own checks, on top of the scenario's.
if [ "$AI_DBA_WORKBENCH" = true ]; then
  echo "==> Step 8d: Running the AI DBA Workbench verification playbook..."
  ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" ansible-playbook \
    "$SCRIPT_DIR/verify/verify-ai-dba-workbench.yml" \
    "${INVENTORY_ARGS[@]}" \
    --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
    "${EXTRA_VARS[@]}" \
    -v
fi

# Step 9: A changed etcd configuration reaches a running cluster by rolling
# restart, without costing any zone its leader.
if [ "$SCENARIO" = "ultra-ha" ] && [ "$DCS" = "etcd3" ]; then
  echo "==> Step 9: Checking a changed etcd configuration is applied..."
  ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" ansible-playbook \
    "$SCRIPT_DIR/playbooks/etcd-reconfigure.yml" \
    "${INVENTORY_ARGS[@]}" \
    --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
    "${EXTRA_VARS[@]}" \
    -v
fi

# Step 10: A database added to db_names reaches a running cluster; on Ultra-HA,
# with each zone's leader first moved off its first node. Not with ColdFront:
# mesh mode sets db_names as an extra variable, which no role variable can
# extend.
# Like Step 8b, setup_patroni signs against the authority staged by the
# deployment.
if [ "$COLDFRONT" = false ]; then
  echo "==> Step 10: Checking a database added to db_names is applied..."
  ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" ansible-playbook \
    "$SCRIPT_DIR/playbooks/db-add.yml" \
    "${INVENTORY_ARGS[@]}" \
    --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
    "${EXTRA_VARS[@]}" \
    "${RECONFIGURE_VARS[@]}" \
    -v
fi

# Step 11: Nodes added to a running zone join it: listed in the inventory,
# with the deployment run again. Their containers were started with the rest and
# left out of the inventory until now. Where the collection runs etcd, one of
# them is first left as a learner an interrupted join would leave, which the
# deployment has to promote before it can add the other. Last, because the
# cluster it leaves has two more nodes in zone 1 than the steps above expect.
# Not with ColdFront or the AI DBA Workbench, whose layers this has not been
# tried with.
if [ "$SCENARIO" = "ultra-ha" ] && [ "$COLDFRONT" = false ] && \
   [ "$AI_DBA_WORKBENCH" = false ]; then
  echo "==> Step 11: Checking nodes added to a zone join it..."
  NODE_ADD_ARGS=(-i "$SCRIPT_DIR/inventories/${SCENARIO}-node-add.yml")
  if [ "$DCS" = "etcd3" ]; then
    ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" ansible-playbook \
      "$SCRIPT_DIR/playbooks/interrupt-node-add.yml" \
      "${INVENTORY_ARGS[@]}" \
      "${NODE_ADD_ARGS[@]}" \
      --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
      "${EXTRA_VARS[@]}" \
      -v
  fi
  ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" ansible-playbook \
    "$PLAYBOOK" \
    "${INVENTORY_ARGS[@]}" \
    "${NODE_ADD_ARGS[@]}" \
    --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
    "${EXTRA_VARS[@]}" \
    -v
  ANSIBLE_CONFIG="$SCRIPT_DIR/ansible.cfg" ansible-playbook \
    "$SCRIPT_DIR/verify/verify-node-add.yml" \
    "${INVENTORY_ARGS[@]}" \
    "${NODE_ADD_ARGS[@]}" \
    --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
    "${EXTRA_VARS[@]}" \
    -v
  echo "==> Step 11b: Checking a deployment run after adding the nodes changes nothing..."
  "$SCRIPT_DIR/check-idempotence.sh" \
    "$INVENTORY" \
    "$PLAYBOOK" \
    "${INVENTORY_ARGS[@]:2}" \
    "${NODE_ADD_ARGS[@]}" \
    --private-key "$SCRIPT_DIR/.ssh/id_ed25519" \
    "${EXTRA_VARS[@]}"
fi

echo ""
echo "========================================="
echo "  TEST PASSED: ${SCENARIO} on ${OS} (dcs=${DCS}, backup=${BACKUP}${REPO_LAYOUT:+, repo=$REPO_LAYOUT})"
echo "========================================="
