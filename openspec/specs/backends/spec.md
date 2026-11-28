# backends Specification

## Purpose
Backends of the Load Balancer: forwarding protocol and port, server addresses, health checks, sticky sessions, PROXY protocol, SSL bridging and timeouts, with their validations and warnings.

## Requirements

### Requirement: Backends map
`backends` SHALL be a map keyed `^[a-z][a-z0-9-]{0,30}$`; each entry creates one `scaleway_lb_backend` named `<name>-<key>` on the Load Balancer. `forward_protocol` is `http` (default) or `tcp`, `forward_port` is 1 to 65535, `forward_port_algorithm` is `roundrobin` (default), `leastconn` or `first`, and `server_ips` (default `[]`) are IPv4 or IPv6 addresses (the API accepts only private addresses and Scaleway-owned public addresses).

#### Scenario: Minimal backend
- **WHEN** `backends = { web = { forward_port = 8080, server_ips = ["10.0.0.10"] } }`
- **THEN** one HTTP backend on port 8080 with round-robin and that server is planned

#### Scenario: Invalid protocol
- **WHEN** `forward_protocol = "https"`
- **THEN** the plan is rejected with "backends: forward_protocol must be http or tcp (use ssl_bridging for TLS to the servers)."

#### Scenario: Invalid port
- **WHEN** `forward_port = 70000`
- **THEN** the plan is rejected with "backends: forward_port must be between 1 and 65535."

#### Scenario: Invalid algorithm
- **WHEN** `forward_port_algorithm = "random"`
- **THEN** the plan is rejected with "backends: forward_port_algorithm must be roundrobin, leastconn or first."

#### Scenario: Invalid server address
- **WHEN** `server_ips = ["backend.example.com"]`
- **THEN** the plan is rejected with "backends: server_ips must be IPv4 or IPv6 addresses."

### Requirement: Health check
Each backend SHALL have exactly one health check of `type` `tcp` (default), `http` or `https`, with `port` (default: the forward port), `delay` (`60s`), `timeout` (`30s`), `max_retries` (2) and `transient_delay` (`0.5s`); `http` and `https` add `uri` (`/`), `method` (`GET`), `code` (200) and `host_header`, `https` adds `sni`. Durations MUST be `<number>(ms|s|m|h)`.

#### Scenario: Default health check
- **WHEN** a backend sets no `health_check`
- **THEN** a TCP health check on the forward port is planned

#### Scenario: HTTP health check
- **WHEN** `health_check = { type = "http", uri = "/healthz" }`
- **THEN** an HTTP check on `/healthz` expecting 200 is planned

#### Scenario: Invalid health check type
- **WHEN** `health_check.type = "icmp"`
- **THEN** the plan is rejected with "backends: health_check.type must be tcp, http or https."

#### Scenario: Invalid duration
- **WHEN** `health_check.delay = "soon"`
- **THEN** the plan is rejected with "backends: durations must look like 500ms, 5s, 2m or 1h."

### Requirement: Sticky sessions and PROXY protocol
`sticky_sessions` SHALL be `none` (default), `cookie` or `table`; `sticky_sessions_cookie_name` MUST be set with `cookie` and MUST NOT be set otherwise. `proxy_protocol` SHALL be `none` (default), `v1`, `v2`, `v2_ssl` or `v2_ssl_cn`.

#### Scenario: Cookie stickiness
- **WHEN** `sticky_sessions = "cookie"` and `sticky_sessions_cookie_name = "SRV"`
- **THEN** cookie stickiness with that cookie is planned

#### Scenario: Cookie without name
- **WHEN** `sticky_sessions = "cookie"` and no cookie name
- **THEN** the plan is rejected with "backends: sticky_sessions_cookie_name is required with sticky_sessions = cookie and not allowed otherwise."

#### Scenario: Invalid sticky mode
- **WHEN** `sticky_sessions = "ip"`
- **THEN** the plan is rejected with "backends: sticky_sessions must be none, cookie or table."

#### Scenario: Invalid PROXY protocol
- **WHEN** `proxy_protocol = "v3"`
- **THEN** the plan is rejected with "backends: proxy_protocol must be none, v1, v2, v2_ssl or v2_ssl_cn."

### Requirement: SSL bridging and timeouts
`ssl_bridging` (default `false`) SHALL enable TLS from the Load Balancer to the servers; `ignore_ssl_server_verify` (default `false`) skips server certificate verification and MUST NOT be set without `ssl_bridging`. `timeout_server` (`5m`), `timeout_connect` (`5s`), `timeout_tunnel` (`15m`) MUST be valid durations. `on_marked_down_action` is `none` (default) or `shutdown_sessions`.

#### Scenario: Verification skipped without bridging
- **WHEN** `ignore_ssl_server_verify = true` and `ssl_bridging = false`
- **THEN** the plan is rejected with "backends: ignore_ssl_server_verify requires ssl_bridging = true."

#### Scenario: Invalid marked-down action
- **WHEN** `on_marked_down_action = "drop"`
- **THEN** the plan is rejected with "backends: on_marked_down_action must be none or shutdown_sessions."

### Requirement: Backend warnings
A `check "backend_tls_not_verified"` SHALL warn when a backend sets `ignore_ssl_server_verify = true`, and a `check "backend_without_servers"` SHALL warn when a backend has no `server_ips`.

#### Scenario: Verification disabled
- **WHEN** a backend has `ssl_bridging = true` and `ignore_ssl_server_verify = true`
- **THEN** the plan succeeds and the check reports "A backend does not verify the TLS certificate of its servers (ignore_ssl_server_verify = true). Traffic to them can be intercepted."

#### Scenario: No servers
- **WHEN** a backend has `server_ips = []`
- **THEN** the plan succeeds and the check reports "A backend has no server_ips: it answers every request with an error until servers are added."

#### Scenario: Clean backend
- **WHEN** every backend has servers and verifies them
- **THEN** neither check warns
