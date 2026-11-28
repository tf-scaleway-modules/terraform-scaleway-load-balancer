mock_provider "scaleway" {
  mock_resource "scaleway_lb" {
    defaults = {
      id           = "fr-par-1/11111111-2222-3333-4444-555555555555"
      zone         = "fr-par-1"
      region       = "fr-par"
      ip_address   = "51.0.0.1"
      ipv6_address = ""
      private_ips = [
        { id = "fr-par/aaaaaaaa-2222-3333-4444-555555555555", address = "10.0.0.2" }
      ]
    }
  }

  mock_resource "scaleway_lb_ip" {
    defaults = {
      id = "fr-par-1/22222222-2222-3333-4444-555555555555"
    }
  }

  mock_resource "scaleway_lb_certificate" {
    defaults = {
      id              = "fr-par-1/33333333-2222-3333-4444-555555555555"
      status          = "ready"
      common_name     = "lb.example.com"
      not_valid_after = "2027-02-01T00:00:00Z"
    }
  }

  mock_resource "scaleway_lb_backend" {
    defaults = {
      id = "fr-par-1/44444444-2222-3333-4444-555555555555"
    }
  }

  mock_resource "scaleway_lb_frontend" {
    defaults = {
      id = "fr-par-1/55555555-2222-3333-4444-555555555555"
    }
  }

  mock_resource "scaleway_lb_acl" {
    defaults = {
      id = "fr-par-1/66666666-2222-3333-4444-555555555555"
    }
  }

  mock_resource "scaleway_lb_route" {
    defaults = {
      id = "fr-par-1/77777777-2222-3333-4444-555555555555"
    }
  }
}

variables {
  name             = "test-lb"
  private_networks = { app = { pn_id = "11111111-2222-3333-4444-555555555555" } }
  backends = {
    web = { forward_port = 8080, server_ips = ["10.0.0.10"] }
    raw = { forward_protocol = "tcp", forward_port = 5432, server_ips = ["10.0.0.11"] }
  }
}

# ------------------------------------------------------------------------------
# Happy paths
# ------------------------------------------------------------------------------

run "private_only" {
  command = plan

  assert {
    condition     = length(scaleway_lb_ip.this) == 0 && scaleway_lb.this.assign_flexible_ip == false && scaleway_lb.this.type == "LB-S" && scaleway_lb.this.ssl_compatibility_level == "ssl_compatibility_level_modern" && scaleway_lb.this.external_private_networks && length(scaleway_lb_private_network.this) == 1
    error_message = "Defaults: private-only, no flexible IP, LB-S, modern, external private networks"
  }
}

run "public_ipv4" {
  command = plan

  variables {
    public_endpoint = true
  }

  assert {
    condition     = length(scaleway_lb_ip.this) == 1 && contains(keys(scaleway_lb_ip.this), "ipv4") && !scaleway_lb_ip.this["ipv4"].is_ipv6
    error_message = "One flexible IPv4"
  }
}

run "public_dual_stack" {
  command = plan

  variables {
    public_endpoint = true
    public_ipv6     = true
  }

  assert {
    condition     = length(scaleway_lb_ip.this) == 2 && scaleway_lb_ip.this["ipv6"].is_ipv6
    error_message = "IPv4 and IPv6 are created"
  }
}

run "supplied_ip_ids" {
  command = plan

  variables {
    public_endpoint = true
    ip_ids          = ["fr-par-1/22222222-2222-3333-4444-555555555555"]
  }

  assert {
    condition     = length(scaleway_lb_ip.this) == 0
    error_message = "No IP is created when ip_ids is supplied"
  }
}

