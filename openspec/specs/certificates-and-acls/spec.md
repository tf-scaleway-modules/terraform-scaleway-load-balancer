# certificates-and-acls Specification

## Purpose
Let's Encrypt certificates and per-frontend ACLs (allow, deny, redirect): the HTTP to HTTPS redirect, the wide-allow guard and the ACL ordering rules.

## Requirements

### Requirement: Let's Encrypt certificates
`certificates` SHALL be a map keyed `^[a-z][a-z0-9-]{0,30}$`; each entry creates one `scaleway_lb_certificate` named `<name>-<key>` of type Let's Encrypt with `common_name` and `subject_alternative_names` (default `[]`). Names MUST be lowercase fully qualified domain names without wildcard. The module SHALL NOT accept a custom (PEM) certificate. Certificates require a public Load Balancer.

#### Scenario: Certificate
- **WHEN** `certificates = { site = { common_name = "lb.example.com" } }` and `public_endpoint = true`
- **THEN** one Let's Encrypt certificate for that name is planned

#### Scenario: Wildcard name
- **WHEN** `common_name = "*.example.com"`
- **THEN** the plan is rejected with "certificates: common_name and subject_alternative_names must be lowercase fully qualified domain names without wildcard."

#### Scenario: Certificate on a private Load Balancer
- **WHEN** `certificates` is not empty and `public_endpoint = false`
- **THEN** the plan is rejected with "certificates requires public_endpoint = true: Let's Encrypt must reach the Load Balancer."

#### Scenario: Not replaced by a name change
- **WHEN** the certificate map key is unchanged and only tags change
- **THEN** the second plan is empty and the certificate is not replaced

### Requirement: Certificate outputs
`certificates` SHALL be an output map of `{ id, status, common_name, not_valid_after }` keyed like the input, and `certificate_ids` a map of ids.

#### Scenario: Ready certificate
- **WHEN** a certificate is applied
- **THEN** `certificates["site"].status` is `ready` and `not_valid_after` is set

### Requirement: ACLs per frontend
Each `frontends` entry SHALL accept `acls`, a map keyed `^[a-z][a-z0-9-]{0,30}$` creating `scaleway_lb_acl` resources named `<name>-<frontend key>-<acl key>` with `index` (integer at least 0, unique within the frontend, ascending order of evaluation), optional `description`, `action` and `match`. `action.type` is `allow`, `deny` or `redirect`.

#### Scenario: IP allow-list
- **WHEN** an ACL has `action = { type = "deny" }` and `match = { ip_subnets = ["203.0.113.0/24"], invert = true }` (deny everything except that subnet)
- **THEN** the ACL is planned, no `allow_public_access` is needed and the module documents this as the allow-list pattern

#### Scenario: Lock to Edge Services
- **WHEN** an ACL has `action = { type = "deny" }` and `match = { ips_edge_services = true, invert = true }`
- **THEN** the ACL is planned and only Edge Services traffic is accepted by the frontend

#### Scenario: Duplicate index
- **WHEN** two ACLs of one frontend share `index = 0`
- **THEN** the plan is rejected with "frontends: acls index must be unique within a frontend."

#### Scenario: Invalid action
- **WHEN** `action.type = "drop"`
- **THEN** the plan is rejected with "frontends: acls action.type must be allow, deny or redirect."

#### Scenario: Negative index
- **WHEN** `index = -1`
- **THEN** the plan is rejected with "frontends: acls index must be 0 or more."

### Requirement: HTTP to HTTPS redirect
An ACL with `action.type = "redirect"` SHALL carry `action.redirect = { type, target, code }` with `type` `scheme` or `location`, `code` one of 301, 302 (default), 303, 307, 308, and MUST NOT carry `redirect` for another action. Redirect and HTTP-filter ACLs require the frontend backend to use `forward_protocol = "http"`.

#### Scenario: Redirect to HTTPS
- **WHEN** an ACL has `action = { type = "redirect", redirect = { type = "scheme", target = "https", code = 301 } }` and `match = { http_filter = "path_begin", http_filter_values = ["/"] }` on a frontend with an `http` backend
- **THEN** the redirect ACL is planned and `frontend_plain_http` does not warn

#### Scenario: Redirect without parameters
- **WHEN** `action.type = "redirect"` and no `redirect`
- **THEN** the plan is rejected with "frontends: acls redirect action needs action.redirect, and other actions must not set it."

#### Scenario: Invalid redirect code
- **WHEN** `redirect.code = 304`
- **THEN** the plan is rejected with "frontends: acls redirect.code must be 301, 302, 303, 307 or 308."

#### Scenario: Invalid redirect type
- **WHEN** `redirect.type = "path"`
- **THEN** the plan is rejected with "frontends: acls redirect.type must be scheme or location."

#### Scenario: HTTP-only feature on a TCP backend
- **WHEN** a redirect or `http_filter` ACL sits on a frontend whose backend has `forward_protocol = "tcp"`
- **THEN** the plan is rejected with "frontends: redirect and http_filter ACLs need a backend with forward_protocol = http."

