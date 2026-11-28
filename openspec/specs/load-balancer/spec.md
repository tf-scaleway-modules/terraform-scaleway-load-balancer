# load-balancer Specification

## Purpose
The Load Balancer itself: placement, type, SSL compatibility level, optional public flexible IPs, Private Network attachments, the exposure guards and the endpoint outputs.

## Requirements

### Requirement: Placement and identity validation
`project_id` SHALL be a UUID or `null`, `zone` SHALL be `null` or one of `fr-par-1`, `fr-par-2`, `nl-ams-1`, `nl-ams-2`, `nl-ams-3`, `pl-waw-1`, `pl-waw-2`, `pl-waw-3`, `name` SHALL start with a letter, contain letters, digits and hyphens and be 1 to 63 characters, and each tag SHALL be `key=value`.

#### Scenario: Invalid project id
- **WHEN** `project_id = "abc"`
- **THEN** the plan is rejected with "Project ID must be a valid UUID format."

#### Scenario: Zone without Load Balancer offer
- **WHEN** `zone = "fr-par-3"`
- **THEN** the plan is rejected with "Zone must be one of: fr-par-1, fr-par-2, nl-ams-1, nl-ams-2, nl-ams-3, pl-waw-1, pl-waw-2, pl-waw-3."

#### Scenario: Invalid name
- **WHEN** `name = "1-lb"`
- **THEN** the plan is rejected with "Name must start with a letter, contain only letters, numbers, and hyphens, and be 1-63 characters."

#### Scenario: Invalid tag
- **WHEN** `tags = ["env"]`
- **THEN** the plan is rejected with "Each tag must be of the form key=value."

### Requirement: Load Balancer type and SSL level
The module SHALL create one `scaleway_lb.this` of `type` `LB-S` (default), `LB-GP-M`, `LB-GP-L` or `LB-GP-XL`, with `ssl_compatibility_level` `modern` (default), `intermediate` or `old`. Changing `type` migrates in place.

#### Scenario: Defaults
- **WHEN** only `name` and a private network are set
- **THEN** the Load Balancer is `LB-S` with SSL compatibility level `modern`

#### Scenario: Unknown type
- **WHEN** `type = "LB-XL"`
- **THEN** the plan is rejected with "type must be one of: LB-S, LB-GP-M, LB-GP-L, LB-GP-XL."

#### Scenario: Unknown SSL level
- **WHEN** `ssl_compatibility_level = "strict"`
- **THEN** the plan is rejected with "ssl_compatibility_level must be one of: modern, intermediate, old."

### Requirement: Weak SSL level warning
A `check "ssl_compatibility_old"` SHALL warn, without blocking the plan, when `ssl_compatibility_level = "old"`.

#### Scenario: Old level
- **WHEN** `ssl_compatibility_level = "old"`
- **THEN** the plan succeeds and the check reports "ssl_compatibility_level = old allows obsolete TLS versions and ciphers. Use modern unless a legacy client requires it."

#### Scenario: Default level
- **WHEN** `ssl_compatibility_level` is left at its default
- **THEN** the check raises no warning

### Requirement: Explicit public exposure
`public_endpoint` (default `false`) SHALL be the opt-in for public exposure. With `false` and no `ip_ids`, the Load Balancer MUST have no public IP and no flexible IP is created. A Load Balancer MUST have a Private Network or `public_endpoint = true`.

#### Scenario: Private only
- **WHEN** `public_endpoint = false` and one Private Network is attached
- **THEN** no `scaleway_lb_ip` is planned and the Load Balancer has no public address

#### Scenario: Public turned off
- **WHEN** the `public_endpoint` input description is read
- **THEN** it states that changing `true` to `false` replaces the Load Balancer

#### Scenario: Neither private nor public
- **WHEN** `public_endpoint = false` and `private_networks = {}`
- **THEN** the plan is rejected with "Attach a private network or set public_endpoint = true."

### Requirement: Module-created flexible IPs
With `public_endpoint = true` and empty `ip_ids`, the module SHALL create one flexible IPv4 (`scaleway_lb_ip`) and, when `public_ipv6 = true`, one flexible IPv6, tagged with `tags`, and attach them to the Load Balancer. Removing the IPv6 later replaces the Load Balancer.

