# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                              INPUT VARIABLES                                 ║
# ║                                                                              ║
# ║  Configurable parameters for one Scaleway Load Balancer, its backends,       ║
# ║  frontends, certificates, ACLs and routes. Organized by theme.               ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

# ==============================================================================
# Project and Location
# ==============================================================================

variable "project_id" {
  description = "Scaleway Project ID (UUID) in which the Load Balancer and its IPs are created. `null` uses the default project of the provider configuration; the project actually used is exposed by the `project_id` output."
  type        = string
  default     = null

  validation {
    condition     = var.project_id == null || can(regex("^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", var.project_id))
    error_message = "Project ID must be a valid UUID format."
  }
}

variable "zone" {
  description = "Scaleway zone of the Load Balancer, for example `fr-par-1`. `null` uses the zone of the provider configuration. WARNING: changing it REPLACES the Load Balancer (new public IPs unless `ip_ids` are supplied) and every backend, frontend, certificate, ACL and route."
  type        = string
  default     = null

  validation {
    condition     = var.zone == null || contains(["fr-par-1", "fr-par-2", "nl-ams-1", "nl-ams-2", "nl-ams-3", "pl-waw-1", "pl-waw-2", "pl-waw-3"], var.zone)
    error_message = "Zone must be one of: fr-par-1, fr-par-2, nl-ams-1, nl-ams-2, nl-ams-3, pl-waw-1, pl-waw-2, pl-waw-3."
  }
}

# ==============================================================================
# Load Balancer
# ==============================================================================

variable "name" {
  description = "Name of the Load Balancer, used as the prefix of the names of its backends, frontends, certificates and ACLs (`<name>-<key>`). Must start with a letter, contain only letters, numbers and hyphens, and be 1 to 63 characters long."
  type        = string

  validation {
    condition     = can(regex("^[a-zA-Z][a-zA-Z0-9-]{0,62}$", var.name))
    error_message = "Name must start with a letter, contain only letters, numbers, and hyphens, and be 1-63 characters."
  }
}

variable "description" {
  description = "Description of the Load Balancer."
  type        = string
  default     = null
}

variable "tags" {
  description = "Tags applied to the Load Balancer and its flexible IPs, each of the form `key=value` (for example `env=prod`)."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for tag in var.tags : can(regex("^[^=\\s][^=]*=.*$", tag))])
    error_message = "Each tag must be of the form key=value."
  }
}

variable "type" {
  description = "Load Balancer type: `LB-S` (smallest, default), `LB-GP-M`, `LB-GP-L` or `LB-GP-XL`. A type change migrates the Load Balancer in place."
  type        = string
  default     = "LB-S"

  validation {
    condition     = contains(["LB-S", "LB-GP-M", "LB-GP-L", "LB-GP-XL"], var.type)
    error_message = "type must be one of: LB-S, LB-GP-M, LB-GP-L, LB-GP-XL."
  }
}

variable "ssl_compatibility_level" {
  description = "Minimal TLS version and ciphers accepted by the frontends: `modern` (default, TLS 1.3 and strong ciphers), `intermediate` (the provider default) or `old` (obsolete protocols, raises the `ssl_compatibility_old` warning)."
  type        = string
  default     = "modern"

  validation {
    condition     = contains(["modern", "intermediate", "old"], var.ssl_compatibility_level)
    error_message = "ssl_compatibility_level must be one of: modern, intermediate, old."
  }
}

# ==============================================================================
# Public exposure
# ==============================================================================

variable "public_endpoint" {
  description = "Explicit opt-in for public exposure. `false` (default) gives the Load Balancer no public IP: it is reachable through its Private Networks only. `true` attaches flexible public IPs (created by the module, or `ip_ids`). WARNING: every public frontend without an ACL is open to the internet, and changing this from `true` to `false` REPLACES the Load Balancer (the public IPs it created are released). Destroying the module releases the IPs it created; DNS records you pointed at them are left dangling and removing them is your job."
  type        = bool
  default     = false
}