run "private_network_ids_regional" {
  command = apply

  variables {
    private_networks = {
      a = { pn_id = "11111111-2222-3333-4444-555555555555" }
      b = { pn_id = "fr-par/11111111-2222-3333-4444-555555555555", ipam_ip_id = "99999999-2222-3333-4444-555555555555" }
    }
  }

  assert {
    condition     = scaleway_lb_private_network.this["a"].private_network_id == "fr-par/11111111-2222-3333-4444-555555555555" && scaleway_lb_private_network.this["b"].private_network_id == "fr-par/11111111-2222-3333-4444-555555555555" && one(scaleway_lb_private_network.this["b"].ipam_ip_ids) == "fr-par/99999999-2222-3333-4444-555555555555"
    error_message = "Private Network and IPAM ids are sent as <region>/<uuid>"
  }
}

run "backends_health_checks" {
  command = plan

  variables {
    backends = {
      tcp  = { forward_port = 1, server_ips = ["10.0.0.1"] }
      http = { forward_port = 2, server_ips = ["10.0.0.2"], health_check = { type = "http", uri = "/healthz" } }
      tls = {
        forward_port                = 443
        server_ips                  = ["2001:db8::1"]
        ssl_bridging                = true
        sticky_sessions             = "cookie"
        sticky_sessions_cookie_name = "SRV"
        proxy_protocol              = "v2"
        health_check                = { type = "https", sni = "example.com", port = 8443 }
      }
    }
  }

  assert {
    condition     = length(scaleway_lb_backend.this["tcp"].health_check_tcp) == 1 && length(scaleway_lb_backend.this["tcp"].health_check_http) == 0 && one(scaleway_lb_backend.this["http"].health_check_http).uri == "/healthz" && one(scaleway_lb_backend.this["http"].health_check_http).code == 200 && scaleway_lb_backend.this["tcp"].health_check_port == 1 && one(scaleway_lb_backend.this["tls"].health_check_https).sni == "example.com" && scaleway_lb_backend.this["tls"].health_check_port == 8443 && scaleway_lb_backend.this["tls"].proxy_protocol == "v2" && scaleway_lb_backend.this["tls"].sticky_sessions == "cookie" && scaleway_lb_backend.this["tcp"].name == "test-lb-tcp"
    error_message = "Exactly one health check per backend, defaults and names"
  }
}

run "frontends_redirect_and_https" {
  command = plan

  variables {
    public_endpoint = true
    certificates    = { site = { common_name = "lb.example.com" } }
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
      https = {
        backend      = "web"
        inbound_port = 443
        certificates = ["site"]
      }
    }
    routes = {
      api = { frontend = "https", backend = "raw", match_host_header = "api.example.com", match_subdomains = true }
      sni = { frontend = "https", backend = "raw", match_sni = "tls.example.com" }
      pth = { frontend = "https", backend = "raw", match_path_begin = "/api" }
    }
  }

  assert {
    condition     = scaleway_lb_frontend.this["http"].external_acls && scaleway_lb_frontend.this["http"].timeout_client == "10m" && !scaleway_lb_frontend.this["https"].enable_http3 && length(scaleway_lb_acl.this) == 1 && scaleway_lb_acl.this["http/to-https"].name == "test-lb-http-to-https" && one(one(scaleway_lb_acl.this["http/to-https"].action).redirect).code == 301 && one(scaleway_lb_certificate.this["site"].letsencrypt).common_name == "lb.example.com" && scaleway_lb_route.this["api"].match_subdomains && length(scaleway_lb_route.this) == 3
    error_message = "HTTP redirect + HTTPS frontend, certificate and routes planned"
  }
}

run "deny_invert_allow_list" {
  command = plan

  variables {
    public_endpoint = true
    certificates    = { site = { common_name = "lb.example.com" } }
    frontends = {
      https = {
        backend      = "web"
        inbound_port = 443
        certificates = ["site"]
        acls = {
          office = {
            index  = 0
            action = { type = "deny" }
            match  = { ip_subnets = ["203.0.113.0/24", "198.51.100.7"], invert = true }
          }
        }
      }
    }
  }

  assert {
    condition     = scaleway_lb_acl.this["https/office"].match[0].invert && length(scaleway_lb_acl.this) == 1
    error_message = "deny + invert allow-list is accepted without allow_public_access"
  }
}

