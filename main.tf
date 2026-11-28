# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                              LOAD BALANCER                                   ║
# ║                                                                              ║
# ║  One Scaleway Load Balancer with its optional public flexible IPs, Private   ║
# ║  Network attachments, backends, frontends, certificates, ACLs and routes.    ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

locals {
  # Flexible IPs the module creates: none when the caller supplies ip_ids or the
  # Load Balancer is private. The map key is the address family.
  created_ip_families = var.public_endpoint && length(var.ip_ids) == 0 ? concat(["ipv4"], var.public_ipv6 ? ["ipv6"] : []) : []

  lb_ip_ids = !var.public_endpoint ? [] : (
    length(var.ip_ids) > 0 ? var.ip_ids : [for family in local.created_ip_families : scaleway_lb_ip.this[family].id]
  )

  # The provider reads Private Network and IPAM ids back as <region>/<uuid> and
  # does not suppress the diff on these ForceNew arguments: always send that form.
  private_networks = {
    for key, pn in var.private_networks : key => {
      pn_id      = "${scaleway_lb.this.region}/${regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", pn.pn_id)}"
      ipam_ip_id = pn.ipam_ip_id == null ? null : "${scaleway_lb.this.region}/${regex("[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", pn.ipam_ip_id)}"
    }
  }

  # ACLs of every frontend, flattened under the key "<frontend>/<acl>".
  acls = merge([
    for fk, f in var.frontends : {
      for ak, a in f.acls : "${fk}/${ak}" => merge(a, { frontend = fk, name = "${fk}-${ak}" })
    }
  ]...)
}

resource "scaleway_lb" "this" {
  name                      = var.name
  description               = var.description
  type                      = var.type
  tags                      = var.tags
  zone                      = var.zone
  project_id                = var.project_id
  ssl_compatibility_level   = "ssl_compatibility_level_${var.ssl_compatibility_level}" # the provider enum carries the prefix
  external_private_networks = true                                                     # attachments are scaleway_lb_private_network

  # Public: the module-created or supplied flexible IPs. Private: no public IP.
  ip_ids             = var.public_endpoint ? local.lb_ip_ids : null
  assign_flexible_ip = var.public_endpoint ? null : false

  lifecycle {
    # An LB needs at least one way to be reached
    precondition {
      condition     = var.public_endpoint || length(var.private_networks) > 0
      error_message = "Attach a private network or set public_endpoint = true."
    }

    precondition {
      condition     = var.public_endpoint || !var.public_ipv6
      error_message = "public_ipv6 requires public_endpoint = true."
    }

    precondition {
      condition     = var.public_endpoint || length(var.ip_ids) == 0
      error_message = "ip_ids requires public_endpoint = true."
    }

    precondition {
      condition     = length(var.ip_ids) == 0 || !var.public_ipv6
      error_message = "ip_ids cannot be combined with public_ipv6: supply the IPv6 address in ip_ids."
    }

    precondition {
      condition     = var.public_endpoint || length(var.certificates) == 0
      error_message = "certificates requires public_endpoint = true: Let's Encrypt must reach the Load Balancer."
    }
  }
}

resource "scaleway_lb_ip" "this" {
  for_each = toset(local.created_ip_families)

  is_ipv6    = each.key == "ipv6"
  zone       = var.zone
  project_id = var.project_id
  tags       = var.tags
}

resource "scaleway_lb_private_network" "this" {
  for_each = local.private_networks

  lb_id              = scaleway_lb.this.id
  private_network_id = each.value.pn_id
  ipam_ip_ids        = each.value.ipam_ip_id == null ? null : [each.value.ipam_ip_id]
}

