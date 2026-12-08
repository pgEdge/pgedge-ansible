#!/usr/bin/env python3
"""Run init_server's validation against inventories that set pg_parameters.

init_server refuses an inventory whose pg_parameters would be overridden or
would break the cluster, and an HA zone whose nodes disagree on them. It also
refuses ColdFront where its settings could not work: without a catalog or a
complete object store, on a Postgres release it has no packages for, or on an
HA cluster, and a Lakekeeper host with the default catalog password, colliding
ports, or a place in the pgedge group as well. It refuses a package repository
of the site's own that install_repos would misread: a layout it does not know,
a repo_url that is not a URL, a repo_gpg_key with no repo_url to go with it,
or a mirror asked for a tier it does not carry. It refuses an AI DBA Workbench
host with default or unacceptable passwords, colliding ports, a certificate
without its key, incomplete model settings, a place in the pgedge or lakekeeper
group, or a second host beside it, and an HA zone whose nodes disagree on its
monitoring user or password. The settings ColdFront depends on are the
collection's own once it is enabled, so pg_parameters may set them only where
it is not; its tuning settings it may set either way. The e2e inventories are
ones the validation accepts, so the refusals are checked here instead, without
any containers: the validation reads only the inventory and the controller's
own facts, so each case runs the real tasks against hosts that are the
controller itself.

Each case names the inventory's hosts and whether the run must pass. A host is
in the pgedge group unless its "groups" entry names others. A refusal must
also say why, in words an operator can act on.

An override smaller than the collection's calculated worker and slot pools is
refused too, while one at least as large passes.
"""

import json
import os
import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
REPO = HERE.parents[1]

PLAYBOOK = """\
- hosts: all
  gather_facts: true
  gather_subset: [min]
  tasks:
  - include_role:
      name: init_server
      tasks_from: validate.yaml
"""

# Every pgedge host needs real passwords, or validation refuses the defaults
# before it reaches pg_parameters.
BASE = {
    "ansible_connection": "local",
    "ansible_python_interpreter": sys.executable,
    "db_password": "ValidatePass1",
    "pgedge_password": "ValidatePass2",
    "replication_password": "ValidatePass3",
    "backup_password": "ValidatePass4",
}

SIMPLE = {"is_ha_cluster": False}
HA = {"is_ha_cluster": True}

TUNED = {"work_mem": "64MB", "TimeZone": "Etc/UTC", "jit": False,
         "shared_preload_libraries": ["auto_explain"]}

# The object store settings both kinds of host need.
OBJECT_STORE = {"lakekeeper_host": "10.0.0.30",
                "coldfront_s3_access_key": "coldfront",
                "coldfront_s3_secret_key": "ValidateSecret"}

COLDFRONT = {"coldfront_enabled": True, **OBJECT_STORE}

# A pgEdge node beside a Lakekeeper host, since every inventory has some.
NODE = {**SIMPLE, **COLDFRONT, "zone": 1}

LAKEKEEPER = {"groups": ["lakekeeper"], **OBJECT_STORE,
              "lakekeeper_db_password": "ValidatePass5"}

# An AI DBA Workbench host, and the monitoring password it shares with the
# nodes, which a node beside it needs as well.
MONITOR = {"ai_dba_workbench_monitor_password": "ValidateMonitor1"}

AI_DBA_WORKBENCH = {"groups": ["ai_dba_workbench"], **MONITOR,
          "ai_dba_workbench_db_password": "ValidatePass6",
          "ai_dba_workbench_admin_password": "Validate-Admin-7"}

MONITORED = {**SIMPLE, **MONITOR, "zone": 1}

# Three single-node zones replicating one database: 20 workers, 16 slots.
MESH = {f"n{z}": {**SIMPLE, "zone": z} for z in (1, 2, 3)}


def mesh(pg_parameters):
    return {h: {**v, "pg_parameters": pg_parameters} for h, v in MESH.items()}


# The validation reads the controller's own facts, so a check that depends on
# the OS family can only be refused where the controller is in that family.
# GitHub's Ubuntu runners are in the Debian family, as is the usual workstation
# running act.
CONTROLLER_IS_DEBIAN = pathlib.Path("/etc/debian_version").exists()