variable "public_ipv6" {
  description = "Also create a flexible IPv6 address with `public_endpoint = true` (the IPv4 is always created). Removing it later REPLACES the Load Balancer. Not combinable with `ip_ids`: supply the IPv6 address there instead."
  type        = bool
  default     = false
}

variable "ip_ids" {
  description = "Flexible IPs created outside the module (`scaleway_lb_ip`) to attach, each in the zonal form `<zone>/<uuid>` of the `scaleway_lb_ip` id; requires `public_endpoint = true` and makes the module create none. Use it when DNS must exist before a Let's Encrypt certificate, or to keep the addresses across a destroy (the module never releases them). Removing an entry REPLACES the Load Balancer."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for id in var.ip_ids : can(regex("^[a-z]{2}-[a-z]{3}-[0-9]/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", id))])
    error_message = "Each ip_ids entry must be a zonal id <zone>/<uuid> (the id of scaleway_lb_ip)."
  }
}

# ==============================================================================
# Private Networks
# ==============================================================================

variable "private_networks" {
  description = "Private Networks to attach, keyed by a stable reference (at most 8): `pn_id` is the Private Network id (UUID, or `<region>/<uuid>` as returned by `scaleway_vpc_private_network`) and `ipam_ip_id` optionally a pre-reserved IPAM IP (same forms); without it IPAM assigns the address. The module always sends the regional form the provider reads back. Changing an attachment REPLACES it (a short connectivity gap on that network)."
  type = map(object({
    pn_id      = string
    ipam_ip_id = optional(string)
  }))
  default = {}

  validation {
    condition     = alltrue([for k in keys(var.private_networks) : can(regex("^[a-z][a-z0-9-]{0,30}$", k))])
    error_message = "Keys must start with a lowercase letter and contain only lowercase letters, digits and hyphens (1-31 characters)."
  }

  validation {
    condition     = length(var.private_networks) <= 8
    error_message = "At most 8 private networks can be attached."
  }

  validation {
    condition = alltrue(flatten([
      for pn in values(var.private_networks) : [
        can(regex("^([a-z]{2}-[a-z]{3}/)?[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", pn.pn_id)),
        pn.ipam_ip_id == null || can(regex("^([a-z]{2}-[a-z]{3}/)?[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", pn.ipam_ip_id)),
      ]
    ]))
    error_message = "pn_id and ipam_ip_id must be a UUID, optionally prefixed by its region (<region>/<uuid>)."
  }
}

# ==============================================================================
# Backends
# ==============================================================================

