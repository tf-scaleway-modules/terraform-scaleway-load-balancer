# Proposal

## Why

Leminnov consumers need a pinned, secure-by-default way to put one Scaleway Load Balancer in front of their workloads, in the same family as the other `scaleway-*` modules. A Load Balancer is only useful once its IPs, Private Network attachments, backends, frontends, certificates, ACLs and routes agree with each other; the raw provider resources leave those cross-references, the HTTP to HTTPS redirect, the public-exposure opt-in and the provider's read-back quirks (regional Private Network ids, zonal IP ids, `/32` ACL normalisation) to every caller. The module encodes them once.

## What Changes

- New module `scaleway-load-balancer`, **v1.0.0** (semver **major 1.0.0**, first release per `terraform-versioning`; no existing input or output changes, nothing to migrate).
- One Load Balancer (`scaleway_lb.this`), type `LB-S` by default, `ssl_compatibility_level = "modern"` by default (the provider default is `intermediate`).
- Public exposure is an explicit opt-in (`public_endpoint`, default `false`): module-created flexible IPv4 (+ optional IPv6) or caller-supplied `ip_ids`. A Load Balancer with only Private Networks and no public IP is a supported shape.
- Private Network attachments as a map (`private_networks`, `scaleway_lb_private_network`).
- Maps of backends, frontends, Let's Encrypt certificates, frontend ACLs and routes, each keyed by a caller-chosen key and cross-referenced by key.
- Secure defaults: HTTPS-first checks (plain HTTP frontend without redirect warns), an `allow` ACL matching `0.0.0.0/0` or `::/0` is rejected unless `allow_public_access = true`, backend TLS verification is never disabled silently.
- Plan-time guards (preconditions, validations, checks), outputs for ids, endpoints and the maps of created objects, examples `minimal` and `complete`, unit tests (mock provider), an integration fixture against a real account, the standard repository kit.
- **Not in v1.0.0**: custom (PEM) certificates. `scaleway_lb_certificate.custom_certificate.certificate_chain` is `Sensitive` but not write-only in provider 2.93.0, so a caller-supplied chain (which carries the private key) would land in state. Let's Encrypt keeps the key at Scaleway. Documented as a non-goal, see design `DEVIATION(terraform-security)` discussion.

### State

No secret lands in state. State holds ids, IP addresses, certificate fingerprints, validity dates and ACL/route configuration (none sensitive). No secret-bearing input exists (no write-only argument is needed).

## Capabilities

### New Capabilities
- `module-contract`: supported tool and provider versions, input and output contract, defaults and types, no provider/backend block, what lands in state, unit/integration/CI test contract.
- `load-balancer`: the Load Balancer itself: type, SSL compatibility level, zone, optional public IPs (module-created or supplied), Private Network attachments, exposure guards and warnings.
- `backends`: backends map: forwarding, servers, health checks, sticky sessions, PROXY protocol, SSL bridging, timeouts.
- `frontends`: frontends map and routes map: inbound port, backend and certificate references, timeouts, HTTP/3, rate limit, access logs, host/SNI/path routing, plain-HTTP warning.
- `certificates-and-acls`: Let's Encrypt certificates and per-frontend ACLs (allow, deny, redirect), the HTTP to HTTPS redirect and the wide-allow guard.

### Modified Capabilities

None (greenfield repository).

## Impact

- New files only: `main.tf`, `variables.tf`, `outputs.tf`, `versions.tf`, `checks.tf`, `tests/`, `examples/`, `README.md` and repository kit; `openspec/specs/*` after archive.
- Provider `scaleway/scaleway ~> 2.93`; OpenTofu/Terraform `>= 1.11.0`.
- Real-account test (Phase C): one LB-S, one flexible IP, one Let's Encrypt certificate, one DNS record in `tfmod-it.leminnov.net`; under EUR 0.10 for a ~15 minute run.