run "lock_to_edge_services" {
  command = plan

  variables {
    public_endpoint = true
    certificates    = { site = { common_name = "lb.example.com" } }
    frontends = {
      https = {
        backend      = "web"
        inbound_port = 443
        certificates = ["site"]
        acls = {
          edge-only = {
            index  = 0
            action = { type = "deny" }
            match  = { ips_edge_services = true, invert = true }
          }
        }
      }
    }
  }

  assert {
    condition     = scaleway_lb_acl.this["https/edge-only"].match[0].ips_edge_services && scaleway_lb_acl.this["https/edge-only"].match[0].invert
    error_message = "Edge Services lock is planned"
  }
}

run "allow_everyone_acknowledged" {
  command = plan

  variables {
    public_endpoint     = true
    certificates        = { site = { common_name = "lb.example.com" } }
    allow_public_access = true
    frontends = {
      https = {
        backend      = "web"
        inbound_port = 443
        certificates = ["site"]
        acls = {
          open = {
            index  = 0
            action = { type = "allow" }
            match  = { ip_subnets = ["0.0.0.0/0"] }
          }
          inv = {
            index  = 1
            action = { type = "allow" }
            match  = { ip_subnets = ["203.0.113.0/24"], invert = true }
          }
        }
      }
    }
  }

  assert {
    condition     = length(scaleway_lb_acl.this) == 2
    error_message = "Wide allow ACLs are accepted with allow_public_access"
  }
}

run "deny_everyone_accepted" {
  command = plan

  variables {
    public_endpoint = true
    certificates    = { site = { common_name = "lb.example.com" } }
    frontends = {
      https = {
        backend      = "web"
        inbound_port = 443
        certificates = ["site"]
        acls = {
          none = {
            index  = 0
            action = { type = "deny" }
            match  = { ip_subnets = ["0.0.0.0/0"] }
          }
        }
      }
    }
  }

  assert {
    condition     = length(scaleway_lb_acl.this) == 1
    error_message = "deny 0.0.0.0/0 is accepted without warning"
  }
}

# ------------------------------------------------------------------------------
# Rejected inputs: variable validations
# ------------------------------------------------------------------------------

run "rejects_project_id" {
  command         = plan
  expect_failures = [var.project_id]

  variables {
    project_id = "abc"
  }
}

run "rejects_zone" {
  command         = plan
  expect_failures = [var.zone]

  variables {
    zone = "fr-par-3"
  }
}

run "rejects_name" {
  command         = plan
  expect_failures = [var.name]

  variables {
    name = "1-lb"
  }
}

run "rejects_tags" {
  command         = plan
  expect_failures = [var.tags]

  variables {
    tags = ["env"]
  }
}

run "rejects_type" {
  command         = plan
  expect_failures = [var.type]

  variables {
    type = "LB-XL"
  }
}

run "rejects_ssl_level" {
  command         = plan
  expect_failures = [var.ssl_compatibility_level]

  variables {
    ssl_compatibility_level = "strict"
  }
}

run "rejects_bare_ip_id" {
  command         = plan
  expect_failures = [var.ip_ids]

  variables {
    public_endpoint = true
    ip_ids          = ["22222222-2222-3333-4444-555555555555"]
  }
}

run "rejects_pn_id" {
  command         = plan
  expect_failures = [var.private_networks]

  variables {
    private_networks = { app = { pn_id = "pn-1" } }
  }
}

run "rejects_pn_count" {
  command         = plan
  expect_failures = [var.private_networks]

  variables {
    private_networks = {
      p0 = { pn_id = "11111111-2222-3333-4444-555555555555" }
      p1 = { pn_id = "11111111-2222-3333-4444-555555555555" }
      p2 = { pn_id = "11111111-2222-3333-4444-555555555555" }
      p3 = { pn_id = "11111111-2222-3333-4444-555555555555" }
      p4 = { pn_id = "11111111-2222-3333-4444-555555555555" }
      p5 = { pn_id = "11111111-2222-3333-4444-555555555555" }
      p6 = { pn_id = "11111111-2222-3333-4444-555555555555" }
      p7 = { pn_id = "11111111-2222-3333-4444-555555555555" }
      p8 = { pn_id = "11111111-2222-3333-4444-555555555555" }
    }
  }
}