variable "backends" {
  description = <<-EOT
    Backends keyed by a stable reference (`^[a-z][a-z0-9-]{0,30}$`), each created as `<name>-<key>`:
    `forward_protocol` (`http` default or `tcp`), `forward_port`, `forward_port_algorithm` (`roundrobin` default, `leastconn`, `first`), `server_ips` (IPv4/IPv6, default none; the API accepts only private addresses and Scaleway-owned public addresses),
    `sticky_sessions` (`none` default, `cookie` with `sticky_sessions_cookie_name`, `table`), `proxy_protocol` (`none` default, `v1`, `v2`, `v2_ssl`, `v2_ssl_cn`),
    `timeout_server` (`5m`), `timeout_connect` (`5s`), `timeout_tunnel` (`15m`), `ssl_bridging` (TLS to the servers, `false`), `ignore_ssl_server_verify` (needs `ssl_bridging`, raises a warning),
    `on_marked_down_action` (`none` or `shutdown_sessions`), `failover_host`, `host`, `max_connections`, `max_retries` (3), and `health_check`:
    `type` (`tcp` default, `http`, `https`), `port` (default `forward_port`), `delay` (`60s`), `timeout` (`30s`), `max_retries` (2), `transient_delay` (`0.5s`), `send_proxy`,
    and for http/https `uri` (`/`), `method` (`GET`), `code` (200), `host_header`, `sni` (https). Durations look like `500ms`, `5s`, `2m`, `1h`.
    Changing the Load Balancer (zone) replaces every backend.
  EOT
  type = map(object({
    forward_protocol            = optional(string, "http")
    forward_port                = number
    forward_port_algorithm      = optional(string, "roundrobin")
    server_ips                  = optional(list(string), [])
    sticky_sessions             = optional(string, "none")
    sticky_sessions_cookie_name = optional(string)
    proxy_protocol              = optional(string, "none")
    timeout_server              = optional(string, "5m")
    timeout_connect             = optional(string, "5s")
    timeout_tunnel              = optional(string, "15m")
    ssl_bridging                = optional(bool, false)
    ignore_ssl_server_verify    = optional(bool, false)
    on_marked_down_action       = optional(string, "none")
    failover_host               = optional(string)
    host                        = optional(string)
    max_connections             = optional(number)
    max_retries                 = optional(number, 3)
    health_check = optional(object({
      type            = optional(string, "tcp")
      port            = optional(number)
      delay           = optional(string, "60s")
      timeout         = optional(string, "30s")
      max_retries     = optional(number, 2)
      transient_delay = optional(string, "0.5s")
      send_proxy      = optional(bool, false)
      uri             = optional(string, "/")
      method          = optional(string, "GET")
      code            = optional(number, 200)
      host_header     = optional(string)
      sni             = optional(string)
    }), {})
  }))
  default = {}

  validation {
    condition     = alltrue([for k in keys(var.backends) : can(regex("^[a-z][a-z0-9-]{0,30}$", k))])
    error_message = "Keys must start with a lowercase letter and contain only lowercase letters, digits and hyphens (1-31 characters)."
  }

  validation {
    condition     = alltrue([for b in values(var.backends) : contains(["http", "tcp"], b.forward_protocol)])
    error_message = "backends: forward_protocol must be http or tcp (use ssl_bridging for TLS to the servers)."
  }

  validation {
    condition     = alltrue([for b in values(var.backends) : b.forward_port >= 1 && b.forward_port <= 65535 && floor(b.forward_port) == b.forward_port])
    error_message = "backends: forward_port must be between 1 and 65535."
  }

  validation {
    condition     = alltrue([for b in values(var.backends) : contains(["roundrobin", "leastconn", "first"], b.forward_port_algorithm)])
    error_message = "backends: forward_port_algorithm must be roundrobin, leastconn or first."
  }

  validation {
    condition = alltrue(flatten([
      for b in values(var.backends) : [for ip in b.server_ips : can(cidrhost("${ip}/${strcontains(ip, ":") ? 128 : 32}", 0))]
    ]))
    error_message = "backends: server_ips must be IPv4 or IPv6 addresses."
  }

  validation {
    condition     = alltrue([for b in values(var.backends) : contains(["none", "cookie", "table"], b.sticky_sessions)])
    error_message = "backends: sticky_sessions must be none, cookie or table."
  }

  validation {
    condition     = alltrue([for b in values(var.backends) : (b.sticky_sessions == "cookie") == (b.sticky_sessions_cookie_name != null)])
    error_message = "backends: sticky_sessions_cookie_name is required with sticky_sessions = cookie and not allowed otherwise."
  }

  validation {
    condition     = alltrue([for b in values(var.backends) : contains(["none", "v1", "v2", "v2_ssl", "v2_ssl_cn"], b.proxy_protocol)])
    error_message = "backends: proxy_protocol must be none, v1, v2, v2_ssl or v2_ssl_cn."
  }

  validation {
    condition     = alltrue([for b in values(var.backends) : contains(["none", "shutdown_sessions"], b.on_marked_down_action)])
    error_message = "backends: on_marked_down_action must be none or shutdown_sessions."
  }

  validation {
    condition     = alltrue([for b in values(var.backends) : !b.ignore_ssl_server_verify || b.ssl_bridging])
    error_message = "backends: ignore_ssl_server_verify requires ssl_bridging = true."
  }

  validation {
    condition     = alltrue([for b in values(var.backends) : contains(["tcp", "http", "https"], b.health_check.type)])
    error_message = "backends: health_check.type must be tcp, http or https."
  }

  validation {
    condition = alltrue(flatten([
      for b in values(var.backends) : [
        for d in [b.timeout_server, b.timeout_connect, b.timeout_tunnel, b.health_check.delay, b.health_check.timeout, b.health_check.transient_delay] :
        can(regex("^[0-9]+(\\.[0-9]+)?(ms|s|m|h)$", d))
      ]
    ]))
    error_message = "backends: durations must look like 500ms, 5s, 2m or 1h."
  }
}