# (name, {host: vars}, passes, fragments the refusal must contain)
CASES = [
    ("a cluster name without a hyphen",
     {"n1": {**SIMPLE, "zone": 1, "cluster_name": "my_demo"}},
     True, []),
    ("a cluster name with a hyphen",
     {"n1": {**SIMPLE, "zone": 1, "cluster_name": "my-demo"}},
     not CONTROLLER_IS_DEBIAN,
     ["cluster_name is \"my-demo\", which Debian cannot run",
      "/etc/postgresql/17/my/demo", "such as \"my_demo\""]
     if CONTROLLER_IS_DEBIAN else []),
    ("accepted parameters",
     {"n1": {**SIMPLE, "zone": 1, "pg_parameters": TUNED},
      "n2": {**SIMPLE, "zone": 2, "pg_parameters": TUNED}},
     True, []),
    ("protected parameters, in any letter case",
     {"n1": {**SIMPLE, "zone": 1,
             "pg_parameters": {"work_mem": "64MB", "Port": 5433,
                               "wal_level": "replica",
                               "hba_file": "/tmp/hba.conf"}}},
     False, ["hba_file (use custom_hba_rules instead)",
             "port (set pg_port instead)",
             "wal_level ("]),
    ("a parameter Patroni sets",
     {"n1": {**HA, "zone": 1, "pg_parameters": {"hot_standby": False}}},
     False, ["hot_standby (Patroni sets it)"]),
    ("pg_parameters that is not a mapping",
     {"n1": {**SIMPLE, "zone": 1, "pg_parameters": ["work_mem=64MB"]}},
     False, ["pg_parameters must map Postgres parameter names to values"]),
    ("shared_preload_libraries of the wrong shape",
     {"n1": {**SIMPLE, "zone": 1,
             "pg_parameters": {"shared_preload_libraries": 42}}},
     False, ["a list or a comma-separated"]),
    ("shared_preload_libraries given as a mapping",
     {"n1": {**SIMPLE, "zone": 1,
             "pg_parameters": {"shared_preload_libraries":
                               {"auto_explain": True}}}},
     False, ["a list or a comma-separated"]),
    ("a parameter named twice in different letter case",
     {"n1": {**SIMPLE, "zone": 1,
             "pg_parameters": {"TimeZone": "UTC", "timezone": "Etc/UTC"}}},
     False, ["sets timezone more than once"]),
    ("an HA zone whose nodes agree",
     {"n1": {**HA, "zone": 1, "pg_parameters": TUNED},
      "n2": {**HA, "zone": 1, "pg_parameters": TUNED},
      "n3": {**HA, "zone": 2, "pg_parameters": {"work_mem": "8MB"}}},
     True, []),
    ("an HA zone whose nodes agree in different letter case",
     {"n1": {**HA, "zone": 1, "pg_parameters": {"TimeZone": "Etc/UTC"}},
      "n2": {**HA, "zone": 1, "pg_parameters": {"timezone": "Etc/UTC"}}},
     True, []),
    ("an HA zone whose nodes disagree",
     {"n1": {**HA, "zone": 1, "pg_parameters": TUNED},
      "n2": {**HA, "zone": 1, "pg_parameters": {"work_mem": "8MB"}}},
     False, ["pg_parameters must be the same on every node of zone 1"]),
    ("pools left to the collection",
     mesh({"work_mem": "64MB"}), True, []),
    ("pools overridden upward",
     mesh({"max_worker_processes": 32, "max_wal_senders": "20"}),
     True, []),
    ("worker pool overridden below the calculation",
     mesh({"max_worker_processes": 12}),
     False,
     ["max_worker_processes to 12 where the cluster needs at least 20"]),
    ("pools removed in favor of Postgres's defaults",
     mesh({"max_wal_senders": None, "Max_Replication_Slots": 10}),
     False,
     ["max_replication_slots to 10 where the cluster needs at least 16",
      "max_wal_senders to null where the cluster needs at least 16"]),
    ("more parallel workers outgrowing a fixed worker pool",
     mesh({"max_parallel_workers": 16, "max_worker_processes": 24}),
     False,
     ["max_worker_processes to 24 where the cluster needs at least 28"]),
    ("more databases outgrowing the slot pool",
     {h: {**v, "db_names": [f"db{i}" for i in range(5)],
          "pg_parameters": {"max_replication_slots": 16}}
      for h, v in MESH.items()},
     False,
     ["max_replication_slots to 16 where the cluster needs at least 22"]),
    ("unmanaged databases counted against a fixed slot pool",
     {h: {**v, "db_names": [f"db{i}" for i in range(2)],
          "unmanaged_db_names": [f"old{i}" for i in range(3)],
          "pg_parameters": {"max_replication_slots": 16}}
      for h, v in MESH.items()},
     False,
     ["max_replication_slots to 16 where the cluster needs at least 22"]),
    ("unmanaged databases db_names does not list",
     {"n1": {**SIMPLE, "zone": 1, "unmanaged_db_names": ["legacy"]}},
     True, []),
    ("a database both managed and unmanaged",
     {"n1": {**SIMPLE, "zone": 1, "db_names": ["demo", "app"],
             "unmanaged_db_names": ["legacy", "app"]}},
     False, ["none of them in", "Already managed: app."]),
    ("ColdFront's database listed as unmanaged",
     {"n1": {**SIMPLE, **COLDFRONT, "zone": 1,
             "unmanaged_db_names": ["coldfront"]}},
     False, ["Already managed: coldfront."]),
    ("nodes that agree on the database lists in any order",
     {"n1": {**SIMPLE, "zone": 1, "db_names": ["demo", "app"],
             "unmanaged_db_names": ["legacy", "reports"]},
      "n2": {**SIMPLE, "zone": 2, "db_names": ["app", "demo"],
             "unmanaged_db_names": ["reports", "legacy"]}},
     True, []),
    ("a node relying on the db_names default beside one that spells it out",
     {"n1": {**SIMPLE, "zone": 1, "db_names": ["demo"]},
      "n2": {**SIMPLE, "zone": 2}},
     True, []),
    ("zones that disagree on db_names",
     {"n1": {**SIMPLE, "zone": 1, "db_names": ["demo", "app"]},
      "n2": {**SIMPLE, "zone": 2, "db_names": ["demo"]}},
     False, ["must be the same on every pgEdge node",
             "db_names differs: ['app', 'demo'] on n1; ['demo'] on n2."]),
    ("zones that disagree on unmanaged databases",
     {"n1": {**SIMPLE, "zone": 1, "unmanaged_db_names": ["legacy"]},
      "n2": {**SIMPLE, "zone": 2, "unmanaged_db_names": ["reports"]}},
     False, ["unmanaged_db_names differs: ['legacy'] on n1; ['reports'] on n2."]),
    ("an HA zone where one node lists no unmanaged databases",
     {"n1": {**HA, "zone": 1, "unmanaged_db_names": ["legacy"]},
      "n2": {**HA, "zone": 1}},
     False, ["unmanaged_db_names differs: ['legacy'] on n1; [] on n2."]),
    ("unmanaged_db_names given as a single string",
     {"n1": {**SIMPLE, "zone": 1, "unmanaged_db_names": "legacy"}},
     False, ["unmanaged_db_names must be a list of database names"]),
    ("ColdFront's own settings",
     {"n1": {**SIMPLE, **COLDFRONT, "zone": 1,
             "pg_parameters": {"duckdb.autoinstall_known_extensions": True}}},
     False, ["duckdb.autoinstall_known_extensions (the collection requires"]),
    ("pg_duckdb's settings without ColdFront",
     {"n1": {**SIMPLE, "zone": 1,
             "pg_parameters": {"duckdb.autoinstall_known_extensions": True}}},
     True, []),
    ("ColdFront without a catalog",
     {"n1": {**SIMPLE, "coldfront_enabled": True, "zone": 1}},
     False, ["needs lakekeeper_host set"]),
    ("ColdFront on an HA cluster without mesh mode",
     {"n1": {**HA, **COLDFRONT, "zone": 1}},
     False, ["on an HA cluster coldfront_mesh set to true"]),
    ("ColdFront on an HA cluster in mesh mode",
     {"n1": {**HA, **COLDFRONT, "zone": 1, "coldfront_mesh": True,
             "db_names": ["demo", "coldfront"]}},
     True, []),
    ("ColdFront's mesh mode without its database in Spock",
     {"n1": {**NODE, "coldfront_mesh": True}},
     False, ["needs coldfront_db (coldfront) listed in db_names"]),
    ("ColdFront's mesh mode with its database in Spock",
     {"n1": {**NODE, "coldfront_mesh": True,
             "db_names": ["demo", "coldfront"]}},
     True, []),
    ("ColdFront's mesh settings",
     {"n1": {**NODE, "coldfront_mesh": True,
             "db_names": ["demo", "coldfront"],
             "pg_parameters": {"coldfront.dblink_self": "dbname=coldfront"}}},
     False, ["coldfront.dblink_self (the collection requires"]),
    ("ColdFront's mesh tuning",
     {"n1": {**NODE, "coldfront_mesh": True,
             "db_names": ["demo", "coldfront"],
             "pg_parameters": {"wal_receiver_status_interval": "2s",
                               "coldfront.peer_alive_window_ms": 10000}}},
     True, []),
    ("ColdFront and its Lakekeeper host",
     {"n1": NODE, "k1": LAKEKEEPER},
     True, []),
    ("ColdFront on a Postgres release without its packages",
     {"n1": {**SIMPLE, **COLDFRONT, "zone": 1, "pg_version": 15}},
     False, ["pg_version is 15"]),
    ("ColdFront without object store credentials",
     {"n1": {**SIMPLE, "coldfront_enabled": True,
             "lakekeeper_host": "10.0.0.30", "zone": 1}},
     False, ["coldfront_s3_access_key, coldfront_s3_secret_key"]),
    ("an object store endpoint that is not a URL",
     {"n1": {**SIMPLE, **COLDFRONT, "zone": 1,
             "coldfront_s3_endpoint": "s3.example.com"}},
     False, ["invalid on n1: coldfront_s3_endpoint"]),
    ("an object store endpoint with a port",
     {"n1": {**SIMPLE, **COLDFRONT, "zone": 1,
             "coldfront_s3_endpoint": "http://10.0.0.31:8333"}},
     True, []),
    ("a Lakekeeper host with no object store bucket",
     {"n1": NODE, "k1": {**LAKEKEEPER, "coldfront_s3_bucket": ""}},
     False, ["invalid on k1: coldfront_s3_bucket"]),
    ("a Lakekeeper host with the default catalog password",
     {"n1": NODE, "k1": {**LAKEKEEPER, "lakekeeper_db_password": "secret"}},
     False, ["lakekeeper_db_password is still set to the default"]),
    ("a Lakekeeper host serving its catalog on Postgres's port",
     {"n1": NODE, "k1": {**LAKEKEEPER, "lakekeeper_port": 5432}},
     False, ["they are 5432, 5432 and 9000"]),
    ("a Lakekeeper host that is also a pgEdge node",
     {"n1": {**SIMPLE, **COLDFRONT, **LAKEKEEPER, "zone": 1,
             "groups": ["pgedge", "lakekeeper"]}},
     False, ["both the 'pgedge' and 'lakekeeper' groups"]),
    ("a repository of the site's own in each layout",
     {"n1": {**SIMPLE, "zone": 1,
             "repo_url": "https://mirror.example.internal/pgedge/",
             "repo_layout": "mirror"},
      "n2": {**SIMPLE, "zone": 2, "repo_url": "file:///srv/pgedge",
             "repo_name": "staging",
             "repo_gpg_key": "https://keys.example.internal/pgedge.pub"},
      "n3": {**SIMPLE, "zone": 3, "repo_url": "http://10.0.0.40:8080/dnf"}},
     True, []),
    ("a repository layout install_repos does not know",
     {"n1": {**SIMPLE, "zone": 1, "repo_url": "https://mirror.example.internal",
             "repo_layout": "Mirror"}},
     False, ['repo_layout is "Mirror"']),
    ("a repository with no scheme",
     {"n1": {**SIMPLE, "zone": 1, "repo_url": "mirror.example.internal/pgedge"}},
     False, ["not an http://, https:// or file:/// URL"]),
    ("a repository on a remote file host",
     {"n1": {**SIMPLE, "zone": 1, "repo_url": "file://nas/pgedge"}},
     False, ["not an http://, https:// or file:/// URL"]),
    ("a signing key without a repository",
     {"n1": {**SIMPLE, "zone": 1,
             "repo_gpg_key": "https://keys.example.internal/pgedge.pub"}},
     False, ["repo_gpg_key is set but repo_url is not"]),
    ("a mirror-layout repository asked for another tier",
     {"n1": {**SIMPLE, "zone": 1, "repo_url": "https://mirror.example.internal",
             "repo_layout": "mirror", "repo_name": "daily"}},
     False, ["mirrors only", "the release tier"]),
    ("the AI DBA Workbench and its nodes",
     {"n1": MONITORED, "w1": AI_DBA_WORKBENCH},
     True, []),
    ("a Workbench host with the default datastore password",
     {"n1": MONITORED,
      "w1": {**AI_DBA_WORKBENCH, "ai_dba_workbench_db_password": "secret"}},
     False, ["ai_dba_workbench_db_password or "
             "ai_dba_workbench_admin_password is still set"]),
    ("nodes beside a Workbench with the default monitoring password",
     {"n1": {**SIMPLE, "zone": 1}, "w1": AI_DBA_WORKBENCH},
     False, ["ai_dba_workbench_monitor_password is still set to the default"]),
    ("a Workbench host with an empty datastore password",
     {"n1": MONITORED,
      "w1": {**AI_DBA_WORKBENCH, "ai_dba_workbench_db_password": ""}},
     False, ["or ai_dba_workbench_db_password is empty"]),
    ("a Workbench host with its datastore password left null",
     {"n1": MONITORED,
      "w1": {**AI_DBA_WORKBENCH, "ai_dba_workbench_db_password": None}},
     False, ["or ai_dba_workbench_db_password is empty"]),
    ("nodes beside a Workbench with an empty monitoring password",
     {"n1": {**MONITORED, "ai_dba_workbench_monitor_password": ""},
      "w1": AI_DBA_WORKBENCH},
     False, ["ai_dba_workbench_monitor_password is still set to the default "
             "value 'secret', or is empty"]),
    ("HA zones that each share their own monitoring user and password",
     {"n1": {**HA, **MONITOR, "zone": 1},
      "n2": {**HA, **MONITOR, "zone": 1},
      "n3": {**HA, "zone": 2,
             "ai_dba_workbench_monitor_user": "zone2_monitor",
             "ai_dba_workbench_monitor_password": "ValidateMonitor2"},
      "w1": AI_DBA_WORKBENCH},
     True, []),
    # The nodes are compared on what each resolves. Read through hostvars, a
    # value that refers to a role default is left unresolved by ansible-core
    # 2.14 and is undefined on 2.19.
    ("an HA zone whose nodes agree once pg_port is resolved",
     {"n1": {**HA, "zone": 1,
             "ai_dba_workbench_monitor_user": "monitor_{{ pg_port }}",
             "ai_dba_workbench_monitor_password": "Monitor-{{ pg_port }}"},
      "n2": {**HA, "zone": 1,
             "ai_dba_workbench_monitor_user": "monitor_5432",
             "ai_dba_workbench_monitor_password": "Monitor-5432"},
      "w1": {**AI_DBA_WORKBENCH,
             "ai_dba_workbench_monitor_password": "Monitor-5432"}},
     True, []),
    ("an HA zone whose nodes disagree on the monitoring password",
     {"n1": {**HA, **MONITOR, "zone": 1},
      "n2": {**HA, "zone": 1,
             "ai_dba_workbench_monitor_password": "ValidateMonitor2"},
      "w1": AI_DBA_WORKBENCH},
     False, ["ai_dba_workbench_monitor_password must be the same on every "
             "node of zone 1"]),
    ("an HA zone whose nodes disagree on the monitoring user",
     {"n1": {**HA, **MONITOR, "zone": 1},
      "n2": {**HA, **MONITOR, "zone": 1,
             "ai_dba_workbench_monitor_user": "other_monitor"},
      "w1": AI_DBA_WORKBENCH},
     False, ["ai_dba_workbench_monitor_user must be the same on every node "
             "of zone 1"]),
    ("two Workbench hosts",
     {"n1": MONITORED, "w1": AI_DBA_WORKBENCH, "w2": AI_DBA_WORKBENCH},
     False, ["The 'ai_dba_workbench' group holds 2 hosts"]),
    ("a Workbench host that is also a pgEdge node",
     {"n1": {**MONITORED, **AI_DBA_WORKBENCH,
             "groups": ["pgedge", "ai_dba_workbench"]}},
     False, ["both the 'pgedge' and 'ai_dba_workbench' groups"]),
    ("a Workbench host that is also the Lakekeeper host",
     {"n1": {**NODE, **MONITOR},
      "k1": {**LAKEKEEPER, **AI_DBA_WORKBENCH,
             "groups": ["lakekeeper", "ai_dba_workbench"]}},
     False, ["both the 'lakekeeper' and 'ai_dba_workbench' groups"]),
    ("a Workbench server on Postgres's port",
     {"n1": MONITORED,
      "w1": {**AI_DBA_WORKBENCH, "ai_dba_workbench_server_port": 5432}},
     False, ["they are 5432, 8444 and 5432"]),
    ("a Workbench certificate without its key",
     {"n1": MONITORED,
      "w1": {**AI_DBA_WORKBENCH,
             "ai_dba_workbench_tls_cert_source": "/srv/tls/w1.crt"}},
     False, ["must be set together"]),
    ("a Workbench administrator password too short",
     {"n1": MONITORED,
      "w1": {**AI_DBA_WORKBENCH,
             "ai_dba_workbench_admin_password": "Short-1"}},
     False, ["at least 12 characters and at most 72"]),
    ("a Workbench administrator password over 72 bytes",
     {"n1": MONITORED,
      "w1": {**AI_DBA_WORKBENCH,
             "ai_dba_workbench_admin_password": "\u00e9" * 40}},
     False, ["at least 12 characters and at most 72"]),
    ("a Workbench language model without its key",
     {"n1": MONITORED,
      "w1": {**AI_DBA_WORKBENCH, "ai_dba_workbench_llm_provider": "anthropic",
             "ai_dba_workbench_llm_model": "claude-sonnet-4-5"}},
     False, ["ai_dba_workbench_llm_api_key is empty"]),
    ("a Workbench language model from an unknown provider",
     {"n1": MONITORED,
      "w1": {**AI_DBA_WORKBENCH, "ai_dba_workbench_llm_provider": "mistral",
             "ai_dba_workbench_llm_model": "mistral-large",
             "ai_dba_workbench_llm_api_key": "ValidateKey"}},
     False, ["ai_dba_workbench_llm_provider is mistral"]),
    ("a Workbench language model through Ollama without its address",
     {"n1": MONITORED,
      "w1": {**AI_DBA_WORKBENCH, "ai_dba_workbench_llm_provider": "ollama",
             "ai_dba_workbench_llm_model": "qwen2.5:7b-instruct"}},
     False, ["ai_dba_workbench_llm_base_url is empty"]),
    ("Workbench embeddings from a provider that offers none",
     {"n1": MONITORED,
      "w1": {**AI_DBA_WORKBENCH,
             "ai_dba_workbench_embedding_provider": "anthropic",
             "ai_dba_workbench_embedding_model": "claude-sonnet-4-5",
             "ai_dba_workbench_embedding_api_key": "ValidateKey"}},
     False, ["ai_dba_workbench_embedding_provider is anthropic"]),
    ("Workbench chat and embeddings sharing one OpenAI key",
     {"n1": MONITORED,
      "w1": {**AI_DBA_WORKBENCH, "ai_dba_workbench_llm_provider": "openai",
             "ai_dba_workbench_llm_model": "gpt-4o-mini",
             "ai_dba_workbench_llm_api_key": "ValidateKey",
             "ai_dba_workbench_embedding_provider": "openai",
             "ai_dba_workbench_embedding_model": "text-embedding-3-small"}},
     True, []),
]


