#!/usr/bin/env bash
# Stage 07: changes to a deployed tenant, one at a time, with what each must do.
#
#   ./changes.sh            the whole sequence, then destroy (also after a failure)
#   ./changes.sh keep       the whole sequence, without the final destroy
#
# Step 1 deploys the tenant with the previous release (UPGRADE_FROM, default v0.1.6,
# through an override file that is removed afterwards), step 2 applies this version
# on it: the upgrade path is part of the test. Set UPGRADE_FROM= to deploy this
# version directly. Same environment as run.sh (OS_CLOUD, TOOL); AUTO_APPROVE is 1.
set -uo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
run="$here/../run.sh"
export AUTO_APPROVE=1
upgrade_from="${UPGRADE_FROM-v0.1.6}"
fail=0
ok() { echo "== OK: $*"; }
ko() { echo "== FAILED: $*"; fail=1; }

stage() { "$run" 07-changes "$@" 2>&1; }

cleanup() {
  rm -f "$here/moved.tf" "$here/release_override.tf"
  if [[ "${keep:-}" != keep ]]; then
    echo "== destroy"
    stage destroy >/dev/null && ok "destroyed" || ko "destroy"
    "$run" 07-changes/other destroy >/dev/null 2>&1 && ok "destroyed other/" || ko "destroy other/"
  fi
  exit $fail
}
keep="${1:-}"

warns_cloud_init() { grep -q 'changed since it was created'; }
warns_policy() { grep -q 'differ from the ones Nova holds'; }

# settled <label>: the plan after the step is empty and warns about nothing.
settled() {
  local out
  out=$(stage check)
  if grep -q 'CHECK OK' <<<"$out"; then ok "$1: empty plan after apply"; else ko "$1: the plan after apply is not empty"; fi
  if grep -q 'Check block assertion failed' <<<"$out"; then ko "$1: unexpected warning"; grep -A12 'Check block assertion failed' <<<"$out" | head -14; fi
}

echo "== 0 the adopted network (other/)"
"$run" 07-changes/other apply >/dev/null 2>&1 || { ko "network to adopt"; cleanup; }

export TF_VAR_gateway=a
if [[ -n "$upgrade_from" ]]; then
  echo "== 1 deploy with $upgrade_from: router a holds the gateway address"
  cat >"$here/release_override.tf" <<OVR
module "tenant" {
  source = "git::https://github.com/CyprisTech/terraform-openstack-tenant.git?ref=$upgrade_from"
}
OVR
  stage apply >/dev/null || { ko "deploy with $upgrade_from"; cleanup; }
  rm -f "$here/release_override.tf"
  # The migration note of the CHANGELOG: without it, the old attachment of the
  # gateway router is destroyed while the new one is created, Neutron refuses the
  # second attachment of the router to the subnet, and a second apply completes.
  # With UPGRADE_MOVED=1 (default), a moved block hands the existing interface (and
  # its port, which holds the gateway address) to the new address: nothing changes.
  if [[ "${UPGRADE_MOVED:-1}" == 1 ]]; then
    cat >"$here/moved.tf" <<'MOVED'
moved {
  from = module.tenant.module.network["it07-app"].openstack_networking_router_interface_v2.this["a"]
  to   = module.tenant.module.network["it07-app"].openstack_networking_router_interface_v2.gateway["main"]
}
MOVED
    # The port stays: the moved interface uses it, and Neutron deletes it with the
    # interface. A removed block cannot name a module instance, hence state rm.
    (cd "$here" && "${TOOL:-tofu}" init -input=false >/dev/null && "${TOOL:-tofu}" workspace select "${OS_CLOUD:-tf-module-test}" >/dev/null &&
      "${TOOL:-tofu}" state rm 'module.tenant.module.network["it07-app"].openstack_networking_port_v2.router["a"]' >/dev/null) ||
      ko "state rm of the old gateway port"
  fi
  echo "== 2 upgrade to this version (UPGRADE_MOVED=${UPGRADE_MOVED:-1})"
  out=$(stage plan)
  grep -E '^Plan:|must be replaced|will be destroyed|will be created|has moved' <<<"$out" | sed 's/^/   /'
  if stage apply >/dev/null; then ok "upgrade in one apply"
  elif stage apply >/dev/null; then
    if [[ "${UPGRADE_MOVED:-1}" == 1 ]]; then ko "upgrade with the moved block needed a second apply"; else ok "upgrade in two applies, as documented without the moved block"; fi
  else ko "upgrade failed twice"; cleanup; fi
  rm -f "$here/moved.tf"
  settled "upgrade"
else
  echo "== 1 deploy: router a holds the gateway address"
  stage apply >/dev/null || { ko "first apply"; cleanup; }
  settled "deploy"
fi

echo "== 3 move the gateway address to router b (issue 1): one apply"
export TF_VAR_gateway=b
if stage apply >/dev/null; then ok "gateway moved in one apply"; else ko "the gateway move failed"; fi
settled "gateway move"

echo "== 4 replace router b (issue 2): its interface on the other network follows, one apply"
if EXTRA_ARGS='-replace=module.tenant.module.network["it07-app"].openstack_networking_router_v2.this["b"]' stage apply >/dev/null; then
  ok "router replaced, interface replaced with it"
else ko "the replacement of a router with an interface failed"; fi
settled "router replacement"

echo "== 5 rename the server group with a moved block (issue 4): the instance is kept"
export TF_VAR_group_key=it07-g2
cat >"$here/moved.tf" <<'MOVED'
moved {
  from = module.tenant.openstack_compute_servergroup_v2.this["it07-g1"]
  to   = module.tenant.openstack_compute_servergroup_v2.this["it07-g2"]
}
MOVED
out=$(stage plan)
if grep -q 'must be replaced' <<<"$out"; then ko "the rename replaces the group or the instance"; else ok "rename without replacement"; fi
stage apply >/dev/null || ko "apply after the rename"
settled "rename"

echo "== 6 change the cloud-init data (issue 3): ignored, and the plan says so"
export TF_VAR_user_data=$'#cloud-config\npackages: [jq]\n'
out=$(stage plan)
if warns_cloud_init <<<"$out"; then ok "the plan warns about the ignored cloud-init change"; else ko "no warning for the ignored cloud-init change"; fi
if warns_policy <<<"$out"; then ko "a policy warning without a policy change"; fi
if grep -q 'must be replaced' <<<"$out"; then ko "the cloud-init change replaces the instance"; else ok "the instance is not replaced"; fi

echo "== 7 replace the instance: the change is applied and the warning goes"
if EXTRA_ARGS='-replace=module.tenant.module.instance["it07-app-1"].openstack_compute_instance_v2.this' stage apply >/dev/null; then
  ok "instance replaced"
else ko "the replacement of the instance failed"; fi
settled "instance replacement"

echo "== 8 change the policy of the group (issue 4): not applied, and the plan says so"
export TF_VAR_group_policy=anti-affinity
out=$(stage plan)
if warns_policy <<<"$out"; then ok "the plan warns about the policy"; else ko "no warning for the policy change"; fi
if grep -q 'must be replaced' <<<"$out"; then ko "the policy change replaces the group or the instance"; else ok "nothing is replaced"; fi
unset TF_VAR_group_policy

cleanup