run "rejects_pn_key" {
  command         = plan
  expect_failures = [var.private_networks]

  variables {
    private_networks = { App_Net = { pn_id = "11111111-2222-3333-4444-555555555555" } }
  }
}

run "rejects_backend_key" {
  command         = plan
  expect_failures = [var.backends]

  variables {
    backends = { Web = { forward_port = 80 } }
  }
}

run "rejects_forward_protocol" {
  command         = plan
  expect_failures = [var.backends]

  variables {
    backends = { web = { forward_protocol = "https", forward_port = 80 } }
  }
}

run "rejects_forward_port" {
  command         = plan
  expect_failures = [var.backends]

  variables {
    backends = { web = { forward_port = 70000 } }
  }
}

run "rejects_algorithm" {
  command         = plan
  expect_failures = [var.backends]

  variables {
    backends = { web = { forward_port = 80, forward_port_algorithm = "random" } }
  }
}

run "rejects_server_ip" {
  command         = plan
  expect_failures = [var.backends]

  variables {
    backends = { web = { forward_port = 80, server_ips = ["backend.example.com"] } }
  }
}

run "rejects_sticky" {
  command         = plan
  expect_failures = [var.backends]

  variables {
    backends = { web = { forward_port = 80, sticky_sessions = "ip" } }
  }
}

run "rejects_cookie_without_name" {
  command         = plan
  expect_failures = [var.backends]

  variables {
    backends = { web = { forward_port = 80, sticky_sessions = "cookie" } }
  }
}

run "rejects_proxy_protocol" {
  command         = plan
  expect_failures = [var.backends]

  variables {
    backends = { web = { forward_port = 80, proxy_protocol = "v3" } }
  }
}

run "rejects_marked_down" {
  command         = plan
  expect_failures = [var.backends]

  variables {
    backends = { web = { forward_port = 80, on_marked_down_action = "drop" } }
  }
}

run "rejects_verify_without_bridging" {
  command         = plan
  expect_failures = [var.backends]

  variables {
    backends = { web = { forward_port = 80, ignore_ssl_server_verify = true } }
  }
}

run "rejects_health_check_type" {
  command         = plan
  expect_failures = [var.backends]

  variables {
    backends = { web = { forward_port = 80, health_check = { type = "icmp" } } }
  }
}

run "rejects_duration" {
  command         = plan
  expect_failures = [var.backends]

  variables {
    backends = { web = { forward_port = 80, health_check = { delay = "soon" } } }
  }
}

run "rejects_certificate_wildcard" {
  command         = plan
  expect_failures = [var.certificates]

  variables {
    public_endpoint = true
    certificates    = { site = { common_name = "*.example.com" } }
  }
}

run "rejects_certificate_key" {
  command         = plan
  expect_failures = [var.certificates]

  variables {
    public_endpoint = true
    certificates    = { Site = { common_name = "lb.example.com" } }
  }
}

run "rejects_frontend_key" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { Raw = { backend = "raw", inbound_port = 5432 } }
  }
}

run "rejects_unknown_backend" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "nope", inbound_port = 5432 } }
  }
}

run "rejects_unknown_certificate" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "raw", inbound_port = 5432, certificates = ["nope"] } }
  }
}

run "rejects_inbound_port" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "raw", inbound_port = 0 } }
  }
}

run "rejects_duplicate_port" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = {
      a = { backend = "raw", inbound_port = 5432 }
      b = { backend = "raw", inbound_port = 5432 }
    }
  }
}

run "rejects_timeout_client" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "raw", inbound_port = 5432, timeout_client = "later" } }
  }
}

run "rejects_rate_limit" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "raw", inbound_port = 5432, connection_rate_limit = -1 } }
  }
}