### Requirement: ACL match
`match` SHALL set at least one of `ip_subnets` (IPs or CIDRs, IPv4 or IPv6), `ips_edge_services` (default `false`; matches the Edge Services IPs, to accept only Edge traffic on an Edge Services origin) or `http_filter` (`acl_http_filter_none` default, `path_begin`, `path_end`, `regex`, `http_header_match`). `invert` (default `false`) negates the match.

#### Scenario: No condition
- **WHEN** `match = {}`
- **THEN** the plan is rejected with "frontends: acls match needs ip_subnets, ips_edge_services or an http_filter."

#### Scenario: Invalid subnet
- **WHEN** `ip_subnets = ["10.0.0.0/33"]`
- **THEN** the plan is rejected with "frontends: acls ip_subnets must be IP addresses or CIDR ranges."

#### Scenario: Invalid filter
- **WHEN** `http_filter = "path_contains"`
- **THEN** the plan is rejected with "frontends: acls http_filter must be acl_http_filter_none, path_begin, path_end, regex or http_header_match."

### Requirement: ACL match values
`http_filter_values` SHALL be required when `http_filter` is not none, and `http_filter_option` (the header name) required with `http_header_match` and not allowed otherwise.

#### Scenario: Filter without values
- **WHEN** `http_filter = "path_begin"` and `http_filter_values = []`
- **THEN** the plan is rejected with "frontends: acls http_filter needs http_filter_values."

#### Scenario: Header match without header
- **WHEN** `http_filter = "http_header_match"` and no `http_filter_option`
- **THEN** the plan is rejected with "frontends: acls http_filter_option is required with http_header_match and not allowed otherwise."

### Requirement: No wide allow by surprise
An `allow` ACL SHALL be rejected unless `allow_public_access = true` (default `false`) when it matches everyone: `ip_subnets` containing `0.0.0.0/0` or `::/0`, or `invert = true`. The allow-list pattern is `deny` with `invert = true`.

#### Scenario: Allow everyone
- **WHEN** an allow ACL matches `0.0.0.0/0` and `allow_public_access = false`
- **THEN** the plan is rejected with "frontends: an allow ACL matching everyone (0.0.0.0/0, ::/0 or invert = true) needs allow_public_access = true. For an allow-list use deny with invert = true."

#### Scenario: Inverted allow
- **WHEN** an allow ACL has `ip_subnets = ["203.0.113.0/24"]` and `invert = true` and `allow_public_access = false`
- **THEN** the plan is rejected with the same message

#### Scenario: Acknowledged
- **WHEN** either ACL above is set with `allow_public_access = true`
- **THEN** the plan succeeds



#### Scenario: Deny everyone
- **WHEN** a deny ACL matches `0.0.0.0/0`
- **THEN** it is accepted without warning

### Requirement: Wide ranges warning
Non-inverted `allow` ACLs, and `deny` ACLs with `invert = true`, with an IPv4 prefix shorter than /8 or IPv6 prefix shorter than /16 (including `0.0.0.0/0` and `::/0`) SHALL raise `check "acl_wide_ranges"` unless `allow_public_access = true`: the former admits almost everyone, the latter denies almost nobody.

#### Scenario: Wide range warning
- **WHEN** a non-inverted allow ACL matches `128.0.0.0/1` and `allow_public_access = false`
- **THEN** the plan succeeds and the check reports "An ACL covers a very wide range: an allow ACL admits almost everyone, or a deny + invert allow-list denies almost nobody (IPv4 prefix shorter than /8 or IPv6 prefix shorter than /16, including 0.0.0.0/0 and ::/0). Restrict it, or set allow_public_access = true to acknowledge it."

#### Scenario: Useless allow-list
- **WHEN** a `deny` ACL with `invert = true` lists `0.0.0.0/0`, `::/0` or `128.0.0.0/1` and `allow_public_access = false`
- **THEN** the plan succeeds and the check reports "An ACL covers a very wide range: an allow ACL admits almost everyone, or a deny + invert allow-list denies almost nobody (IPv4 prefix shorter than /8 or IPv6 prefix shorter than /16, including 0.0.0.0/0 and ::/0). Restrict it, or set allow_public_access = true to acknowledge it."

### Requirement: Public frontend without ACL
A public frontend without any ACL is open to the whole internet. A `check "public_frontend_without_acl"` SHALL warn when `public_endpoint = true` and a frontend has no ACL and its inbound port is not 80 or 443; the README and `SECURITY.md` SHALL state that frontends are open unless restricted by ACLs.

#### Scenario: Open non-web port
- **WHEN** `public_endpoint = true` and a TCP frontend on port 5432 has no ACL
- **THEN** the plan succeeds and the check reports "A frontend on a public Load Balancer has no ACL and is open to the internet. Restrict it with a deny + invert ACL."

#### Scenario: Web frontends
- **WHEN** the only ACL-less frontends listen on 80 or 443
- **THEN** the check raises no warning

### Requirement: ACL read-back
The module SHALL send subnets as given and rely on the provider's equivalence of `x.x.x.x` and `x.x.x.x/32`, so the second plan after apply is empty.

#### Scenario: Single address
- **WHEN** `ip_subnets = ["203.0.113.7"]` is applied
- **THEN** the second plan is empty
