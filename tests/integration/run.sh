#!/usr/bin/env bash
# Integration test of the module against a real Scaleway account (terraform-testing).
#
#   MODE=owner tests/integration/run.sh   owner keys (SCW_ACCESS_KEY, SCW_SECRET_KEY)
#   MODE=complete tests/integration/run.sh  applies examples/complete with the owner keys
#                                         (DNS guard, curl, empty second plan, destroy, leftovers)
#   MODE=least tests/integration/run.sh   least-privilege keys; prints SKIPPED when
#                                         SCW_ACCESS_KEY_LEAST / SCW_SECRET_KEY_LEAST are unset
#
# Environment:
#   SCW_ACCESS_KEY, SCW_SECRET_KEY, SCW_DEFAULT_PROJECT_ID   credentials and project (read by tofu and scw)
#   RUN_SUFFIX   optional, default the epoch (the CI workflow passes the run ID)
#
# Flow: plan, DNS scope guard (P1), apply, server-side assertions with scw,
public_ipv4() {
  if [ "$mode" = complete ]; then
    tofu -chdir="$dir" output -json public_endpoint
  else
    tofu -chdir="$dir" output -json public | python3 -I -c 'import json,sys; print(json.dumps(json.load(sys.stdin)["public_endpoint"]))'
  fi | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["ipv4"])'
}

# Asserts what the server holds for examples/complete.
check_complete() {
  local id
  id=$(tofu -chdir="$dir" output -raw lb_id)
  scw lb lb get "${id#*/}" zone="$zone" -o json >"$work/lb.json"
  scw lb frontend list lb-id="${id#*/}" zone="$zone" -o json >"$work/frontends.json"
  scw lb certificate list lb-id="${id#*/}" zone="$zone" -o json >"$work/certificates.json"
  local https_front
  https_front=$(python3 -I -c '
import json, sys
print([f["id"] for f in json.load(open(sys.argv[1] + "/frontends.json")) if f["inbound_port"] == 443][0])' "$work")
  scw lb route list frontend-id="$https_front" zone="$zone" -o json >"$work/routes.json"
  python3 -I -c '
import json, sys
w, prefix, host = sys.argv[1], sys.argv[2], sys.argv[3]
def load(n):
    return json.load(open("%s/%s" % (w, n)))
lb = load("lb.json")
assert lb["status"] == "ready" and lb["name"] == prefix, "lb %s %s" % (lb["name"], lb["status"])
assert lb["type"].upper() == "LB-S", "type"
assert lb["ssl_compatibility_level"].endswith("modern"), "ssl level"
assert len(lb["ip"]) == 1, "%d public IPs, expected 1 (len(ip_ids))" % len(lb["ip"])
assert lb["private_network_count"] == 1, "private networks"
assert sorted(f["inbound_port"] for f in load("frontends.json")) == [80, 443], "frontend ports"
certs = load("certificates.json")
assert len(certs) == 1 and certs[0]["status"] == "ready" and certs[0]["common_name"] == host, "certificate"
routes = load("routes.json")
assert len(routes) == 1 and routes[0]["match"]["host_header"] == "api." + host, "route %s" % routes' "$work" "$prefix" "$hostname" ||
    fail "complete example assertions"
  log "server: LB-S ready, 1 public IP, modern TLS, certificate ready, host route, frontends 80 and 443"
}

# curl smoke checks, secret checks (the account secret key is the needle: it
# must be in no plan artifact, state or log), empty second plan, destroy (also
# guarded), then the leftover listing. Everything is destroyed on exit, also on
# failure or interruption. The leftover check only lists, never deletes. No
# credential is ever printed or passed as an argument.
set -euo pipefail
set +x

mode=${MODE:?set MODE to owner or least}
case $mode in
  owner | complete) ;;
  least)
    if [ -z "${SCW_ACCESS_KEY_LEAST:-}" ] || [ -z "${SCW_SECRET_KEY_LEAST:-}" ]; then
      echo "integration[least]: SKIPPED, SCW_ACCESS_KEY_LEAST / SCW_SECRET_KEY_LEAST are not set (TESTING.md)"
      exit 0
    fi
    export SCW_ACCESS_KEY=$SCW_ACCESS_KEY_LEAST SCW_SECRET_KEY=$SCW_SECRET_KEY_LEAST
    ;;
  *)
    echo "integration[$mode]: FAIL: MODE must be owner, complete or least" >&2
    exit 1
    ;;