run "rejects_duplicate_acl_index" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "raw", inbound_port = 5432, acls = {
      a = { index = 0, action = { type = "deny" }, match = { ip_subnets = ["203.0.113.0/24"] } }
      b = { index = 0, action = { type = "deny" }, match = { ip_subnets = ["203.0.113.0/24"] } }
    } } }
  }
}

run "rejects_negative_acl_index" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "raw", inbound_port = 5432, acls = { a = { index = -1, action = { type = "deny" }, match = { ip_subnets = ["203.0.113.0/24"] } } } } }
  }
}

run "rejects_acl_action" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "raw", inbound_port = 5432, acls = { a = { index = 0, action = { type = "drop" }, match = { ip_subnets = ["203.0.113.0/24"] } } } } }
  }
}

run "rejects_redirect_missing" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "web", inbound_port = 5432, acls = { a = { index = 0, action = { type = "redirect" }, match = { ip_subnets = ["203.0.113.0/24"] } } } } }
  }
}

run "rejects_redirect_on_deny" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "raw", inbound_port = 5432, acls = { a = { index = 0, action = { type = "deny", redirect = { type = "scheme", target = "https" } }, match = { ip_subnets = ["203.0.113.0/24"] } } } } }
  }
}

run "rejects_redirect_type" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "web", inbound_port = 5432, acls = { a = { index = 0, action = { type = "redirect", redirect = { type = "path", target = "https" } }, match = { ip_subnets = ["203.0.113.0/24"] } } } } }
  }
}

run "rejects_redirect_code" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "web", inbound_port = 5432, acls = { a = { index = 0, action = { type = "redirect", redirect = { type = "scheme", target = "https", code = 304 } }, match = { ip_subnets = ["203.0.113.0/24"] } } } } }
  }
}

run "rejects_http_acl_on_tcp_backend" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "raw", inbound_port = 5432, acls = { a = { index = 0, action = { type = "deny" }, match = { http_filter = "path_begin", http_filter_values = ["/"] } } } } }
  }
}

run "rejects_empty_match" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "raw", inbound_port = 5432, acls = { a = { index = 0, action = { type = "deny" }, match = {} } } } }
  }
}

run "rejects_subnet" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "raw", inbound_port = 5432, acls = { a = { index = 0, action = { type = "deny" }, match = { ip_subnets = ["10.0.0.0/33"] } } } } }
  }
}

run "rejects_http_filter" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "web", inbound_port = 5432, acls = { a = { index = 0, action = { type = "deny" }, match = { http_filter = "path_contains", http_filter_values = ["/"] } } } } }
  }
}

run "rejects_filter_without_values" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "web", inbound_port = 5432, acls = { a = { index = 0, action = { type = "deny" }, match = { http_filter = "path_begin" } } } } }
  }
}

run "rejects_header_without_option" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "web", inbound_port = 5432, acls = { a = { index = 0, action = { type = "deny" }, match = { http_filter = "http_header_match", http_filter_values = ["x"] } } } } }
  }
}

run "rejects_allow_everyone" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "raw", inbound_port = 5432, acls = { a = { index = 0, action = { type = "allow" }, match = { ip_subnets = ["0.0.0.0/0"] } } } } }
  }
}

run "rejects_allow_ipv6_everyone" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "raw", inbound_port = 5432, acls = { a = { index = 0, action = { type = "allow" }, match = { ip_subnets = ["::/0"] } } } } }
  }
}

run "rejects_allow_inverted" {
  command         = plan
  expect_failures = [var.frontends]

  variables {
    frontends = { x = { backend = "raw", inbound_port = 5432, acls = { a = { index = 0, action = { type = "allow" }, match = { ip_subnets = ["203.0.113.0/24"], invert = true } } } } }
  }
}

run "rejects_route_no_match" {
  command         = plan
  expect_failures = [var.routes]

  variables {
    routes    = { r = { frontend = "x", backend = "web" } }
    frontends = { x = { backend = "raw", inbound_port = 5432 } }
  }
}