resource "scaleway_lb_backend" "this" {
  for_each = var.backends

  lb_id                       = scaleway_lb.this.id
  name                        = "${var.name}-${each.key}"
  forward_protocol            = each.value.forward_protocol
  forward_port                = each.value.forward_port
  forward_port_algorithm      = each.value.forward_port_algorithm
  server_ips                  = each.value.server_ips
  sticky_sessions             = each.value.sticky_sessions
  sticky_sessions_cookie_name = each.value.sticky_sessions_cookie_name
  proxy_protocol              = each.value.proxy_protocol
  timeout_server              = each.value.timeout_server
  timeout_connect             = each.value.timeout_connect
  timeout_tunnel              = each.value.timeout_tunnel
  ssl_bridging                = each.value.ssl_bridging
  ignore_ssl_server_verify    = each.value.ignore_ssl_server_verify
  on_marked_down_action       = each.value.on_marked_down_action
  failover_host               = each.value.failover_host
  host                        = each.value.host
  max_connections             = each.value.max_connections
  max_retries                 = each.value.max_retries

  health_check_port            = coalesce(each.value.health_check.port, each.value.forward_port)
  health_check_delay           = each.value.health_check.delay
  health_check_timeout         = each.value.health_check.timeout
  health_check_max_retries     = each.value.health_check.max_retries
  health_check_transient_delay = each.value.health_check.transient_delay
  health_check_send_proxy      = each.value.health_check.send_proxy

  # Exactly one health check; the empty tcp block is sent explicitly so the
  # Optional+Computed attribute never flips.
  dynamic "health_check_tcp" {
    for_each = each.value.health_check.type == "tcp" ? [1] : []

    content {}
  }

  dynamic "health_check_http" {
    for_each = each.value.health_check.type == "http" ? [each.value.health_check] : []

    content {
      uri         = health_check_http.value.uri
      method      = health_check_http.value.method
      code        = health_check_http.value.code
      host_header = health_check_http.value.host_header
    }
  }

  dynamic "health_check_https" {
    for_each = each.value.health_check.type == "https" ? [each.value.health_check] : []

    content {
      uri         = health_check_https.value.uri
      method      = health_check_https.value.method
      code        = health_check_https.value.code
      host_header = health_check_https.value.host_header
      sni         = health_check_https.value.sni
    }
  }
}

resource "scaleway_lb_certificate" "this" {
  for_each = var.certificates

  lb_id = scaleway_lb.this.id
  name  = "${var.name}-${each.key}"

  # Let's Encrypt only: a custom chain carries the private key and
  # certificate_chain is not write-only in the provider (it would land in state).
  letsencrypt {
    common_name              = each.value.common_name
    subject_alternative_name = each.value.subject_alternative_names
  }
}

resource "scaleway_lb_frontend" "this" {
  for_each = var.frontends

  lb_id                 = scaleway_lb.this.id
  backend_id            = scaleway_lb_backend.this[each.value.backend].id
  name                  = "${var.name}-${each.key}"
  inbound_port          = each.value.inbound_port
  timeout_client        = each.value.timeout_client
  certificate_ids       = [for c in each.value.certificates : scaleway_lb_certificate.this[c].id]
  enable_http3          = each.value.enable_http3
  connection_rate_limit = each.value.connection_rate_limit
  enable_access_logs    = each.value.enable_access_logs
  external_acls         = true # ACLs are scaleway_lb_acl
}

resource "scaleway_lb_acl" "this" {
  for_each = local.acls

  frontend_id = scaleway_lb_frontend.this[each.value.frontend].id
  name        = "${var.name}-${each.value.name}"
  description = each.value.description
  index       = each.value.index

  action {
    type = each.value.action.type

    dynamic "redirect" {
      for_each = each.value.action.redirect == null ? [] : [each.value.action.redirect]

      content {
        type   = redirect.value.type
        target = redirect.value.target
        code   = redirect.value.code
      }
    }
  }

  match {
    ip_subnet          = length(each.value.match.ip_subnets) == 0 ? null : each.value.match.ip_subnets
    ips_edge_services  = each.value.match.ips_edge_services
    http_filter        = each.value.match.http_filter
    http_filter_value  = length(each.value.match.http_filter_values) == 0 ? null : each.value.match.http_filter_values
    http_filter_option = each.value.match.http_filter_option
    invert             = each.value.match.invert
  }
}

resource "scaleway_lb_route" "this" {
  for_each = var.routes

  frontend_id       = scaleway_lb_frontend.this[each.value.frontend].id
  backend_id        = scaleway_lb_backend.this[each.value.backend].id
  match_host_header = each.value.match_host_header
  match_sni         = each.value.match_sni
  match_path_begin  = each.value.match_path_begin
  match_subdomains  = each.value.match_subdomains
}
