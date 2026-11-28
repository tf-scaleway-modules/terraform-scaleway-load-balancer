# Design

## Context

Greenfield repository from the `scaleway-*` kit. Schemas were read from the provider source checked out at tag **v2.93.0** (`internal/services/lb`). That checkout is grafted (no history), so the version that introduced each argument cannot be derived from it: every argument below is "present in v2.93.0", and the provider floor is `~> 2.93`. Phase B re-checks the introduction versions against the provider changelog before claiming a lower floor. Standards applied: `terraform-code-style`, `terraform-variables`, `terraform-outputs`, `terraform-security`, `terraform-versioning`, `quality-simplicity`, `quality-security` (cited in the task list).

Zones offered (checked with `scw lb lb-types list zone=<z>`, 2026-11-28): `fr-par-1`, `fr-par-2`, `nl-ams-1`, `nl-ams-2`, `nl-ams-3`, `pl-waw-1`, `pl-waw-2`, `pl-waw-3` (`fr-par-3` has no Load Balancer offer). Types: `LB-S`, `LB-GP-M`, `LB-GP-L`, `LB-GP-XL` (the API returns them lowercase; the provider upper-cases on read and ignores case in the diff).

## Goals / Non-Goals

**Goals:** one Load Balancer with private-only as a first-class shape; public exposure as an explicit opt-in; maps of backends, frontends, certificates, ACLs and routes cross-referenced by key; an empty second plan; no secret in state.

**Non-Goals:** custom (PEM) certificates (see Decision 7); the legacy inline `private_network` block, inline `acl` blocks and the deprecated `ip_id`, `release_ip`, `send_proxy_v2`, `certificate_id` arguments; wildcard Let's Encrypt (needs DNS-01, unsupported by the LB); managing DNS records; Edge Services; Load Balancer data sources.

## Decisions

### 1. Resources and arguments (all verified in v2.93.0 source)

| Resource | Arguments used | ForceNew / notable |
|---|---|---|
| `scaleway_lb.this` | `name`, `description`, `type`, `tags`, `zone`, `project_id`, `ssl_compatibility_level`, `ip_ids` or `assign_flexible_ip = false`, `external_private_networks = true` | `zone` ForceNew; `type` migrates in place (`MigrateLB`); removing an id from `ip_ids` or `assign_flexible_ipv6` true to false forces replacement (CustomizeDiff); `assign_flexible_ip` ForceNew |
| `scaleway_lb_ip.this["ipv4"/"ipv6"]` | `zone`, `project_id`, `is_ipv6` (ForceNew), `tags` | IP survives nothing: destroyed with the module |
| `scaleway_lb_private_network.this[key]` | `lb_id`, `private_network_id`, `ipam_ip_ids` | all ForceNew; read back as `<region>/<uuid>` |
| `scaleway_lb_backend.this[key]` | `lb_id` (ForceNew), `name`, `forward_protocol`, `forward_port`, `forward_port_algorithm`, `server_ips`, `sticky_sessions`, `sticky_sessions_cookie_name`, `proxy_protocol`, `timeout_server/connect/tunnel`, `health_check_*` (`port`, `delay`, `timeout`, `max_retries`, `transient_delay`, `send_proxy` and exactly one of `health_check_tcp/http/https`), `ssl_bridging`, `ignore_ssl_server_verify`, `on_marked_down_action`, `failover_host`, `host`, `max_connections`, `max_retries` | `send_proxy_v2` is deprecated: `proxy_protocol` only |
| `scaleway_lb_certificate.this[key]` | `lb_id` (ForceNew), `name`, `letsencrypt { common_name, subject_alternative_name }` (ForceNew) | `custom_certificate` not used |
| `scaleway_lb_frontend.this[key]` | `lb_id`, `backend_id` (both ForceNew), `name`, `inbound_port`, `timeout_client`, `certificate_ids`, `enable_http3`, `connection_rate_limit`, `enable_access_logs`, `external_acls = true` | |
| `scaleway_lb_acl.this["<frontend>/<acl>"]` | `frontend_id` (ForceNew), `name` (`<name>-<frontend>-<acl>`), `description`, `index`, `action { type, redirect { type, target, code } }`, `match { ip_subnet, http_filter, http_filter_value, http_filter_option, invert }` | `ips_edge_services` (exposed in `match`) |
| `scaleway_lb_route.this[key]` | `frontend_id` (ForceNew), `backend_id`, exactly one of `match_host_header`, `match_sni`, `match_path_begin`, `match_subdomains` | provider enforces the exclusivity (`ConflictsWith`); the module validates it earlier |