esac
: "${SCW_ACCESS_KEY:?set SCW_ACCESS_KEY (see TESTING.md)}" "${SCW_SECRET_KEY:?set SCW_SECRET_KEY}" "${SCW_DEFAULT_PROJECT_ID:?set SCW_DEFAULT_PROJECT_ID}"
export SCW_DEFAULT_ZONE=fr-par-1 SCW_DEFAULT_REGION=fr-par
zone=$SCW_DEFAULT_ZONE

# Lowercase: the suffix ends up in a DNS name and in the certificate.
suffix=$(printf '%s' "${RUN_SUFFIX:-${CI_PIPELINE_ID:-$(date +%s)}}" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9-' '-')
suffix="${suffix%-}-$mode"
prefix=tfmod-lb-it-$suffix
hostname=lb-$suffix.lb.tfmod-it.leminnov.net

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
work=$(mktemp -d)
umask 077
if [ "$mode" = complete ]; then
  # examples/complete is applied from a copy in $work (local backend, absolute
  # module source), so the example itself carries no backend block and no state.
  dir=$work/example
  mkdir "$dir"
  cp "$root"/examples/complete/*.tf "$dir"/
  sed -i "s#source = \"../..\"#source = \"$root\"#" "$dir/main.tf"
  printf 'terraform {\n  backend "local" {}\n}\n' >"$dir/backend.tf"
  export TF_VAR_dns_zone=leminnov.net TF_VAR_record_name=lb-$suffix.lb.tfmod-it
else
  dir=$root/tests/integration
fi
state=$work/terraform.tfstate
export TF_IN_AUTOMATION=1 TF_INPUT=0 TF_DATA_DIR=$work/.terraform TF_VAR_suffix=$suffix

log() { echo "integration[$mode]: $*"; }
fail() {
  echo "integration[$mode]: FAIL: $*" >&2
  exit 1
}

# The module holds no secret, so the needle is the account secret key: it must
# appear in no plan artifact, state or log. Kept in a 0600 file, searched with
# grep -f so it is never in an argument list or printed.
needle=$work/needle
printf '%s' "$SCW_SECRET_KEY" >"$needle"
contains_secret() { grep -qF -f "$needle" "$1"; }
assert_no_secret() {
  if contains_secret "$1"; then
    fail "the account secret key appears in $2"
  fi
}
# Positive control: the search must be able to fail.
self_test() {
  printf 'noise %s noise' "$SCW_SECRET_KEY" >"$work/selftest.txt"
  if ! contains_secret "$work/selftest.txt"; then
    fail "self-test: the secret search does not detect a planted secret"
  fi
  rm -f "$work/selftest.txt"
  log "self-test: the secret search detects a planted secret"
}
# Filters the needle out of a log before it is printed.
scrub() { grep -vF -f "$needle" || true; }

# Prints what exists under this run's prefix (lists only, never deletes).
list_leftovers() {
  echo "integration[$mode]: resources of $prefix:" >&2
  local out
  out=$(scw lb lb list name="$prefix" zone="$zone" -o json 2>&1) || out='listing failed'
  printf '%s' "$out" | python3 -I -c '
import json, sys
raw = sys.stdin.read()
try:
    for i in json.loads(raw) or []:
        print("  lb %s (%s, %s)" % (i["id"], i["name"], i["status"]))
except ValueError:
    print("  lb: listing failed")' >&2 || true
  out=$(scw lb ip list "tags.0=run=$prefix" zone="$zone" -o json 2>&1) || out='listing failed'
  printf '%s' "$out" | python3 -I -c '
import json, sys
raw = sys.stdin.read()
try:
    for i in json.loads(raw) or []:
        print("  lb ip %s (%s)" % (i["id"], i["ip_address"]))
except ValueError:
    print("  lb ip: listing failed")' >&2 || true
  out=$(scw vpc private-network list name="$prefix" -o json 2>&1) || out='listing failed'
  printf '%s' "$out" | python3 -I -c '
import json, sys
raw = sys.stdin.read()
try:
    for i in json.loads(raw) or []:
        print("  private network %s (%s)" % (i["id"], i["name"]))
except ValueError:
    print("  private network: listing failed")' >&2 || true
  out=$(scw dns record list leminnov.net -o json 2>&1) || out='listing failed'
  printf '%s' "$out" | SUFFIX=$suffix python3 -I -c '
import json, os, sys
raw = sys.stdin.read()
try:
    for r in json.loads(raw) or []:
        if os.environ["SUFFIX"] in r["name"]:
            print("  DANGLING DNS RECORD %s.leminnov.net (%s %s): delete it by hand" % (r["name"], r["type"], r["id"]))
except ValueError:
    print("  dns: listing failed")' >&2 || true
}

# Counts what is left; "listing failed" (rc 2) when scw cannot list.
leftover_count() {
  local lbs ips pns dns
  lbs=$(scw lb lb list name="$prefix" zone="$zone" -o json) || return 2
  ips=$(scw lb ip list "tags.0=run=$prefix" zone="$zone" -o json) || return 2
  pns=$(scw vpc private-network list name="$prefix" -o json) || return 2
  dns=$(scw dns record list leminnov.net -o json) || return 2
  {
    printf '%s\n' "$lbs" "$ips" "$pns"
    printf '%s\n' "$dns" | SUFFIX=$suffix python3 -I -c 'import json,os,sys; print(json.dumps([r for r in json.load(sys.stdin) if os.environ["SUFFIX"] in r["name"]]))'
  } | python3 -I -c 'import json,sys; print(sum(len(json.loads(l) or []) for l in sys.stdin if l.strip()))'
}

# Plans the destroy, refuses any DNS change outside the fixture scope (P1), applies it.
guarded_destroy() {
  tofu -chdir="$dir" plan -destroy -no-color -out="$work/destroy.bin" >"$work/destroy-plan.txt" 2>&1 || return 1
  tofu -chdir="$dir" show -no-color -json "$work/destroy.bin" >"$work/destroy-plan.json" || return 1
  python3 -I "$root/tests/integration/dns_guard.py" "$work/destroy-plan.json" "$suffix" || return 1
  tofu -chdir="$dir" apply -no-color -auto-approve "$work/destroy.bin" >"$work/destroy.txt" 2>&1
}

destroyed=false
cleanup() {
  local rc=$?
  trap - EXIT INT TERM
  if ! $destroyed && [ -f "$state" ]; then
    log "destroying"
    if ! guarded_destroy; then
      scrub <"$work/destroy.txt" 2>/dev/null | tail -20 >&2 || true
      echo "integration[$mode]: destroy failed; state kept in $work (TF_DATA_DIR=$work/.terraform): rerun the destroy from it, or delete the resources of $prefix by hand. A surviving record under tfmod-it.leminnov.net is a DANGLING DNS RECORD: delete it" >&2
      list_leftovers
      # Delete everything in $work except the state (plan files are secrets).
      find "$work" -mindepth 1 -maxdepth 1 ! -name 'terraform.tfstate' ! -name '.terraform' -exec rm -rf {} + 2>/dev/null || true
      exit 1
    fi
  fi
  rm -rf "$work"
  exit "$rc"
}
# An interrupted run exits with the signal status after the cleanup (never PASS).
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Plan artifacts, state and logs must hold no secret.
secret_checks() {
  python3 -I -c '
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    for n in z.namelist():
        sys.stdout.buffer.write(z.read(n))' "$work/plan.bin" >"$work/plan.unzipped"
  assert_no_secret "$work/plan.bin" "the plan file"
  assert_no_secret "$work/plan.unzipped" "the plan file contents"
  assert_no_secret "$work/plan.json" "the plan JSON"
  assert_no_secret "$work/plan.txt" "the plan output"
  tofu -chdir="$dir" state pull >"$work/state.pulled"
  tofu -chdir="$dir" show -no-color -json >"$work/state.json"
  assert_no_secret "$work/state.pulled" "the raw state"
  assert_no_secret "$work/state.json" "the state JSON"
  assert_no_secret "$state" "the state file"
  assert_no_secret "$work/apply.txt" "the apply log"
  log "the account secret key is in no plan artifact, state or log"
}

lb_uuid() { tofu -chdir="$dir" output -json "$1" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["lb_id"].split("/")[1])'; }

# Asserts what the server holds.
check_server() {
  local pub prv new
  pub=$(lb_uuid public) prv=$(lb_uuid private) new=$(lb_uuid created)
  scw lb lb get "$pub" zone="$zone" -o json >"$work/lb-public.json"
  scw lb lb get "$prv" zone="$zone" -o json >"$work/lb-private.json"
  scw lb lb get "$new" zone="$zone" -o json >"$work/lb-created.json"
  tofu -chdir="$dir" output -json public >"$work/out-public.json"
  python3 -I -c '
import json, sys
w, prefix = sys.argv[1], sys.argv[2]
def load(n):
    return json.load(open("%s/%s" % (w, n)))
for name, key in (("public", "pub"), ("private", "prv"), ("created", "new")):
    lb = load("lb-%s.json" % name)
    assert lb["status"] == "ready", "%s: status %s" % (name, lb["status"])
    assert lb["name"] == "%s-%s" % (prefix, key), "%s: name" % name
    assert lb["type"].upper() == "LB-S", "%s: type %s" % (name, lb["type"])
    assert lb["ssl_compatibility_level"].endswith("modern"), "%s: ssl level" % name
    assert "purpose=module-test" in lb["tags"], "%s: tags" % name
pub, prv, new = (load("lb-%s.json" % n) for n in ("public", "private", "created"))
out = load("out-public.json")
# Exactly len(ip_ids) public IPs on the public LB, zero on the private one.
assert len(pub["ip"]) == 1, "public: %d public IPs, expected 1 (len(ip_ids))" % len(pub["ip"])
assert pub["ip"][0]["id"] == out["ip_id"].split("/")[1], "public: attached IP is not the supplied one"
assert pub["ip"][0]["ip_address"] == out["public_endpoint"]["ipv4"], "public: ipv4 output"
assert len(prv["ip"]) == 0, "private: %d public IPs, expected 0" % len(prv["ip"])
assert len(new["ip"]) == 2, "created: %d public IPs, expected 2" % len(new["ip"])
assert sum(1 for i in new["ip"] if ":" in i["ip_address"]) == 1, "created: one IPv6 expected"
for name, lb in (("public", pub), ("private", prv)):
    assert lb["private_network_count"] == 1, "%s: private networks" % name' "$work" "$prefix" ||
    fail "load balancer assertions"
  # private_endpoint comes from IPAM, which can lag behind the attachment:
  # only its shape is asserted here (the address is checked after the second plan).
  tofu -chdir="$dir" output -json private | python3 -I -c '
import json, sys
o = json.load(sys.stdin)
assert o["public_endpoint"] is None, "private LB has a public_endpoint output"' ||
    fail "private outputs"
  scw lb backend list lb-id="$pub" zone="$zone" -o json >"$work/backends.json"
  scw lb frontend list lb-id="$pub" zone="$zone" -o json >"$work/frontends.json"
  scw lb certificate list lb-id="$pub" zone="$zone" -o json >"$work/certificates.json"
  scw lb backend list-statistics lb-id="$pub" zone="$zone" -o json >"$work/stats.json"
  python3 -I -c '
import json, sys
w, host = sys.argv[1], sys.argv[2]
def load(n):
    return json.load(open("%s/%s" % (w, n)))
backends = load("backends.json")
assert len(backends) == 1 and backends[0]["health_check"]["http_config"], "http health check on the backend"
fronts = {f["inbound_port"]: f for f in load("frontends.json")}
assert sorted(fronts) == [80, 443], "frontend ports %s" % sorted(fronts)
assert len(fronts[443]["certificate_ids"]) == 1, "certificate on the https frontend"
certs = load("certificates.json")
assert len(certs) == 1 and certs[0]["status"] == "ready", "certificate not ready"
assert certs[0]["common_name"] == host, "certificate common name %s" % certs[0]["common_name"]
stats = load("stats.json")
states = [(s.get("server_ip"), s.get("server_state"), s.get("last_health_check_status")) for s in stats]
print("integration: backend server stats: %s" % states)
assert states, "no backend server statistics"
assert not any(s[2] == "passed" for s in states), "the unroutable backend must not pass its health check"' "$work" "$hostname" ||
    fail "backend, frontend, certificate or health assertions"
  # The redirect ACL of the HTTP frontend.
  local http_front
  http_front=$(python3 -I -c '
import json, sys
print([f["id"] for f in json.load(open(sys.argv[1] + "/frontends.json")) if f["inbound_port"] == 80][0])' "$work")
  scw lb acl list frontend-id="$http_front" zone="$zone" -o json >"$work/acls.json"
  python3 -I -c '
import json, sys
acls = json.load(open(sys.argv[1] + "/acls.json"))
assert len(acls) == 1, "acl count"
a = acls[0]
assert a["action"]["type"] == "redirect" and a["action"]["redirect"]["target"] == "https" and a["action"]["redirect"]["code"] == 301, "redirect action %s" % a["action"]' "$work" ||
    fail "redirect ACL"
  log "server: 3 LB-S ready (public 1 IP = ip_ids, private 0 IPs, created 2 IPs), modern TLS, backend health failing, certificate ready, redirect ACL"
}

# curl smoke checks through the real public IP (--resolve avoids DNS caching).
smoke_checks() {
  local ip code http_out https_out tries=0
  ip=$(public_ipv4)
  until http_out=$(curl -sS -o /dev/null --max-time 15 --resolve "$hostname:80:$ip" -w '%{http_code} %{redirect_url}' "http://$hostname/" 2>&1) &&
    [ "${http_out%% *}" = 301 ]; do
    tries=$((tries + 1))
    [ "$tries" -lt 18 ] || fail "http smoke check: expected 301, got: $http_out"
    sleep 10
  done
  [ "${http_out#* }" = "https://$hostname/" ] || fail "http smoke check: redirect to ${http_out#* }"
  log "curl http://$hostname/ -> $http_out"
  tries=0
  until https_out=$(curl -sS -o /dev/null --max-time 15 --resolve "$hostname:443:$ip" -w '%{http_code} %{ssl_verify_result}' "https://$hostname/" 2>&1) &&
    [ "${https_out%% *}" = 503 ]; do
    tries=$((tries + 1))
    [ "$tries" -lt 18 ] || fail "https smoke check: expected 503 with a verified certificate, got: $https_out"
    sleep 10
  done
  code=${https_out#* }
  [ "$code" = 0 ] || fail "https smoke check: certificate verification result $code"
  log "curl https://$hostname/ -> $https_out (503 from the failing backend, certificate chain verified)"
}

# The Load Balancer reads its private addresses from IPAM, which can lag behind
# the attachment: right after the apply that creates it, private_ips (and the
# private_endpoint output) can still be empty. One refresh settles it; the drift
# must be limited to computed read-backs (private_ips, lb_id), then the second plan must be empty.
second_plan_empty() {
  local rc=0
  tofu -chdir="$dir" plan -refresh-only -no-color -out="$work/refresh.bin" >"$work/refresh.txt" 2>&1 || fail "refresh-only plan"
  tofu -chdir="$dir" show -no-color -json "$work/refresh.bin" >"$work/refresh.json"
  python3 -I -c '
import json, sys
plan = json.load(open(sys.argv[1]))
def norm(v):
    # the provider reads an unset list back as [] instead of null: same value
    if isinstance(v, dict):
        return {k: norm(x) for k, x in v.items()}
    if isinstance(v, list):
        return [norm(x) for x in v] if v else None
    return v
for d in plan.get("resource_drift", []):
    before, after = d["change"]["before"], d["change"]["after"]
    changed = sorted(k for k in set(before) | set(after) if norm(before.get(k)) != norm(after.get(k)))
    # computed read-backs that settle after the apply: IPAM addresses of the LB, lb_id of its IPs
    assert set(changed) <= {"private_ips", "lb_id"}, "%s drifted on %s: %s -> %s" % (
        d["address"], changed, {k: before.get(k) for k in changed}, {k: after.get(k) for k in changed})
    print("integration: refresh settled %s of %s" % (changed, d["address"]))' "$work/refresh.json" ||
    fail "unexpected drift after apply"
  tofu -chdir="$dir" apply -refresh-only -no-color -auto-approve "$work/refresh.bin" >/dev/null 2>&1 || fail "refresh-only apply"
  tofu -chdir="$dir" plan -no-color -detailed-exitcode >"$work/plan2.txt" 2>&1 || rc=$?
  if [ "$rc" -ne 0 ]; then
    scrub <"$work/plan2.txt" | tail -60 >&2 || true
    fail "second plan is not empty (exit $rc)"
  fi
  log "second plan empty (exit 0)"
  [ "$mode" != complete ] || return 0
  tofu -chdir="$dir" output -json private | python3 -I -c '
import json, sys
o = json.load(sys.stdin)
assert len(o["private_endpoint"]) == 1 and o["private_endpoint"][0]["address"], "private endpoint: %s" % o["private_endpoint"]' ||
    fail "private endpoint output"
  tofu -chdir="$dir" output -json public | python3 -I -c '
import json, sys
o = json.load(sys.stdin)
assert len(o["private_endpoint"]) == 1 and o["private_endpoint"][0]["address"], "public LB private endpoint: %s" % o["private_endpoint"]' ||
    fail "public LB private endpoint output"
  log "private endpoints hold their IPAM addresses"
}

self_test
tofu -chdir="$dir" init -no-color -backend-config="path=$state" >/dev/null
tofu -chdir="$dir" plan -no-color -out="$work/plan.bin" >"$work/plan.txt"
tofu -chdir="$dir" show -no-color -json "$work/plan.bin" >"$work/plan.json"
python3 -I "$root/tests/integration/dns_guard.py" "$work/plan.json" "$suffix" || fail "DNS scope guard"
log "planned"
start=$(date +%s)
tofu -chdir="$dir" apply -no-color -auto-approve "$work/plan.bin" >"$work/apply.txt" 2>&1 || {
  scrub <"$work/apply.txt" | tail -20 >&2
  fail "apply"
}
log "applied in $(($(date +%s) - start))s"

secret_checks
if [ "$mode" = complete ]; then check_complete; else check_server; fi
smoke_checks
second_plan_empty

guarded_destroy || {
  scrub <"$work/destroy.txt" 2>/dev/null | tail -20 >&2 || true
  fail "destroy"
}
assert_no_secret "$work/destroy.txt" "the destroy log"
destroyed=true
log "destroyed"
left=$(leftover_count) || {
  echo "integration[$mode]: listing failed (scw could not list the leftovers)" >&2
  fail "leftover listing failed"
}
if [ "$left" -ne 0 ]; then
  list_leftovers
  fail "$left resource(s) left over after destroy"
fi
log "no leftover of $prefix (load balancers, IPs, private networks, DNS records)"
log "PASS"