run "rejects_route_two_matches" {
  command         = plan
  expect_failures = [var.routes]

  variables {
    routes    = { r = { frontend = "x", backend = "web", match_sni = "a.example.com", match_host_header = "a.example.com" } }
    frontends = { x = { backend = "raw", inbound_port = 5432 } }
  }
}

run "rejects_route_unknown_keys" {
  command         = plan
  expect_failures = [var.routes]

  variables {
    routes = { r = { frontend = "nope", backend = "web", match_sni = "a.example.com" } }
  }
}

run "rejects_route_key" {
  command         = plan
  expect_failures = [var.routes]

  variables {
    routes    = { R = { frontend = "x", backend = "web", match_sni = "a.example.com" } }
    frontends = { x = { backend = "raw", inbound_port = 5432 } }
  }
}

# ------------------------------------------------------------------------------
# Rejected inputs: preconditions on scaleway_lb.this
# ------------------------------------------------------------------------------

run "rejects_neither_private_nor_public" {
  command         = plan
  expect_failures = [scaleway_lb.this]

  variables {
    private_networks = {}
  }
}

run "rejects_ipv6_without_public" {
  command         = plan
  expect_failures = [scaleway_lb.this]

  variables {
    public_ipv6 = true
  }
}

run "rejects_ip_ids_without_public" {
  command         = plan
  expect_failures = [scaleway_lb.this]

  variables {
    ip_ids = ["fr-par-1/22222222-2222-3333-4444-555555555555"]
  }
}

run "rejects_ip_ids_with_ipv6" {
  command         = plan
  expect_failures = [scaleway_lb.this]

  variables {
    public_endpoint = true
    public_ipv6     = true
    ip_ids          = ["fr-par-1/22222222-2222-3333-4444-555555555555"]
  }
}

run "rejects_certificates_without_public" {
  command         = plan
  expect_failures = [scaleway_lb.this]

  variables {
    certificates = { site = { common_name = "lb.example.com" } }
  }
}

# ------------------------------------------------------------------------------
# Checks
# ------------------------------------------------------------------------------

run "check_ssl_compatibility_old" {
  command         = plan
  expect_failures = [check.ssl_compatibility_old]

  variables {
    ssl_compatibility_level = "old"
  }
}

run "check_backend_tls_not_verified" {
  command         = plan
  expect_failures = [check.backend_tls_not_verified]

  variables {
    backends = { web = { forward_port = 80, server_ips = ["10.0.0.1"], ssl_bridging = true, ignore_ssl_server_verify = true } }
  }
}

run "check_backend_without_servers" {
  command         = plan
  expect_failures = [check.backend_without_servers]

  variables {
    backends = { web = { forward_port = 80 } }
  }
}

run "check_frontend_plain_http" {
  command         = plan
  expect_failures = [check.frontend_plain_http]

  variables {
    frontends = { http = { backend = "web", inbound_port = 80 } }
  }
}

run "check_http3_without_certificate" {
  command         = plan
  expect_failures = [check.http3_without_certificate]

  variables {
    frontends = { x = { backend = "raw", inbound_port = 443, enable_http3 = true } }
  }
}

run "check_public_frontend_without_acl" {
  command         = plan
  expect_failures = [check.public_frontend_without_acl]

  variables {
    public_endpoint = true
    frontends       = { db = { backend = "raw", inbound_port = 5432 } }
  }
}

run "check_acl_wide_ranges" {
  command         = plan
  expect_failures = [check.acl_wide_ranges]

  variables {
    public_endpoint = true
    certificates    = { site = { common_name = "lb.example.com" } }
    frontends = {
      https = {
        backend      = "web"
        inbound_port = 443
        certificates = ["site"]
        acls = {
          wide = {
            index  = 0
            action = { type = "allow" }
            match  = { ip_subnets = ["128.0.0.0/1"] }
          }
        }
      }
    }
  }
}

