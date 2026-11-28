# frontends Specification

## Purpose
Frontends and routes of the Load Balancer: inbound port, backend and certificate references, client timeout, HTTP/3, rate limit, access logs, host/SNI/path routing and the plain-HTTP warning.

## Requirements

### Requirement: Frontends map
`frontends` SHALL be a map keyed `^[a-z][a-z0-9-]{0,30}$`; each entry creates one `scaleway_lb_frontend` named `<name>-<key>` with `backend` (a key of `backends`), `inbound_port` (1 to 65535, unique across frontends), `certificates` (keys of `certificates`, default `[]`), `timeout_client` (default: provider default), `enable_http3` (`false`), `connection_rate_limit` (default: none) and `enable_access_logs` (`false`). Changing `backend` replaces the frontend and its ACLs and routes.

#### Scenario: HTTPS frontend
- **WHEN** `frontends = { https = { backend = "web", inbound_port = 443, certificates = ["site"] } }` with matching backend and certificate keys
- **THEN** one frontend on 443 bound to that backend and certificate is planned

#### Scenario: Unknown backend key
- **WHEN** `backend = "nope"`
- **THEN** the plan is rejected with "frontends: backend must be a key of backends."

#### Scenario: Unknown certificate key
- **WHEN** `certificates = ["nope"]`
- **THEN** the plan is rejected with "frontends: certificates must be keys of certificates."

#### Scenario: Invalid inbound port
- **WHEN** `inbound_port = 0`
- **THEN** the plan is rejected with "frontends: inbound_port must be between 1 and 65535."

#### Scenario: Duplicate inbound port
- **WHEN** two frontends use port 443
- **THEN** the plan is rejected with "frontends: inbound_port must be unique across frontends."

#### Scenario: Invalid client timeout
- **WHEN** `timeout_client = "later"`
- **THEN** the plan is rejected with "frontends: timeout_client must look like 500ms, 5s, 2m or 1h."

#### Scenario: Invalid rate limit
- **WHEN** `connection_rate_limit = -1`
- **THEN** the plan is rejected with "frontends: connection_rate_limit must be 0 or more."

### Requirement: Routes map
`routes` SHALL be a map keyed `^[a-z][a-z0-9-]{0,30}$`; each entry creates one `scaleway_lb_route` sending the requests of a frontend (`frontend`, a key of `frontends`) that match to another backend (`backend`, a key of `backends`). Exactly one of `match_host_header`, `match_sni` or `match_path_begin` MUST be set; `match_subdomains` defaults to `false`.

#### Scenario: Host routing
- **WHEN** `routes = { api = { frontend = "https", backend = "api", match_host_header = "api.example.com" } }`
- **THEN** one route is planned on that frontend to the `api` backend

#### Scenario: No match criterion
- **WHEN** a route sets none of the three match arguments
- **THEN** the plan is rejected with "routes: set exactly one of match_host_header, match_sni or match_path_begin."

#### Scenario: Two match criteria
- **WHEN** a route sets `match_sni` and `match_host_header`
- **THEN** the plan is rejected with "routes: set exactly one of match_host_header, match_sni or match_path_begin."

#### Scenario: Unknown frontend or backend key
- **WHEN** a route references a key that does not exist
- **THEN** the plan is rejected with "routes: frontend must be a key of frontends and backend a key of backends."

### Requirement: Plain HTTP warning
A `check "frontend_plain_http"` SHALL warn when a frontend without certificates forwards to an `http` backend and has no ACL with action `redirect`.

#### Scenario: Port 80 without redirect
- **WHEN** a frontend on port 80 has no certificate and no redirect ACL
- **THEN** the plan succeeds and the check reports "A frontend serves plain HTTP without redirecting to HTTPS. Add a redirect ACL or a certificate."

#### Scenario: Redirecting frontend
- **WHEN** the port-80 frontend has a redirect ACL
- **THEN** the check raises no warning

### Requirement: HTTP/3 warning
A `check "http3_without_certificate"` SHALL warn when a frontend sets `enable_http3 = true` without certificates.

#### Scenario: HTTP/3 without certificate
- **WHEN** `enable_http3 = true` and `certificates = []`
- **THEN** the plan succeeds and the check reports "enable_http3 needs a TLS certificate on the frontend."

#### Scenario: HTTP/3 with certificate
- **WHEN** `enable_http3 = true` and one certificate
- **THEN** the check raises no warning