Private-only LB: `scaleway_lb` has no `public` toggle; the public side is `ip_ids` (Optional+Computed) and `assign_flexible_ip` (ForceNew, `ConflictsWith ip_ids`). The module sends `ip_ids = null, assign_flexible_ip = false` for a private LB (the provider tests exercise `assign_flexible_ip = false`), and `ip_ids = [...]`, `assign_flexible_ip = null` for a public one. Phase B/C must confirm on the real API that the private LB gets no public IP (the integration fixture has a private-only run; `public_endpoint` output `null`).

### 2. Module-created IPs as separate `scaleway_lb_ip` + `ip_ids`
Alternative: `assign_flexible_ip`/`assign_flexible_ipv6` on the LB. Rejected: `assign_flexible_ip` cannot be combined with an existing IP, an IP bound to the LB lifecycle cannot be used to publish DNS before the LB exists, and `release_ip` is deprecated. Separate IPs give `ip_ids` (needed by Let's Encrypt, which requires the DNS A record to exist before the certificate) and a caller-supplied variant (`ip_ids` input) for the same reason. The cyclic case (module creates the IP and a certificate in one apply, DNS record in the caller) is documented: use `ip_ids`.

### 3. Private Networks as `scaleway_lb_private_network`
The inline `private_network` block is not deprecated, but it is Optional+Computed set-typed with a DiffSuppress, and changing it needs the attach/detach dance inside `scaleway_lb`. A map of `scaleway_lb_private_network` (with `external_private_networks = true` on the LB) gives per-attachment lifecycle and keys. The provider reads `private_network_id` back as `<region>/<uuid>` with no DiffSuppress on a ForceNew argument, so the module always sends `"${scaleway_lb.this.region}/${uuid}"` (uuid extracted from either input form): no perpetual replacement. Same for `ipam_ip_ids`.

### 4. Zonal ids for sub-resources
`lb_id`, `backend_id`, `frontend_id` and `certificate_ids` are the zonal ids (`<zone>/<uuid>`) of the module's own resources, which is what the provider reads back. `ip_ids` supplied by the caller are required in zonal form (validated) because `ip_ids` is read back as `<zone>/<uuid>` and the diff suppression only reorders.

### 5. Secure defaults
`public_endpoint = false`; `ssl_compatibility_level = "modern"` (provider default is `intermediate`: DEVIATION from the provider default, documented, upgrade note for people wanting the old level); plain-HTTP frontend without redirect warns; `allow` ACL on `0.0.0.0/0`/`::/0` rejected without `allow_public_access`; `ssl_bridging` verification never disabled without an explicit flag and a warning; certificates need a public LB.

### 6. Validation and guard placement
Input-only rules and cross-key references are `validation` blocks (cross-variable references are allowed from 1.9, floor 1.11). Exposure rules involving several inputs are `precondition`s on `scaleway_lb.this`: neither private nor public; `public_ipv6` without `public_endpoint`; `ip_ids` without `public_endpoint`; `ip_ids` with `public_ipv6`; `certificates` without `public_endpoint`. Checks (warnings, `command = plan` testable because they depend only on inputs): `ssl_compatibility_old`, `backend_tls_not_verified`, `backend_without_servers`, `frontend_plain_http`, `http3_without_certificate`, `acl_wide_ranges`, `public_frontend_without_acl`.

ACL semantics (paladin review): the allow-list is `deny` + `invert = true` on the allowed subnets. `allow` + `invert = true` matches every client except the listed ones, so it is treated like `0.0.0.0/0`: rejected unless `allow_public_access = true`. `match.ips_edge_services` (provider 2.93.0) lets a Load Balancer used as an Edge Services origin accept only Edge traffic (`deny` + `ips_edge_services` + `invert`).

### 7. Certificates: Let's Encrypt only (DEVIATION decision, not a code deviation)
`custom_certificate.certificate_chain` is `Sensitive: true` and not WriteOnly (`grep -n "WriteOnly\|Sensitive" internal/services/lb/*.go` finds only that `Sensitive`). A custom chain contains the private key, so accepting it would put a secret in state, against `terraform-security`. v1.0.0 therefore supports Let's Encrypt only (the key stays at Scaleway) and states the limitation; a custom-certificate input can be added in a minor release when the provider gains `*_wo`. No `DEVIATION(...)` comment is needed in code since nothing is weakened; the README and `SECURITY.md` carry the statement.

### 8. State and no perpetual diff
State: ids, IPs (public/private), certificate fingerprint and validity, ACL/route/health-check configuration; nothing secret, no output sensitive. Diff stability: regional PN ids (Decision 3), zonal ids (4), durations sent as the user wrote them (provider `dsf.Duration` normalises), `health_check_tcp {}` always sent explicitly for a TCP check (the attribute is Optional+Computed and would otherwise flip), redirect `code` defaulted to 302 (API default), ACL `ip_subnet` `/32` handled by the provider's suppression, `tags` list ordering kept. `server_ips` order is as sent; Phase C verifies the API returns it unchanged (otherwise the module sorts).

### 9. Replacement/data safety
No data is stored by a Load Balancer; replacement means downtime and a new IP unless `ip_ids` are caller-owned. Documented in the README and input descriptions: `zone` change, removing an IPv6, removing an `ip_ids` entry replace the LB; `frontend.backend` change replaces the frontend (ACLs and routes recreated); certificate changes replace the certificate (Let's Encrypt re-issue, rate limits apply). `type` change migrates in place. No `ignore_changes` is needed.

### 10. Naming and outputs
Sub-resource names are `<name>-<key>` (ACL: `<frontend>-<acl>`). Outputs: `lb_id`, `lb_name`, `zone`, `region`, `project_id`, `public_endpoint = { ipv4, ipv6, ip_ids }` or `null`, `private_endpoint` (list of `{ id, address }` from `scaleway_lb.this.private_ips`), `connection_host` (IPv4, else IPv6, else `null`; no single `connection_port` because a Load Balancer has several frontends), `backend_ids`, `frontend_ids`, `certificate_ids`, `acl_ids`, `route_ids`, `certificates` (`id`, `status`, `common_name`, `not_valid_after`).

### 11. DEVIATION list
- `ssl_compatibility_level` default `modern` instead of the provider's `intermediate`: a deliberate secure default (`quality-security`), not a standards deviation; stated in the variable description and the README, no code comment needed.
- Custom certificates unsupported (Decision 7): scope decision under `terraform-security` (no secret in state).
- No `DEVIATION(<spec-id>)` code comment is expected (no secret input, no weakened control). Phase B confirms and updates this list.

## Phase C plan (real account, fr-par-1, approved separately)

Fixture `tests/integration` (prefix `tfmod-lb-it-<suffix>`, tag `purpose=module-test`), one apply of:
- VPC + Private Network (free), `scaleway_lb_ip` (IPv4), `scaleway_domain_record` A `lb-<suffix>.lb.tfmod-it` in zone `leminnov.net` (TTL 60; only this record; destroyed by the run; needs `DomainsDNSFullAccess`);
- the module with `type = "LB-S"`, `public_endpoint = true`, `ip_ids = [that IP]` (certificate needs the DNS record first), the Private Network attached, one backend `web` (http, port 8080, `server_ips = ["192.0.2.10"]`, HTTP health check `/`), a Let's Encrypt certificate `lb-<suffix>.lb.tfmod-it.leminnov.net`, frontend `http` :80 with a redirect ACL (scheme https, 301) and frontend `https` :443 with the certificate and HTTP/3 off.

Backend target justification: a real target (Serverless Container) costs registry/image setup and minutes of apply and adds IAM; the goal is to prove the Load Balancer, certificate, redirect and ACL wiring. The LB's own flexible IP on a closed port (the API rejects non-Scaleway server IPs, so TEST-NET `192.0.2.10` is refused, found in Phase C): the health check goes down, the LB answers HTTP 503, which proves TLS termination and the certificate chain (curl without `-k`) and the redirect (301 with `Location: https://...`). The health-check-failing state is asserted server-side (`scw lb backend get`, server state/stats not `ready`).

Assertions: `scw lb lb get` (type LB-S, status ready, ssl level modern, one IP, one private network), backend/frontend/acl/certificate listings by name, `curl` redirect and TLS (`--resolve` not needed once DNS propagates, retried with a bounded loop), sentinel secret checks (positive control first), `plan -detailed-exitcode` == 0, destroy, leftover listing for the run name (LB, IP, certificate, DNS record) LIST only. A second `MODE=owner` scenario without `public_endpoint` (private-only LB) asserts no public IP; `MODE=least` SKIPPED without its keys. Least-privilege permission sets (names verified with `scw iam permission-set list`, 2026-11-28): `LoadBalancersFullAccess`, `PrivateNetworksFullAccess`, `VPCFullAccess`, `IPAMReadOnly`, `DomainsDNSFullAccess`; the exact minimal set is confirmed in Phase C.

Cost/duration: LB-S plus IPv4 about EUR 0.02 per hour, VPC/PN/DNS record free, Let's Encrypt free; one run about 10 to 15 minutes (LB create 2 to 4 minutes, certificate issuance 1 to 3 minutes, destroy 2 to 4 minutes), under EUR 0.10. Let's Encrypt rate limit (50 certificates per registered domain per week) bounds reruns; each run uses a unique name.

### 12. Security review items (P1-P6)
P1: `run.sh` parses `tofu show -json` of the saved plan and aborts unless every `scaleway_domain_record` change is a pure create/delete in `leminnov.net` under `tfmod-it` with the run suffix; the same guard before `examples/complete`. P3: no singleton. P4: README and `SECURITY.md` state that destroying the module releases module-created IPs and leaves caller DNS dangling; the fixture reports a surviving `tfmod-it` record loudly. P5: no recipients. P6: ForceNew edits (zone, IPv6 removal, `ip_ids` removal, `frontend.backend`, certificate fields, Private Network attachment fields) are in the input descriptions and README. A public frontend with no ACL is open to the internet: stated in README/SECURITY and warned by `public_frontend_without_acl`. The public run asserts exactly `length(ip_ids)` public IPs; the private-only scenario asserts zero.

## Phase C findings (2026-11-28)

- The enum of `scaleway_lb.ssl_compatibility_level` carries a prefix (`ssl_compatibility_level_modern`): the module sends the prefixed value (caught by the unit run).
- The API refuses backend `server_ips` that are public and not Scaleway-owned (`IP not owned by Scaleway`): RFC 5737 addresses cannot be used as a dummy backend; the fixture and `examples/complete` use the Load Balancer's own flexible IP on a closed port.
- `private_ips` of the LB (IPAM) and `lb_id` of `scaleway_lb_ip` are filled after the apply; the ACL `match.http_filter_value` is read back as `[]` instead of null. None of them makes the second plan non-empty once a refresh settled them; the fixture runs one `-refresh-only` apply, asserts the drift is limited to those read-backs, then asserts an empty plan. A consumer sees the same one-time refresh drift (documented in the README); `examples/complete` (no private-endpoint output) has an empty second plan directly.

## Risks / Trade-offs

- [Provider introduction versions unverifiable from a grafted checkout] → floor `~> 2.93`, statement in README; Phase B checks the changelog.
- [Private-only LB creation with `assign_flexible_ip = false` unverified on the real API] → Phase C private-only run; fall back to documenting a limitation if the API still attaches an IP.
- [Let's Encrypt needs DNS before the certificate] → `ip_ids` input and the example/fixture pattern.
- [`server_ips` read-back order] → Phase C; sort in the module if needed.
- [Redirect ACL matching on `path_begin /`] → verified by curl in Phase C.
- [Large nested variable objects] → kept to arguments the provider reads back; deprecated ones omitted.

## Migration Plan

New module, no state to migrate. Rollback: do not release; v1.0.0 is cut only after Phase B and C pass.
