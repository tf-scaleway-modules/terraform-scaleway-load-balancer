# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                              PLAN-TIME CHECKS                                ║
# ║                                                                              ║
# ║  Warnings for legal but risky configurations. They never block the plan.     ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

check "ssl_compatibility_old" {
  assert {
    condition     = var.ssl_compatibility_level != "old"
    error_message = "ssl_compatibility_level = old allows obsolete TLS versions and ciphers. Use modern unless a legacy client requires it."
  }
}

check "backend_tls_not_verified" {
  assert {
    condition     = !anytrue([for b in values(var.backends) : b.ignore_ssl_server_verify])
    error_message = "A backend does not verify the TLS certificate of its servers (ignore_ssl_server_verify = true). Traffic to them can be intercepted."
  }
}

check "backend_without_servers" {
  assert {
    condition     = alltrue([for b in values(var.backends) : length(b.server_ips) > 0])
    error_message = "A backend has no server_ips: it answers every request with an error until servers are added."
  }
}

check "frontend_plain_http" {
  assert {
    condition = alltrue([
      for f in values(var.frontends) :
      length(f.certificates) > 0 ||
      var.backends[f.backend].forward_protocol != "http" ||
      anytrue([for a in values(f.acls) : a.action.type == "redirect"])
    ])
    error_message = "A frontend serves plain HTTP without redirecting to HTTPS. Add a redirect ACL or a certificate."
  }
}

check "http3_without_certificate" {
  assert {
    condition     = alltrue([for f in values(var.frontends) : !f.enable_http3 || length(f.certificates) > 0])
    error_message = "enable_http3 needs a TLS certificate on the frontend."
  }
}

check "public_frontend_without_acl" {
  assert {
    condition = !var.public_endpoint || alltrue([
      for f in values(var.frontends) : length(f.acls) > 0 || contains([80, 443], f.inbound_port)
    ])
    error_message = "A frontend on a public Load Balancer has no ACL and is open to the internet. Restrict it with a deny + invert ACL."
  }
}

# Wide subnets make an ACL useless: an allow ACL then admits (almost) everyone,
# and a deny + invert allow-list then denies (almost) nobody. The inverted allow
# ACL is rejected outright by the frontends validation.
check "acl_wide_ranges" {
  assert {
    condition = var.allow_public_access || alltrue(flatten([
      for f in values(var.frontends) : [
        for a in values(f.acls) : [
          for s in a.match.ip_subnets :
          !(a.action.type == "allow" || (a.action.type == "deny" && a.match.invert)) || !strcontains(s, "/") ||
          tonumber(split("/", s)[1]) >= (strcontains(s, ":") ? 16 : 8)
        ]
      ]
    ]))
    error_message = "An ACL covers a very wide range: an allow ACL admits almost everyone, or a deny + invert allow-list denies almost nobody (IPv4 prefix shorter than /8 or IPv6 prefix shorter than /16, including 0.0.0.0/0 and ::/0). Restrict it, or set allow_public_access = true to acknowledge it."
  }
}
