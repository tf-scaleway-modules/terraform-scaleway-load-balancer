# Security

## Reporting a vulnerability

Do not open a public issue. Report it privately through
[GitHub private vulnerability reporting](https://github.com/tf-scaleway-modules/terraform-scaleway-load-balancer/security/advisories/new).
See the [organization security policy](https://github.com/tf-scaleway-modules/.github/blob/main/SECURITY.md)
for scope and response times.

## What lands in state

| Item | In state | In plan file | Mitigation |
|------|----------|--------------|------------|
| Load Balancer, backend, frontend, ACL, route ids | Yes (not secret) | Yes | None needed |
| Flexible and private IP addresses | Yes (network addresses, not secret) | Yes | None needed |
| `certificates` (id, status, fingerprint, validity dates) | Yes (public data, not sensitive) | Yes | None needed |
| ACL subnets, health-check and backend configuration | Yes (not secret) | Yes | None needed |

The module has no secret-bearing input and no sensitive output. Certificates are Let's Encrypt only: the private key is generated and held by Scaleway and never reaches Terraform. Custom certificates are not supported in v1.0.0 because `custom_certificate.certificate_chain` of `scaleway_lb_certificate` is `Sensitive` but not write-only in provider v2.93.0 (`grep -n "WriteOnly\|Sensitive" internal/services/lb/*.go` finds only that `Sensitive`), and a custom chain carries the private key: accepting it would store a secret in state. A custom-certificate input can follow in a minor release when the provider offers a `*_wo` argument.

Treat saved plan files as secrets anyway and never persist or upload them. State must be stored encrypted with restricted access. `*.tfstate*`, `*.tfvars` and plan files must never be committed.

## Network exposure

A Load Balancer is private (Private Network attachments only) unless `public_endpoint = true`, which creates (or attaches, with `ip_ids`) flexible public IPs. Let's Encrypt certificates need a public Load Balancer. **A public frontend with no ACL is open to the whole internet** (the `public_frontend_without_acl` check warns for ports other than 80 and 443). The IP allow-list pattern is a `deny` ACL with `invert = true` on the allowed subnets; an `allow` ACL that matches `0.0.0.0/0` or `::/0`, or that is inverted (it then allows everyone except the listed networks), is rejected unless `allow_public_access = true`; very wide non-inverted allow ranges (IPv4 prefix shorter than /8, IPv6 shorter than /16) raise the `acl_wide_ranges` warning. `match.ips_edge_services` with `deny` + `invert` locks a Load Balancer used as an Edge Services origin to Edge traffic. `ssl_compatibility_level` defaults to `modern`; `old` raises `ssl_compatibility_old`. A frontend that serves plain HTTP without a redirect raises `frontend_plain_http`, and a backend that skips TLS verification of its servers raises `backend_tls_not_verified`.

## Dangling DNS

Destroying the module releases the flexible IPs it created. DNS records (A, AAAA, CNAME) that point at them are not managed by the module and are left dangling; removing them is the caller's job, otherwise whoever is later assigned the address receives the traffic (and could obtain certificates) for that name. IPs passed with `ip_ids` are never released by the module. The integration fixture refuses any DNS change outside one `A` record under `tfmod-it.leminnov.net` with the run suffix (`tests/integration/dns_guard.py`) and reports a surviving record loudly.

## Destructive edits

Changing `zone`, removing `public_ipv6` or an `ip_ids` entry, turning `public_endpoint` off, changing a Private Network attachment, a frontend's `backend` or a certificate's names replaces the object (see the README table). The module cannot read the prior state, so it cannot refuse a replacement itself: review the plan for `forces replacement`.

## Least privilege for the integration test

The `least` mode of `tests/integration/run.sh` uses keys limited to what the fixture touches. Candidate IAM permission sets (names verified with `scw iam permission-set list` on 2026-11-28): `LoadBalancersFullAccess`, `PrivateNetworksFullAccess`, `VPCFullAccess`, `IPAMReadOnly` and `DomainsDNSFullAccess`, scoped to the sandbox project (the DNS zone is organisation-level: confirm its scoping in Phase C). The exact minimal set is confirmed by the Phase C `least` run; until the least-privilege keys exist the mode prints `SKIPPED`. The CI keys (`SCW_*` and `SCW_*_LEAST`) are secrets of the GitHub environment `scaleway-sandbox` (restricted to `main` and `v*` tags), which only the `integration` workflow declares, and to the sandbox project, rotated at least yearly, and never printed or passed on a command line.