# ==============================================================================
# Certificates
# ==============================================================================

variable "certificates" {
  description = "Let's Encrypt certificates keyed by a stable reference (`^[a-z][a-z0-9-]{0,30}$`), each created as `<name>-<key>`: `common_name` and `subject_alternative_names` (default none) are lowercase fully qualified domain names without wildcard, and must already resolve to the public IP of the Load Balancer (use `ip_ids` to create the DNS record first). Requires `public_endpoint = true`. Custom (PEM) certificates are not supported: their private key would land in the state. Changing a name REPLACES the certificate (re-issue, Let's Encrypt rate limits apply)."
  type = map(object({
    common_name               = string
    subject_alternative_names = optional(list(string), [])
  }))
  default = {}

  validation {
    condition     = alltrue([for k in keys(var.certificates) : can(regex("^[a-z][a-z0-9-]{0,30}$", k))])
    error_message = "Keys must start with a lowercase letter and contain only lowercase letters, digits and hyphens (1-31 characters)."
  }

  validation {
    condition = alltrue(flatten([
      for c in values(var.certificates) : [
        for d in concat([c.common_name], c.subject_alternative_names) :
        can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,}$", d))
      ]
    ]))
    error_message = "certificates: common_name and subject_alternative_names must be lowercase fully qualified domain names without wildcard."
  }
}

# ==============================================================================
# Frontends and ACLs
# ==============================================================================

variable "allow_public_access" {
  description = "Safety flag that allows an `allow` ACL matching everyone (`0.0.0.0/0`, `::/0`, or `invert = true`) and silences the warning about very wide allow ranges. For an IP allow-list use a `deny` ACL with `invert = true` on the allowed subnets instead."
  type        = bool
  default     = false
}