def run(hosts, workdir):
    groups = {}
    for host, given in hosts.items():
        given = dict(given)
        for group in given.pop("groups", ["pgedge"]):
            groups.setdefault(group, {"hosts": {}})["hosts"][host] = {
                **BASE, **given}
    inventory = workdir / "inventory.json"
    inventory.write_text(json.dumps(groups))
    env = dict(os.environ,
               ANSIBLE_CONFIG=str(workdir / "ansible.cfg"),
               ANSIBLE_ROLES_PATH=str(REPO / "roles"),
               ANSIBLE_NOCOLOR="1",
               ANSIBLE_LOCALHOST_WARNING="0",
               ANSIBLE_INVENTORY_UNPARSED_WARNING="0")
    result = subprocess.run(
        ["ansible-playbook", "-i", str(inventory), str(workdir / "play.yml")],
        env=env, capture_output=True, text=True)
    return result.returncode, result.stdout + result.stderr


def main():
    failures = 0
    with tempfile.TemporaryDirectory() as tmp:
        workdir = pathlib.Path(tmp)
        (workdir / "play.yml").write_text(PLAYBOOK)
        # Not the suite's own ansible.cfg, which is for reaching containers.
        (workdir / "ansible.cfg").write_text("[defaults]\n")
        for name, hosts, passes, fragments in CASES:
            code, output = run(hosts, workdir)
            problems = []
            if passes and code != 0:
                problems.append("validation refused it")
            if not passes and code == 0:
                problems.append("validation accepted it")
            if not passes and code != 0 and "fatal:" not in output:
                problems.append("the run failed before validation could")
            problems += [f"the refusal does not say {f!r}"
                         for f in fragments if f not in output]
            if problems:
                failures += 1
                print(f"FAIL     {name}: {'; '.join(problems)}")
                print(output)
            else:
                print(f"ok       {name}")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
