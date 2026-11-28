# Tasks

## 1. Module code

- [x] 1.1 `versions.tf`: `required_version = ">= 1.11.0"`, provider `scaleway/scaleway` `~> 2.93` (floor set by the schema read at v2.93.0), no `provider`/`backend` block; verify `tofu init -backend=false && tofu validate` and `terraform` likewise
- [x] 1.2 `variables.tf`: the 16 inputs of the `module-contract` spec grouped by theme (project and location, load balancer, public exposure, private networks, backends, certificates, frontends and ACLs, routes), `description` and `type` everywhere, no `any`, every validation with the exact messages of the specs; verify with the rejected-input runs of 2.2
- [x] 1.3 `main.tf`: `scaleway_lb.this` (`ip_ids` or `assign_flexible_ip = false`, `external_private_networks = true`), `scaleway_lb_ip.this` for `ipv4`/`ipv6`, `scaleway_lb_private_network.this` (regional ids), `scaleway_lb_backend.this` (exactly one health-check block via `dynamic`, `health_check_tcp {}` explicit), `scaleway_lb_certificate.this` (`letsencrypt` only), `scaleway_lb_frontend.this` (`external_acls = true`), `scaleway_lb_acl.this` (flattened `<frontend>/<acl>`), `scaleway_lb_route.this`; the five preconditions of design decision 6 on `scaleway_lb.this`; verify with `tofu validate` and 2.1
- [x] 1.4 `checks.tf`: `ssl_compatibility_old`, `backend_tls_not_verified`, `backend_without_servers`, `frontend_plain_http`, `http3_without_certificate`, `acl_wide_ranges`, `public_frontend_without_acl`; verify with 2.3
- [x] 1.5 `outputs.tf`: the 14 outputs of the `module-contract` spec, none sensitive, `null`/empty when absent; verify with 2.4
- [x] 1.6 Provider introduction versions: not derivable (grafted checkout, no history), floor kept at `~> 2.93` and stated in the design; DEVIATION list confirmed: none in code

## 2. Unit tests (`tests/main.tftest.hcl`, mock provider)

- [x] 2.1 Happy paths (`command = plan`): private-only LB (no `scaleway_lb_ip`, `assign_flexible_ip = false`), public IPv4, dual stack, supplied `ip_ids`, two Private Networks (bare and regional ids both sent as `<region>/<uuid>`), backends with each health-check type, sticky cookie, PROXY, ssl bridging, certificates, HTTP + HTTPS frontends with the redirect ACL, routes by host, SNI and path, project/zone passthrough, `ssl_compatibility_level` default `modern`
- [x] 2.2 One `expect_failures` run per variable validation and per precondition of the specs (project_id, zone, name, tags, type, ssl level, ip_ids form, private network id/count/key, backend protocol/port/algorithm/server ip/health type/duration/sticky/cookie/proxy/bridging/marked-down, certificate names, frontend backend/certificate keys/port/duplicate port/timeout/rate limit, route exclusivity/keys, ACL index/duplicate/action/redirect/code/type/http-only/match/filter/option/subnet, wide allow incl. inverted allow, ips_edge_services; neither private nor public, `public_ipv6` and `ip_ids` without `public_endpoint`, `ip_ids` with `public_ipv6`, certificates without `public_endpoint`), each valid except for the rule under test
- [x] 2.3 One run per check (`command = plan`, `expect_failures = [check.<name>]`) and one clean configuration raising none
- [x] 2.4 Output runs (`command = apply` on the mock): private and public LB outputs, `connection_host`, id maps keyed like the inputs, ACL ids `<frontend>/<acl>`, `certificates` map; verify with `mise run test` (`tofu test`)

## 3. Examples

- [x] 3.1 `examples/minimal` (validated, not applied against the account): `versions.tf`, `providers.tf`, `main.tf`, `outputs.tf`; private-only `LB-S` on an existing Private Network id variable and one TCP backend plus frontend; provider block in `providers.tf` only; verify `tofu validate` and `terraform validate`
- [x] 3.2 `examples/complete`: public IPv4+IPv6 LB, Private Network, two backends, Let's Encrypt certificate (DNS created by the example in the leminnov test zone variable or documented prerequisite), HTTP to HTTPS redirect, HTTPS frontend, host route, IP allow-list ACL, tags including `purpose=module-test`, names prefixed `tfmod-lb-it`; local state gitignored; verify validate for both tools

## 3b. Integration fixture and CI