variable "frontends" {
  description = <<-EOT
    Frontends keyed by a stable reference (`^[a-z][a-z0-9-]{0,30}$`), each created as `<name>-<key>`:
    `backend` (key of `backends`), `inbound_port` (1-65535, unique), `certificates` (keys of `certificates`, default none), `timeout_client` (`10m`),
    `enable_http3` (`false`, needs a certificate), `connection_rate_limit` (new connections per second, default none), `enable_access_logs` (`false`) and `acls`.
    WARNING: a frontend on a public Load Balancer is open to the internet unless an ACL restricts it. Changing `backend` REPLACES the frontend and its ACLs.
    `acls` is a map keyed like the others, each created as `<frontend key>-<acl key>`: `index` (unique per frontend, ascending evaluation order), `description`,
    `action` = `{ type = allow|deny|redirect, redirect = { type = scheme|location, target, code = 302 } }` and
    `match` = `{ ip_subnets, ips_edge_services, http_filter (acl_http_filter_none|path_begin|path_end|regex|http_header_match), http_filter_values, http_filter_option, invert }`.
    IP allow-list: `deny` with `invert = true` on the allowed subnets (an `allow` ACL with `invert = true` matches everyone else and needs `allow_public_access = true`).
    Lock to Edge Services: `deny` with `ips_edge_services = true` and `invert = true`. HTTP to HTTPS: `redirect` `scheme` `https` code 301 matching `path_begin` `/`.
  EOT
  type = map(object({
    backend               = string
    inbound_port          = number
    certificates          = optional(list(string), [])
    timeout_client        = optional(string, "10m")
    enable_http3          = optional(bool, false)
    connection_rate_limit = optional(number)
    enable_access_logs    = optional(bool, false)
    acls = optional(map(object({
      index       = number
      description = optional(string)
      action = object({
        type = string
        redirect = optional(object({
          type   = string
          target = string
          code   = optional(number, 302)
        }))
      })
      match = object({
        ip_subnets         = optional(list(string), [])
        ips_edge_services  = optional(bool, false)
        http_filter        = optional(string, "acl_http_filter_none")
        http_filter_values = optional(list(string), [])
        http_filter_option = optional(string)
        invert             = optional(bool, false)
      })
    })), {})
  }))
  default = {}

  validation {
    condition = alltrue(concat(
      [for k in keys(var.frontends) : can(regex("^[a-z][a-z0-9-]{0,30}$", k))],
      flatten([for f in values(var.frontends) : [for k in keys(f.acls) : can(regex("^[a-z][a-z0-9-]{0,30}$", k))]])
    ))
    error_message = "Keys must start with a lowercase letter and contain only lowercase letters, digits and hyphens (1-31 characters)."
  }

  validation {
    condition     = alltrue([for f in values(var.frontends) : contains(keys(var.backends), f.backend)])
    error_message = "frontends: backend must be a key of backends."
  }

  validation {
    condition     = alltrue(flatten([for f in values(var.frontends) : [for c in f.certificates : contains(keys(var.certificates), c)]]))
    error_message = "frontends: certificates must be keys of certificates."
  }

  validation {
    condition     = alltrue([for f in values(var.frontends) : f.inbound_port >= 1 && f.inbound_port <= 65535 && floor(f.inbound_port) == f.inbound_port])
    error_message = "frontends: inbound_port must be between 1 and 65535."
  }

  validation {
    condition     = length(distinct([for f in values(var.frontends) : f.inbound_port])) == length(var.frontends)
    error_message = "frontends: inbound_port must be unique across frontends."
  }

  validation {
    condition     = alltrue([for f in values(var.frontends) : can(regex("^[0-9]+(\\.[0-9]+)?(ms|s|m|h)$", f.timeout_client))])
    error_message = "frontends: timeout_client must look like 500ms, 5s, 2m or 1h."
  }

  validation {
    condition     = alltrue([for f in values(var.frontends) : f.connection_rate_limit == null || f.connection_rate_limit >= 0])
    error_message = "frontends: connection_rate_limit must be 0 or more."
  }

  validation {
    condition     = alltrue([for f in values(var.frontends) : length(distinct([for a in values(f.acls) : a.index])) == length(f.acls)])
    error_message = "frontends: acls index must be unique within a frontend."
  }

  validation {
    condition     = alltrue(flatten([for f in values(var.frontends) : [for a in values(f.acls) : a.index >= 0 && floor(a.index) == a.index]]))
    error_message = "frontends: acls index must be 0 or more."
  }

  validation {
    condition     = alltrue(flatten([for f in values(var.frontends) : [for a in values(f.acls) : contains(["allow", "deny", "redirect"], a.action.type)]]))
    error_message = "frontends: acls action.type must be allow, deny or redirect."
  }

  validation {
    condition     = alltrue(flatten([for f in values(var.frontends) : [for a in values(f.acls) : (a.action.type == "redirect") == (a.action.redirect != null)]]))
    error_message = "frontends: acls redirect action needs action.redirect, and other actions must not set it."
  }

  validation {
    condition     = alltrue(flatten([for f in values(var.frontends) : [for a in values(f.acls) : a.action.redirect == null || contains(["scheme", "location"], a.action.redirect.type)]]))
    error_message = "frontends: acls redirect.type must be scheme or location."
  }

  validation {
    condition     = alltrue(flatten([for f in values(var.frontends) : [for a in values(f.acls) : a.action.redirect == null || contains([301, 302, 303, 307, 308], a.action.redirect.code)]]))
    error_message = "frontends: acls redirect.code must be 301, 302, 303, 307 or 308."
  }

  validation {
    condition = alltrue(flatten([
      for f in values(var.frontends) : [
        for a in values(f.acls) :
        (a.action.type != "redirect" && a.match.http_filter == "acl_http_filter_none") || try(var.backends[f.backend].forward_protocol, "http") == "http"
      ]
    ]))
    error_message = "frontends: redirect and http_filter ACLs need a backend with forward_protocol = http."
  }

  validation {
    condition = alltrue(flatten([
      for f in values(var.frontends) : [
        for a in values(f.acls) :
        length(a.match.ip_subnets) > 0 || a.match.ips_edge_services || a.match.http_filter != "acl_http_filter_none"
      ]
    ]))
    error_message = "frontends: acls match needs ip_subnets, ips_edge_services or an http_filter."
  }

  validation {
    condition = alltrue(flatten([
      for f in values(var.frontends) : [
        for a in values(f.acls) : [
          for s in a.match.ip_subnets :
          can(cidrhost(strcontains(s, "/") ? s : "${s}/${strcontains(s, ":") ? 128 : 32}", 0))
        ]
      ]
    ]))
    error_message = "frontends: acls ip_subnets must be IP addresses or CIDR ranges."
  }

  validation {
    condition     = alltrue(flatten([for f in values(var.frontends) : [for a in values(f.acls) : contains(["acl_http_filter_none", "path_begin", "path_end", "regex", "http_header_match"], a.match.http_filter)]]))
    error_message = "frontends: acls http_filter must be acl_http_filter_none, path_begin, path_end, regex or http_header_match."
  }

  validation {
    condition     = alltrue(flatten([for f in values(var.frontends) : [for a in values(f.acls) : a.match.http_filter == "acl_http_filter_none" || length(a.match.http_filter_values) > 0]]))
    error_message = "frontends: acls http_filter needs http_filter_values."
  }

  validation {
    condition     = alltrue(flatten([for f in values(var.frontends) : [for a in values(f.acls) : (a.match.http_filter == "http_header_match") == (a.match.http_filter_option != null)]]))
    error_message = "frontends: acls http_filter_option is required with http_header_match and not allowed otherwise."
  }

  validation {
    condition = var.allow_public_access || alltrue(flatten([
      for f in values(var.frontends) : [
        for a in values(f.acls) :
        a.action.type != "allow" || !(a.match.invert || anytrue([for s in a.match.ip_subnets : contains(["0.0.0.0/0", "::/0"], s)]))
      ]
    ]))
    error_message = "frontends: an allow ACL matching everyone (0.0.0.0/0, ::/0 or invert = true) needs allow_public_access = true. For an allow-list use deny with invert = true."
  }
}

