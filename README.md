<p align="center">
  <img src="https://raw.githubusercontent.com/tf-scaleway-modules/.github/main/profile/assets/modules/tf-scaleway-load-balancer-logo.png" alt="TF Scaleway Load Balancer" width="600">
</p>

# Scaleway Load Balancer Terraform Module

[![License: Apache 2.0][apache-shield]][apache]
[![OpenTofu | Terraform >= 1.11][terraform-badge]][terraform-url]
[![Scaleway provider ~> 2.93][scaleway-badge]][scaleway-url]
[![Latest release][release-badge]][release-url]

A Terraform/OpenTofu module for one Scaleway Load Balancer: private by default, public exposure only as an explicit opt-in, Private Network attachments, maps of backends, frontends, Let's Encrypt certificates, ACLs and routes, with an HTTP to HTTPS redirect, a `modern` TLS level and no secret in the state.

## Features

- **Private first**: no public IP unless `public_endpoint = true`; a Load Balancer with only a Private Network is a supported shape
- **Public exposure on demand**: module-created flexible IPv4 (+ IPv6), or your own `ip_ids` (needed when DNS must exist before a Let's Encrypt certificate)
- **Secure defaults**: `ssl_compatibility_level = "modern"`, warning on a plain-HTTP frontend without redirect, `allow` ACLs matching everyone rejected unless `allow_public_access = true`
- **Maps of everything**: backends (HTTP/TCP, health checks, sticky sessions, PROXY protocol, SSL bridging), frontends (HTTP/3, rate limit, access logs), certificates, ACLs (allow, deny, redirect), routes (host header, SNI, path)
- **No secret**: certificates are Let's Encrypt only; the private key stays at Scaleway and never reaches the state
- **Plan-time guards**: validations, preconditions and warning checks (`ssl_compatibility_old`, `backend_tls_not_verified`, `backend_without_servers`, `frontend_plain_http`, `http3_without_certificate`, `public_frontend_without_acl`, `acl_wide_ranges`)

## Quick Start

### Prerequisites

- OpenTofu >= 1.11.0 or Terraform >= 1.11.0
- A Scaleway account with API credentials configured for the `scaleway/scaleway` provider (`~> 2.93`, the version whose schema this module was written against)

### Private Load Balancer (default path)

```hcl
resource "scaleway_vpc_private_network" "this" {
  name = "app"
}

module "lb" {
  source = "git::https://github.com/tf-scaleway-modules/terraform-scaleway-load-balancer.git?ref=v1.0.0"

  name             = "my-lb"
  private_networks = { app = { pn_id = scaleway_vpc_private_network.this.id } }

  backends = {
    db = { forward_protocol = "tcp", forward_port = 5432, server_ips = ["192.168.0.10"] }
  }

  frontends = {
    db = { backend = "db", inbound_port = 5432 }
  }
}
```

### Public HTTPS with Let's Encrypt

Let's Encrypt must resolve the name to the Load Balancer, so create the IP and the DNS record first and pass the IP with `ip_ids`:

```hcl
resource "scaleway_lb_ip" "this" {}

resource "scaleway_domain_record" "this" {
  dns_zone = "example.com"
  name     = "www"
  type     = "A"
  data     = scaleway_lb_ip.this.ip_address
  ttl      = 300
}

module "lb" {
  source = "git::https://github.com/tf-scaleway-modules/terraform-scaleway-load-balancer.git?ref=v1.0.0"

  name            = "my-lb"
  public_endpoint = true
  ip_ids          = [scaleway_lb_ip.this.id]

  backends = {
    web = { forward_port = 8080, server_ips = ["192.168.0.10"], health_check = { type = "http", uri = "/healthz" } }
  }

  certificates = { site = { common_name = "www.example.com" } }

  frontends = {
    http = {
      backend      = "web"
      inbound_port = 80
      acls = {
        to-https = {
          index  = 0
          action = { type = "redirect", redirect = { type = "scheme", target = "https", code = 301 } }
          match  = { http_filter = "path_begin", http_filter_values = ["/"] }
        }
      }
    }
    https = { backend = "web", inbound_port = 443, certificates = ["site"] }
  }

  depends_on = [scaleway_domain_record.this]
}
```

Without `ip_ids`, `public_endpoint = true` creates a flexible IPv4 (and an IPv6 with `public_ipv6 = true`) for you.

### IP allow-list

The allow-list pattern is a `deny` ACL with `invert = true` on the allowed subnets: it denies everyone except them. An `allow` ACL with `invert = true` does the opposite of what it looks like (it allows everyone except the listed networks) and is rejected unless `allow_public_access = true`.

```hcl
acls = {
  office-only = {
    index  = 0
    action = { type = "deny" }
    match  = { ip_subnets = ["203.0.113.0/24"], invert = true }
  }
}
```

### Lock the Load Balancer to Edge Services

When the Load Balancer is the origin of a Scaleway Edge Services pipeline, accept Edge traffic only:

```hcl
acls = {
  edge-only = {
    index  = 0
    action = { type = "deny" }
    match  = { ips_edge_services = true, invert = true }
  }
}
```

### A public frontend without ACL is open to the internet

Every frontend of a public Load Balancer accepts connections from anywhere unless an ACL restricts it. The `public_frontend_without_acl` check warns for a frontend on a port other than 80 and 443 that has no ACL; ports 80 and 443 are assumed to be public web traffic. Prefer a private Load Balancer, or restrict the frontend with ACLs.

### Destroying the module and DNS (dangling records)

Destroying the module releases the flexible IPs it created. DNS records (A, AAAA, CNAME) that you pointed at them are not managed by the module: they are left dangling, and removing them is your job. Dangling records can be taken over by whoever is later assigned the address. IPs you pass with `ip_ids` are never released by the module.

### First refresh after the apply

The Load Balancer reads its private addresses from IPAM and its flexible IPs get their `lb_id` after the attachment, so the apply that creates a Private Network attachment can finish with an empty `private_endpoint` output. The next `plan` refreshes it (a one-time `Objects have changed outside of OpenTofu` note and a `Changes to Outputs` entry if you re-export `private_endpoint`); apply it with `tofu apply -refresh-only` and the plan is empty from then on. Nothing else drifts.

### Replacement (destructive edits)

Review the plan for `forces replacement`; none of these edits is blocked by the module:

| Change | Result |
|--------|--------|
| `zone` | replaces the Load Balancer, new public IPs (unless `ip_ids`), and every backend, frontend, certificate, ACL and route |
| removing `public_ipv6`, or an entry of `ip_ids` | replaces the Load Balancer |
| `public_endpoint` from `true` to `false` | replaces the Load Balancer (the public IPs are released) |
| a `private_networks` entry (`pn_id`, `ipam_ip_id`) | replaces that attachment |
| `frontends.<key>.backend` | replaces the frontend and its ACLs |
| `certificates.<key>` names | replaces the certificate (re-issue; Let's Encrypt rate limits apply) |
| `type` | migrated in place |
| backend, health check, timeouts, ACL, route values | updated in place |

### What lands in state

Ids, public and private IP addresses, certificate fingerprints and validity dates, and the ACL, route and health-check configuration. **No secret**: the module has no secret-bearing input and no sensitive output. Custom (PEM) certificates are not supported in v1.0.0: the provider argument `certificate_chain` is not write-only and a chain carries the private key, so it would be stored in the state. See [SECURITY.md](SECURITY.md).

### Input reference

| Input | Notes |
|-------|-------|
| `name` | Required; prefix of the names of the objects (`<name>-<key>`) |
| `type`, `ssl_compatibility_level` | `LB-S` (default), `LB-GP-M`, `LB-GP-L`, `LB-GP-XL`; `modern` (default), `intermediate`, `old` |
| `public_endpoint`, `public_ipv6`, `ip_ids` | Public exposure opt-in, IPv6 on module-created IPs, caller-supplied flexible IPs (`<zone>/<uuid>`) |
| `private_networks` | Map of `{ pn_id, ipam_ip_id }`, at most 8 |
| `backends`, `certificates`, `frontends`, `routes` | Maps keyed by a stable reference; frontends reference backend and certificate keys, ACLs are nested in `frontends` |
| `allow_public_access` | Acknowledges `allow` ACLs matching everyone |
| `project_id`, `zone`, `description`, `tags` | Placement and metadata (`null` uses the provider defaults) |

Outputs: `lb_id`, `lb_name`, `zone`, `region`, `project_id`, `public_endpoint`, `private_endpoint`, `connection_host`, `backend_ids`, `frontend_ids`, `certificate_ids`, `acl_ids`, `route_ids`, `certificates`.

## Examples

- [Minimal](./examples/minimal/) - private Load Balancer with one TCP backend
- [Complete](./examples/complete/) - public LB-S with a Let's Encrypt certificate, HTTP to HTTPS redirect, host route and optional allow-list

## Compatibility

Records what was applied against a real account before each release (see [TESTING.md](TESTING.md)).

| Module | OpenTofu | Terraform | Provider | Examples applied |
|--------|----------|-----------|----------|------------------|
| 1.0.0 | 1.13.10 (validate, unit tests, integration, example); Terraform 1.17.2 validates the module and examples | 1.17.2 (validate only) | 2.93.0 | Applied 2026-11-28 in fr-par-1: integration fixture `owner` (three `LB-S`: public with supplied IP, DNS record, Let's Encrypt certificate, HTTP to HTTPS redirect (301), HTTPS with a verified certificate (503 from a failing dummy backend); private-only with 0 public IPs; module-created IPv4+IPv6 with an allow-list ACL; apply in about 1 to 2 minutes, empty second plan after one refresh, destroyed, no leftover) and `examples/complete` (`mise run test-examples`: apply in about 1 minute, route created, curl 301 and verified HTTPS, empty second plan after one refresh, destroyed, no leftover). `minimal` example, `least` mode, custom certificates, Edge Services lock, and HTTP/3 untested against a real account (host-header routing is created by the fixture but not exercised with traffic) |

CI validates the module and every example on OpenTofu and Terraform and runs the unit suite on OpenTofu.

## Testing

See [TESTING.md](TESTING.md): `mise run test` (unit), `mise run test-integration` (real account).

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
|------|---------|
| <a name="requirement_terraform"></a> [terraform](#requirement\_terraform) | >= 1.11.0 |
| <a name="requirement_scaleway"></a> [scaleway](#requirement\_scaleway) | ~> 2.93 |

## Providers

| Name | Version |
|------|---------|
| <a name="provider_scaleway"></a> [scaleway](#provider\_scaleway) | ~> 2.93 |

## Modules

No modules.

## Resources

| Name | Type |
|------|------|
| [scaleway_lb.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/lb) | resource |
| [scaleway_lb_acl.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/lb_acl) | resource |
| [scaleway_lb_backend.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/lb_backend) | resource |
| [scaleway_lb_certificate.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/lb_certificate) | resource |
| [scaleway_lb_frontend.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/lb_frontend) | resource |
| [scaleway_lb_ip.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/lb_ip) | resource |
| [scaleway_lb_private_network.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/lb_private_network) | resource |
| [scaleway_lb_route.this](https://registry.terraform.io/providers/scaleway/scaleway/latest/docs/resources/lb_route) | resource |

## Inputs

| Name | Description | Type | Default | Required |
|------|-------------|------|---------|:--------:|
| <a name="input_allow_public_access"></a> [allow\_public\_access](#input\_allow\_public\_access) | Safety flag that allows an `allow` ACL matching everyone (`0.0.0.0/0`, `::/0`, or `invert = true`) and silences the warning about very wide allow ranges. For an IP allow-list use a `deny` ACL with `invert = true` on the allowed subnets instead. | `bool` | `false` | no |
| <a name="input_backends"></a> [backends](#input\_backends) | Backends keyed by a stable reference (`^[a-z][a-z0-9-]{0,30}$`), each created as `<name>-<key>`:<br/>`forward_protocol` (`http` default or `tcp`), `forward_port`, `forward_port_algorithm` (`roundrobin` default, `leastconn`, `first`), `server_ips` (IPv4/IPv6, default none; the API accepts only private addresses and Scaleway-owned public addresses),<br/>`sticky_sessions` (`none` default, `cookie` with `sticky_sessions_cookie_name`, `table`), `proxy_protocol` (`none` default, `v1`, `v2`, `v2_ssl`, `v2_ssl_cn`),<br/>`timeout_server` (`5m`), `timeout_connect` (`5s`), `timeout_tunnel` (`15m`), `ssl_bridging` (TLS to the servers, `false`), `ignore_ssl_server_verify` (needs `ssl_bridging`, raises a warning),<br/>`on_marked_down_action` (`none` or `shutdown_sessions`), `failover_host`, `host`, `max_connections`, `max_retries` (3), and `health_check`:<br/>`type` (`tcp` default, `http`, `https`), `port` (default `forward_port`), `delay` (`60s`), `timeout` (`30s`), `max_retries` (2), `transient_delay` (`0.5s`), `send_proxy`,<br/>and for http/https `uri` (`/`), `method` (`GET`), `code` (200), `host_header`, `sni` (https). Durations look like `500ms`, `5s`, `2m`, `1h`.<br/>Changing the Load Balancer (zone) replaces every backend. | <pre>map(object({<br/>    forward_protocol            = optional(string, "http")<br/>    forward_port                = number<br/>    forward_port_algorithm      = optional(string, "roundrobin")<br/>    server_ips                  = optional(list(string), [])<br/>    sticky_sessions             = optional(string, "none")<br/>    sticky_sessions_cookie_name = optional(string)<br/>    proxy_protocol              = optional(string, "none")<br/>    timeout_server              = optional(string, "5m")<br/>    timeout_connect             = optional(string, "5s")<br/>    timeout_tunnel              = optional(string, "15m")<br/>    ssl_bridging                = optional(bool, false)<br/>    ignore_ssl_server_verify    = optional(bool, false)<br/>    on_marked_down_action       = optional(string, "none")<br/>    failover_host               = optional(string)<br/>    host                        = optional(string)<br/>    max_connections             = optional(number)<br/>    max_retries                 = optional(number, 3)<br/>    health_check = optional(object({<br/>      type            = optional(string, "tcp")<br/>      port            = optional(number)<br/>      delay           = optional(string, "60s")<br/>      timeout         = optional(string, "30s")<br/>      max_retries     = optional(number, 2)<br/>      transient_delay = optional(string, "0.5s")<br/>      send_proxy      = optional(bool, false)<br/>      uri             = optional(string, "/")<br/>      method          = optional(string, "GET")<br/>      code            = optional(number, 200)<br/>      host_header     = optional(string)<br/>      sni             = optional(string)<br/>    }), {})<br/>  }))</pre> | `{}` | no |
| <a name="input_certificates"></a> [certificates](#input\_certificates) | Let's Encrypt certificates keyed by a stable reference (`^[a-z][a-z0-9-]{0,30}$`), each created as `<name>-<key>`: `common_name` and `subject_alternative_names` (default none) are lowercase fully qualified domain names without wildcard, and must already resolve to the public IP of the Load Balancer (use `ip_ids` to create the DNS record first). Requires `public_endpoint = true`. Custom (PEM) certificates are not supported: their private key would land in the state. Changing a name REPLACES the certificate (re-issue, Let's Encrypt rate limits apply). | <pre>map(object({<br/>    common_name               = string<br/>    subject_alternative_names = optional(list(string), [])<br/>  }))</pre> | `{}` | no |
| <a name="input_description"></a> [description](#input\_description) | Description of the Load Balancer. | `string` | `null` | no |
| <a name="input_frontends"></a> [frontends](#input\_frontends) | Frontends keyed by a stable reference (`^[a-z][a-z0-9-]{0,30}$`), each created as `<name>-<key>`:<br/>`backend` (key of `backends`), `inbound_port` (1-65535, unique), `certificates` (keys of `certificates`, default none), `timeout_client` (`10m`),<br/>`enable_http3` (`false`, needs a certificate), `connection_rate_limit` (new connections per second, default none), `enable_access_logs` (`false`) and `acls`.<br/>WARNING: a frontend on a public Load Balancer is open to the internet unless an ACL restricts it. Changing `backend` REPLACES the frontend and its ACLs.<br/>`acls` is a map keyed like the others, each created as `<frontend key>-<acl key>`: `index` (unique per frontend, ascending evaluation order), `description`,<br/>`action` = `{ type = allow|deny|redirect, redirect = { type = scheme|location, target, code = 302 } }` and<br/>`match` = `{ ip_subnets, ips_edge_services, http_filter (acl_http_filter_none|path_begin|path_end|regex|http_header_match), http_filter_values, http_filter_option, invert }`.<br/>IP allow-list: `deny` with `invert = true` on the allowed subnets (an `allow` ACL with `invert = true` matches everyone else and needs `allow_public_access = true`).<br/>Lock to Edge Services: `deny` with `ips_edge_services = true` and `invert = true`. HTTP to HTTPS: `redirect` `scheme` `https` code 301 matching `path_begin` `/`. | <pre>map(object({<br/>    backend               = string<br/>    inbound_port          = number<br/>    certificates          = optional(list(string), [])<br/>    timeout_client        = optional(string, "10m")<br/>    enable_http3          = optional(bool, false)<br/>    connection_rate_limit = optional(number)<br/>    enable_access_logs    = optional(bool, false)<br/>    acls = optional(map(object({<br/>      index       = number<br/>      description = optional(string)<br/>      action = object({<br/>        type = string<br/>        redirect = optional(object({<br/>          type   = string<br/>          target = string<br/>          code   = optional(number, 302)<br/>        }))<br/>      })<br/>      match = object({<br/>        ip_subnets         = optional(list(string), [])<br/>        ips_edge_services  = optional(bool, false)<br/>        http_filter        = optional(string, "acl_http_filter_none")<br/>        http_filter_values = optional(list(string), [])<br/>        http_filter_option = optional(string)<br/>        invert             = optional(bool, false)<br/>      })<br/>    })), {})<br/>  }))</pre> | `{}` | no |
| <a name="input_ip_ids"></a> [ip\_ids](#input\_ip\_ids) | Flexible IPs created outside the module (`scaleway_lb_ip`) to attach, each in the zonal form `<zone>/<uuid>` of the `scaleway_lb_ip` id; requires `public_endpoint = true` and makes the module create none. Use it when DNS must exist before a Let's Encrypt certificate, or to keep the addresses across a destroy (the module never releases them). Removing an entry REPLACES the Load Balancer. | `list(string)` | `[]` | no |
| <a name="input_name"></a> [name](#input\_name) | Name of the Load Balancer, used as the prefix of the names of its backends, frontends, certificates and ACLs (`<name>-<key>`). Must start with a letter, contain only letters, numbers and hyphens, and be 1 to 63 characters long. | `string` | n/a | yes |
| <a name="input_private_networks"></a> [private\_networks](#input\_private\_networks) | Private Networks to attach, keyed by a stable reference (at most 8): `pn_id` is the Private Network id (UUID, or `<region>/<uuid>` as returned by `scaleway_vpc_private_network`) and `ipam_ip_id` optionally a pre-reserved IPAM IP (same forms); without it IPAM assigns the address. The module always sends the regional form the provider reads back. Changing an attachment REPLACES it (a short connectivity gap on that network). | <pre>map(object({<br/>    pn_id      = string<br/>    ipam_ip_id = optional(string)<br/>  }))</pre> | `{}` | no |
| <a name="input_project_id"></a> [project\_id](#input\_project\_id) | Scaleway Project ID (UUID) in which the Load Balancer and its IPs are created. `null` uses the default project of the provider configuration; the project actually used is exposed by the `project_id` output. | `string` | `null` | no |
| <a name="input_public_endpoint"></a> [public\_endpoint](#input\_public\_endpoint) | Explicit opt-in for public exposure. `false` (default) gives the Load Balancer no public IP: it is reachable through its Private Networks only. `true` attaches flexible public IPs (created by the module, or `ip_ids`). WARNING: every public frontend without an ACL is open to the internet, and changing this from `true` to `false` REPLACES the Load Balancer (the public IPs it created are released). Destroying the module releases the IPs it created; DNS records you pointed at them are left dangling and removing them is your job. | `bool` | `false` | no |
| <a name="input_public_ipv6"></a> [public\_ipv6](#input\_public\_ipv6) | Also create a flexible IPv6 address with `public_endpoint = true` (the IPv4 is always created). Removing it later REPLACES the Load Balancer. Not combinable with `ip_ids`: supply the IPv6 address there instead. | `bool` | `false` | no |
| <a name="input_routes"></a> [routes](#input\_routes) | Routes keyed by a stable reference (`^[a-z][a-z0-9-]{0,30}$`) sending the requests of a frontend that match to another backend: `frontend` (key of `frontends`), `backend` (key of `backends`), exactly one of `match_host_header`, `match_sni` (TLS SNI) or `match_path_begin`, and `match_subdomains` (default `false`). | <pre>map(object({<br/>    frontend          = string<br/>    backend           = string<br/>    match_host_header = optional(string)<br/>    match_sni         = optional(string)<br/>    match_path_begin  = optional(string)<br/>    match_subdomains  = optional(bool, false)<br/>  }))</pre> | `{}` | no |
| <a name="input_ssl_compatibility_level"></a> [ssl\_compatibility\_level](#input\_ssl\_compatibility\_level) | Minimal TLS version and ciphers accepted by the frontends: `modern` (default, TLS 1.3 and strong ciphers), `intermediate` (the provider default) or `old` (obsolete protocols, raises the `ssl_compatibility_old` warning). | `string` | `"modern"` | no |
| <a name="input_tags"></a> [tags](#input\_tags) | Tags applied to the Load Balancer and its flexible IPs, each of the form `key=value` (for example `env=prod`). | `list(string)` | `[]` | no |
| <a name="input_type"></a> [type](#input\_type) | Load Balancer type: `LB-S` (smallest, default), `LB-GP-M`, `LB-GP-L` or `LB-GP-XL`. A type change migrates the Load Balancer in place. | `string` | `"LB-S"` | no |
| <a name="input_zone"></a> [zone](#input\_zone) | Scaleway zone of the Load Balancer, for example `fr-par-1`. `null` uses the zone of the provider configuration. WARNING: changing it REPLACES the Load Balancer (new public IPs unless `ip_ids` are supplied) and every backend, frontend, certificate, ACL and route. | `string` | `null` | no |

## Outputs

| Name | Description |
|------|-------------|
| <a name="output_acl_ids"></a> [acl\_ids](#output\_acl\_ids) | IDs of the ACLs, keyed `<frontend key>/<acl key>`. |
| <a name="output_backend_ids"></a> [backend\_ids](#output\_backend\_ids) | IDs of the backends, keyed like the `backends` input. |
| <a name="output_certificate_ids"></a> [certificate\_ids](#output\_certificate\_ids) | IDs of the Let's Encrypt certificates, keyed like the `certificates` input. |
| <a name="output_certificates"></a> [certificates](#output\_certificates) | Let's Encrypt certificates keyed like the input: `id`, `status` (`ready` once issued), `common_name` and `not_valid_after`. Public data, not sensitive. |
| <a name="output_connection_host"></a> [connection\_host](#output\_connection\_host) | The public IPv4 address (else IPv6) of the Load Balancer, null when it is private. A Load Balancer has several frontends, so there is no single connection port: see `frontend_ids` and your `frontends` input. |
| <a name="output_frontend_ids"></a> [frontend\_ids](#output\_frontend\_ids) | IDs of the frontends, keyed like the `frontends` input. |
| <a name="output_lb_id"></a> [lb\_id](#output\_lb\_id) | The ID of the Load Balancer, in the form `<zone>/<uuid>`. |
| <a name="output_lb_name"></a> [lb\_name](#output\_lb\_name) | The name of the Load Balancer. |
| <a name="output_private_endpoint"></a> [private\_endpoint](#output\_private\_endpoint) | Private addresses (`id`, `address`) the Load Balancer holds on its Private Networks, an empty list without attachment. |
| <a name="output_project_id"></a> [project\_id](#output\_project\_id) | The ID of the Scaleway project of the Load Balancer (the provider default project when the project\_id input is null). |
| <a name="output_public_endpoint"></a> [public\_endpoint](#output\_public\_endpoint) | Public addresses of the Load Balancer (`ipv4`, `ipv6`, both null when absent), null when `public_endpoint = false`. Destroying the module releases the IPs it created: DNS records pointing at them are left dangling. |
| <a name="output_region"></a> [region](#output\_region) | The region of the Load Balancer. |
| <a name="output_route_ids"></a> [route\_ids](#output\_route\_ids) | IDs of the routes, keyed like the `routes` input. |
| <a name="output_zone"></a> [zone](#output\_zone) | The zone of the Load Balancer. |
<!-- END_TF_DOCS -->

## License

Licensed under the Apache License, Version 2.0. See [LICENSE](LICENSE) for details.

Copyright 2026 - This module is independently maintained and not affiliated with Scaleway.

## Disclaimer

This module is provided "as is" without warranty of any kind. Always test in non-production environments first.

---

[apache-shield]: https://img.shields.io/badge/License-Apache%202.0-blue
[apache]: https://opensource.org/licenses/Apache-2.0
[terraform-badge]: https://img.shields.io/badge/OpenTofu%20%7C%20Terraform-%E2%89%A5%201.11-7B42BC
[terraform-url]: https://opentofu.org
[scaleway-badge]: https://img.shields.io/badge/Scaleway%20provider-~%3E%202.93-4F0599
[scaleway-url]: https://registry.terraform.io/providers/scaleway/scaleway/latest
[release-badge]: https://img.shields.io/github/v/release/tf-scaleway-modules/terraform-scaleway-load-balancer?sort=semver&logo=github
[release-url]: https://github.com/tf-scaleway-modules/terraform-scaleway-load-balancer/releases