- [x] 3b.1 `tests/integration/`: `main.tf` (VPC + Private Network, `scaleway_lb_ip`, `scaleway_domain_record` A `lb-<suffix>.lb.tfmod-it` in zone `leminnov.net` TTL 60 and the module of design Phase C), `providers.tf`, `variables.tf`, `versions.tf` (empty `backend "local"`), `outputs.tf`
- [x] 3b.2 `tests/integration/run.sh` like the redis one: `MODE=owner|least` (`SKIPPED` when `*_LEAST` unset), `set -euo pipefail; set +x`, `trap cleanup EXIT`, `trap 'exit 130' INT`, `trap 'exit 143' TERM`, suffix `tfmod-lb-it-<CI_PIPELINE_ID|epoch>`; plan, apply, `scw` JSON assertions (LB type/status/ssl level, IP, Private Network, backend health down, frontends, ACL, certificate `ready`), `curl` smoke checks (HTTP 301 to HTTPS; HTTPS handshake with the Let's Encrypt chain, 503 from the unhealthy backend) with bounded retries and credentials only via `curl --config -` on stdin, sentinel secret checks (random SENTINEL searched with `grep -qF -f` in `tofu show -json` plan, every member of the unzipped plan file, `tofu state pull`, logs; positive control first), `plan -detailed-exitcode` == 0, destroy (output captured, filtered on failure; on failed destroy delete everything in `$work` except the state), leftover listing filtered on this run's name for LB, IP, certificate and DNS record (LIST only, "listing failed" when `scw` fails); a private-only scenario asserting no public IP
- [x] 3b.2b P1 DNS guard in `run.sh` (abort unless every `scaleway_domain_record` change in `tofu show -json` is a pure create/delete in `leminnov.net` under `tfmod-it` containing the suffix) before apply and before `examples/complete`; loud report of a surviving record on failed destroy; assert exactly `length(ip_ids)` public IPs (public run) and zero (private-only)
- [x] 3b.3 `mise.toml` tasks `test`, `scan`, `test-integration` unchanged from the kit (no `test-examples` task unless MODE=complete is adopted); `.gitlab/integration.yml` timeout/comment only; verify `bash -n` and `shellcheck` on `run.sh`
- [x] 3b.4 `TESTING.md` (suites, costs, Let's Encrypt rate limit, DNS prerequisites, known limitations, leftover cleanup) and `SECURITY.md` (what lands in state, Let's Encrypt-only rationale, exposure rules, exact least-privilege permission sets verified with `scw iam permission-set list`, CI variables protected+masked+scoped to `scaleway-sandbox`, no invented mailbox)

## 4. Documentation

- [x] 4.1 `README.md` with the exact header, badges, usage `source = "git::https://github.com/tf-scaleway-modules/terraform-scaleway-load-balancer.git?ref=v1.0.0"`, features, private-only and public usage, an example "lock the LB to Edge Services" (deny + invert + ips_edge_services), the allow-list pattern (deny + invert), a warning that a public frontend without ACL is open, dangling DNS after destroy, replacement section (zone, IPv6 removal, `ip_ids`, `frontend.backend`, certificate re-issue), what lands in state, compatibility table, no mention of GitLab, terraform-docs block between `BEGIN_TF_DOCS`/`END_TF_DOCS` (generated by `pre-commit`), ending with the exact License and Disclaimer sections
- [x] 4.2 `AGENTS.md` (module-specific section for the load balancer, prefix `tfmod-lb-it`), `CLAUDE.md` kit copy, `openspec/config.yaml` already module-specific; verify no `redis`/`rdb` text outside the byte-identical kit files

## 5. Validation (no task is done while these fail)

- [x] 5.1 `tofu fmt -check -recursive`; `tofu init -backend=false && tofu validate` and `terraform init -backend=false && terraform validate` on the root, each example and `tests/integration`
- [x] 5.2 `tflint --init && tflint --recursive`; `tofu test`; `mise run scan` (trivy config and fs)
- [x] 5.3 `bash -n` and `shellcheck` on `tests/integration/run.sh` and `scripts/`
- [x] 5.4 `git add -N .`, `pre-commit run -a` twice (second pass clean), `git reset -q`
- [x] 5.5 `mise run spec-validate` (`openspec validate --all --strict`)
- [x] 5.6 Verify the kit files are byte-identical to `../scaleway-redis` with `cmp` (`.cliff.toml` only the repo URL, `.gitlab/integration.yml` only the timeout comment)

## 6. Real-account test (Phase C, only when the user approves; smallest sizes, fr-par)

- [x] 6.1 `mise run test-integration` (owner): apply, assertions, curl smoke checks, empty second plan, destroy; record exit code and duration
- [x] 6.2 `examples/complete` apply, second plan empty (`-detailed-exitcode` 0), destroy; DNS only under `tfmod-it.leminnov.net` in zone `leminnov.net`
- [x] 6.3 `scw` leftover listing (LB, IP, certificate, DNS record of this run) is empty
- [x] 6.4 README compatibility table filled (provider 2.93.0, OpenTofu 1.13.10, date); commit subject reads as the CHANGELOG line, e.g. "Add Scaleway Load Balancer module with private networks, backends, frontends, Let's Encrypt certificates and ACLs"

## Workflow follow-up

- Archive the change (`openspec-archive-change`), fix any `TBD` Purpose in `openspec/specs/*`, leave everything unstaged for the orchestrator to commit, sign and release.