# ==============================================================================
# Routes
# ==============================================================================

variable "routes" {
  description = "Routes keyed by a stable reference (`^[a-z][a-z0-9-]{0,30}$`) sending the requests of a frontend that match to another backend: `frontend` (key of `frontends`), `backend` (key of `backends`), exactly one of `match_host_header`, `match_sni` (TLS SNI) or `match_path_begin`, and `match_subdomains` (default `false`)."
  type = map(object({
    frontend          = string
    backend           = string
    match_host_header = optional(string)
    match_sni         = optional(string)
    match_path_begin  = optional(string)
    match_subdomains  = optional(bool, false)
  }))
  default = {}

  validation {
    condition     = alltrue([for k in keys(var.routes) : can(regex("^[a-z][a-z0-9-]{0,30}$", k))])
    error_message = "Keys must start with a lowercase letter and contain only lowercase letters, digits and hyphens (1-31 characters)."
  }

  validation {
    condition     = alltrue([for r in values(var.routes) : length([for m in [r.match_host_header, r.match_sni, r.match_path_begin] : m if m != null]) == 1])
    error_message = "routes: set exactly one of match_host_header, match_sni or match_path_begin."
  }

  validation {
    condition     = alltrue([for r in values(var.routes) : contains(keys(var.frontends), r.frontend) && contains(keys(var.backends), r.backend)])
    error_message = "routes: frontend must be a key of frontends and backend a key of backends."
  }
}