run "check_acl_wide_deny_invert_ipv4_everyone" {
  command         = plan
  expect_failures = [check.acl_wide_ranges]

  variables {
    public_endpoint = true
    certificates    = { site = { common_name = "lb.example.com" } }
    frontends = {
      https = {
        backend      = "web"
        inbound_port = 443
        certificates = ["site"]
        acls = {
          list = {
            index  = 0
            action = { type = "deny" }
            match  = { ip_subnets = ["0.0.0.0/0"], invert = true }
          }
        }
      }
    }
  }
}

run "check_acl_wide_deny_invert_ipv6_everyone" {
  command         = plan
  expect_failures = [check.acl_wide_ranges]

  variables {
    public_endpoint = true
    certificates    = { site = { common_name = "lb.example.com" } }
    frontends = {
      https = {
        backend      = "web"
        inbound_port = 443
        certificates = ["site"]
        acls = {
          list = {
            index  = 0
            action = { type = "deny" }
            match  = { ip_subnets = ["::/0"], invert = true }
          }
        }
      }
    }
  }
}

run "check_acl_wide_deny_invert_short_prefix" {
  command         = plan
  expect_failures = [check.acl_wide_ranges]

  variables {
    public_endpoint = true
    certificates    = { site = { common_name = "lb.example.com" } }
    frontends = {
      https = {
        backend      = "web"
        inbound_port = 443
        certificates = ["site"]
        acls = {
          list = {
            index  = 0
            action = { type = "deny" }
            match  = { ip_subnets = ["128.0.0.0/1"], invert = true }
          }
        }
      }
    }
  }
}

run "check_acl_wide_deny_invert_acknowledged" {
  command = plan

  variables {
    public_endpoint     = true
    certificates        = { site = { common_name = "lb.example.com" } }
    allow_public_access = true
    frontends = {
      https = {
        backend      = "web"
        inbound_port = 443
        certificates = ["site"]
        acls = {
          list = {
            index  = 0
            action = { type = "deny" }
            match  = { ip_subnets = ["0.0.0.0/0"], invert = true }
          }
        }
      }
    }
  }

  assert {
    condition     = length(scaleway_lb_acl.this) == 1
    error_message = "Acknowledged deny + invert on a wide range is planned"
  }
}

run "clean_configuration_raises_no_check" {
  command = plan

  variables {
    public_endpoint = true
    certificates    = { site = { common_name = "lb.example.com" } }
    public_ipv6     = true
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
      https = { backend = "web", inbound_port = 443, certificates = ["site"], enable_http3 = true }
    }
  }

  assert {
    condition     = length(scaleway_lb_frontend.this) == 2
    error_message = "No check warning on a clean public configuration"
  }
}

# ------------------------------------------------------------------------------
# Outputs
# ------------------------------------------------------------------------------

run "outputs_private" {
  command = apply

  assert {
    condition     = output.public_endpoint == null && output.connection_host == null && length(output.private_endpoint) == 1 && output.private_endpoint[0].address == "10.0.0.2" && output.lb_id == "fr-par-1/11111111-2222-3333-4444-555555555555" && output.region == "fr-par" && output.frontend_ids == {} && output.certificates == {}
    error_message = "A private LB has no public endpoint and no connection host"
  }
}

run "outputs_public" {
  command = apply

  variables {
    public_endpoint = true
    certificates    = { site = { common_name = "lb.example.com" } }
    frontends = {
      https = { backend = "web", inbound_port = 443, certificates = ["site"], acls = { lock = { index = 0, action = { type = "deny" }, match = { ips_edge_services = true, invert = true } } } }
    }
    routes = { api = { frontend = "https", backend = "raw", match_host_header = "api.example.com" } }
  }

  assert {
    condition     = output.public_endpoint.ipv4 == "51.0.0.1" && output.public_endpoint.ipv6 == null && output.connection_host == "51.0.0.1" && contains(keys(output.backend_ids), "web") && contains(keys(output.frontend_ids), "https") && contains(keys(output.acl_ids), "https/lock") && contains(keys(output.route_ids), "api") && output.certificates["site"].status == "ready" && contains(keys(output.certificate_ids), "site")
    error_message = "Public outputs and id maps keyed like the inputs"
  }
}
