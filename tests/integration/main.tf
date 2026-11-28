# Integration fixture (terraform-testing): applies the module to a real
# Scaleway account. Run by run.sh, never by `tofu test`; names carry a unique
# run suffix so leftovers of an aborted run never collide with the next one.
# Three Load Balancers (LB-S, fr-par-1):
#   public   caller-supplied IP + DNS record + Let's Encrypt certificate, HTTP
#            redirect to HTTPS, HTTPS frontend, host route, Private Network;
#            the backend is the LB's own IP on a port nobody listens on (the
#            API only accepts Scaleway-owned server IPs, so TEST-NET is
#            refused): its health check fails on purpose and the LB answers 503;
#   private  Private Network only, must hold no public IP;
#   created  module-created dual-stack IPs (no certificate), restricted by an
#            allow-list ACL (deny + invert).

variable "suffix" {
  description = "Unique run suffix (lowercase letters, digits and hyphens), appended to every name."
  type        = string
}

locals {
  prefix   = "tfmod-lb-it-${var.suffix}"
  hostname = "lb-${var.suffix}.lb.tfmod-it.leminnov.net"
  tags     = ["purpose=module-test", "run=${local.prefix}"]
}

resource "scaleway_vpc_private_network" "this" {
  name = local.prefix
  tags = local.tags
}

resource "scaleway_lb_ip" "public" {
  tags = local.tags
}

# The only DNS write of the fixture: one A record under tfmod-it.leminnov.net
# (run.sh refuses to apply any other DNS change).
resource "scaleway_domain_record" "public" {
  dns_zone = "leminnov.net"
  name     = "lb-${var.suffix}.lb.tfmod-it"
  type     = "A"
  data     = scaleway_lb_ip.public.ip_address
  ttl      = 60
}

module "public" {
  source = "../.."

  name             = "${local.prefix}-pub"
  tags             = local.tags
  public_endpoint  = true
  ip_ids           = [scaleway_lb_ip.public.id]
  private_networks = { app = { pn_id = scaleway_vpc_private_network.this.id } }

  backends = {
    web = {
      forward_port = 8080
      server_ips   = [scaleway_lb_ip.public.ip_address]
      health_check = { type = "http", uri = "/", delay = "5s", timeout = "2s", max_retries = 1 }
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
    }
  }

  routes = {
    api = { frontend = "https", backend = "web", match_host_header = "api.${local.hostname}" }
  }

  depends_on = [scaleway_domain_record.public] # Let's Encrypt needs the A record
}

module "private" {
  source = "../.."

  name             = "${local.prefix}-prv"
  tags             = local.tags
  private_networks = { app = { pn_id = scaleway_vpc_private_network.this.id } }

  backends = {
    db = { forward_protocol = "tcp", forward_port = 5432, server_ips = [scaleway_lb_ip.public.ip_address] }
  }

  frontends = {
    db = { backend = "db", inbound_port = 5432 }
  }
}

module "created" {
  source = "../.."

  name            = "${local.prefix}-new"
  tags            = local.tags
  public_endpoint = true
  public_ipv6     = true

  backends = {
    db = { forward_protocol = "tcp", forward_port = 5432, server_ips = [scaleway_lb_ip.public.ip_address] }
  }

  frontends = {
    db = {
      backend      = "db"
      inbound_port = 5432
      acls = {
        allow-list = {
          index  = 0
          action = { type = "deny" }
          match  = { ip_subnets = ["203.0.113.0/24"], invert = true }
        }
      }
    }
  }
}
