# Complete Load Balancer (also the real-account test, see TESTING.md): a public
# LB-S on a flexible IP that the example creates first, because the DNS record
# must exist before Let's Encrypt can issue the certificate. HTTP redirects to
# HTTPS, HTTPS is served with the certificate, a host route sends api traffic to
# a second backend, and an optional IP allow-list restricts HTTPS.
#
# Destroying the module releases nothing it did not create: the IP and the DNS
# record belong to this example and are destroyed with it. In your own code,
# DNS records you point at module-created IPs are left dangling by a destroy.

variable "dns_zone" {
  description = "DNS zone that hosts the record (the zone must be managed by Scaleway Domains and DNS)."
  type        = string
}

variable "record_name" {
  description = "Relative name of the A record inside dns_zone, for example `lb.example`; the certificate is issued for `<record_name>.<dns_zone>`."
  type        = string
}

variable "suffix" {
  description = "Suffix of the resource names (`tfmod-lb-it-<suffix>`); the integration run sets a unique one."
  type        = string
  default     = "complete"
}

variable "allowed_cidrs" {
  description = "Source networks allowed on the HTTPS frontend (everyone else is denied); empty leaves HTTPS open to the internet."
  type        = list(string)
  default     = []
}

locals {
  hostname = "${var.record_name}.${var.dns_zone}"
  prefix   = "tfmod-lb-it-${var.suffix}"
  tags     = ["purpose=module-test", "run=${local.prefix}"]
}

resource "scaleway_vpc_private_network" "this" {
  name = local.prefix
  tags = local.tags
}

resource "scaleway_lb_ip" "this" {
  tags = local.tags
}

resource "scaleway_domain_record" "this" {
  dns_zone = var.dns_zone
  name     = var.record_name
  type     = "A"
  data     = scaleway_lb_ip.this.ip_address
  ttl      = 60
}

module "load_balancer" {
  source = "../.."

  name             = local.prefix
  description      = "Complete example of the module"
  tags             = local.tags
  public_endpoint  = true
  ip_ids           = [scaleway_lb_ip.this.id]
  private_networks = { app = { pn_id = scaleway_vpc_private_network.this.id } }

  backends = {
    web = {
      forward_port = 8080
      server_ips   = [scaleway_lb_ip.this.ip_address] # dummy target: the LB's own IP on a closed port (the API only accepts private or Scaleway-owned IPs)
      health_check = { type = "http", uri = "/" }
    }
    api = {
      forward_port    = 8081
      server_ips      = [scaleway_lb_ip.this.ip_address]
      sticky_sessions = "cookie"

      sticky_sessions_cookie_name = "SRV"
      health_check                = { type = "http", uri = "/healthz" }
    }
  }

  certificates = {
    site = { common_name = local.hostname }
  }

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
      acls = length(var.allowed_cidrs) == 0 ? {} : {
        allow-list = {
          index       = 0
          description = "Deny everyone except the allowed networks"
          action      = { type = "deny" }
          match       = { ip_subnets = var.allowed_cidrs, invert = true }
        }
      }
    }
  }

  routes = {
    api = { frontend = "https", backend = "api", match_host_header = "api.${local.hostname}" }
  }

  depends_on = [scaleway_domain_record.this] # the certificate needs the A record
}