#### Scenario: IPv4 only
- **WHEN** `public_endpoint = true`
- **THEN** one flexible IPv4 is planned and exposed as `public_endpoint.ipv4`; `public_endpoint.ipv6` is `null`

#### Scenario: Dual stack
- **WHEN** `public_endpoint = true` and `public_ipv6 = true`
- **THEN** a flexible IPv6 is also planned and exposed as `public_endpoint.ipv6`

#### Scenario: IPv6 without public endpoint
- **WHEN** `public_ipv6 = true` and `public_endpoint = false`
- **THEN** the plan is rejected with "public_ipv6 requires public_endpoint = true."

### Requirement: Caller-supplied flexible IPs
`ip_ids` SHALL let the caller attach flexible IPs created elsewhere (for example to publish DNS before a Let's Encrypt certificate). Each id MUST be in zonal form `<zone>/<uuid>`, `ip_ids` requires `public_endpoint = true`, and it excludes `public_ipv6` (supply both address families in `ip_ids` instead). The module then creates no IP.

#### Scenario: Supplied IP
- **WHEN** `public_endpoint = true` and `ip_ids = ["fr-par-1/<uuid>"]`
- **THEN** no `scaleway_lb_ip` is planned and the Load Balancer uses that IP

#### Scenario: Bare UUID
- **WHEN** `ip_ids = ["<uuid>"]`
- **THEN** the plan is rejected with "Each ip_ids entry must be a zonal id <zone>/<uuid> (the id of scaleway_lb_ip)."

#### Scenario: ip_ids without public endpoint
- **WHEN** `ip_ids` is not empty and `public_endpoint = false`
- **THEN** the plan is rejected with "ip_ids requires public_endpoint = true."

#### Scenario: ip_ids with public_ipv6
- **WHEN** `ip_ids` is not empty and `public_ipv6 = true`
- **THEN** the plan is rejected with "ip_ids cannot be combined with public_ipv6: supply the IPv6 address in ip_ids."

### Requirement: Private Network attachments
`private_networks` SHALL be a map (at most 8 entries, key `^[a-z][a-z0-9-]{0,30}$`) of `{ pn_id, ipam_ip_id }`. `pn_id` and `ipam_ip_id` MUST be a UUID, optionally prefixed by its region (`fr-par/<uuid>`); the module sends the regional form so the second plan is empty. Without `ipam_ip_id` IPAM assigns the address.

#### Scenario: Attachment
- **WHEN** `private_networks = { app = { pn_id = "<uuid>" } }`
- **THEN** one attachment is planned with `<region>/<uuid>` and IPAM assigns the address

#### Scenario: Invalid Private Network id
- **WHEN** `pn_id = "pn-1"`
- **THEN** the plan is rejected with "pn_id and ipam_ip_id must be a UUID, optionally prefixed by its region (<region>/<uuid>)."

#### Scenario: Too many attachments
- **WHEN** nine entries are given
- **THEN** the plan is rejected with "At most 8 private networks can be attached."

#### Scenario: Invalid key
- **WHEN** a key is `App_Net`
- **THEN** the plan is rejected with "Keys must start with a lowercase letter and contain only lowercase letters, digits and hyphens (1-31 characters)."

### Requirement: Private endpoint
The `private_endpoint` output SHALL list the private addresses (`id`, `address`) the Load Balancer holds on its Private Networks, and be an empty list without attachment. IPAM can lag behind the attachment: on the apply that creates it the list can still be empty and is filled by the next refresh, which is the only change a second plan then reports (README).

#### Scenario: Attached
- **WHEN** one Private Network is attached
- **THEN** `private_endpoint` has the private address assigned by IPAM

### Requirement: Destructive edits and dangling DNS
Changing `zone`, removing an IPv6 address, removing an entry of `ip_ids`, or changing a Private Network attachment SHALL replace the Load Balancer or the attachment; the input descriptions and the README SHALL say so. Destroying the module releases the module-created flexible IPs: caller DNS records (A/AAAA/CNAME) pointing at them are left dangling and removing them is the caller's job. IPs supplied through `ip_ids` are never released by the module.

#### Scenario: Documented replacement
- **WHEN** the `zone` input description is read
- **THEN** it states that changing the zone replaces the Load Balancer

#### Scenario: Supplied IP survives
- **WHEN** a module using `ip_ids` is destroyed
- **THEN** the supplied flexible IP still exists
