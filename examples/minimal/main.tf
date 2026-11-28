# Minimal Load Balancer: private only (no public IP), one TCP backend and
# frontend, reachable from the Private Network.

resource "scaleway_vpc_private_network" "this" {
  name = "lb-minimal"
}

module "load_balancer" {
  source = "../.."

  name             = "lb-minimal"
  private_networks = { app = { pn_id = scaleway_vpc_private_network.this.id } }

  backends = {
    db = { forward_protocol = "tcp", forward_port = 5432, server_ips = ["192.168.0.10"] }
  }

  frontends = {
    db = { backend = "db", inbound_port = 5432 }
  }
}
