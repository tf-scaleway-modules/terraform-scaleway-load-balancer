# ╔══════════════════════════════════════════════════════════════════════════════╗
# ║                              MODULE OUTPUTS                                  ║
# ║                                                                              ║
# ║  Outputs for the Load Balancer, its endpoints and the objects it holds.      ║
# ║  None carries a secret.                                                      ║
# ╚══════════════════════════════════════════════════════════════════════════════╝

output "lb_id" {
  description = "The ID of the Load Balancer, in the form `<zone>/<uuid>`."
  value       = scaleway_lb.this.id
}

output "lb_name" {
  description = "The name of the Load Balancer."
  value       = scaleway_lb.this.name
}

output "zone" {
  description = "The zone of the Load Balancer."
  value       = scaleway_lb.this.zone
}

output "region" {
  description = "The region of the Load Balancer."
  value       = scaleway_lb.this.region
}

output "project_id" {
  description = "The ID of the Scaleway project of the Load Balancer (the provider default project when the project_id input is null)."
  value       = scaleway_lb.this.project_id
}

output "public_endpoint" {
  description = "Public addresses of the Load Balancer (`ipv4`, `ipv6`, both null when absent), null when `public_endpoint = false`. Destroying the module releases the IPs it created: DNS records pointing at them are left dangling."
  value = var.public_endpoint ? {
    ipv4 = scaleway_lb.this.ip_address == "" ? null : scaleway_lb.this.ip_address
    ipv6 = scaleway_lb.this.ipv6_address == "" ? null : scaleway_lb.this.ipv6_address
  } : null
}

output "private_endpoint" {
  description = "Private addresses (`id`, `address`) the Load Balancer holds on its Private Networks, an empty list without attachment."
  value       = scaleway_lb.this.private_ips
}

output "connection_host" {
  description = "The public IPv4 address (else IPv6) of the Load Balancer, null when it is private. A Load Balancer has several frontends, so there is no single connection port: see `frontend_ids` and your `frontends` input."
  value = !var.public_endpoint ? null : try(
    coalesce(scaleway_lb.this.ip_address, scaleway_lb.this.ipv6_address),
    null
  )
}

output "backend_ids" {
  description = "IDs of the backends, keyed like the `backends` input."
  value       = { for k, v in scaleway_lb_backend.this : k => v.id }
}

output "frontend_ids" {
  description = "IDs of the frontends, keyed like the `frontends` input."
  value       = { for k, v in scaleway_lb_frontend.this : k => v.id }
}

output "certificate_ids" {
  description = "IDs of the Let's Encrypt certificates, keyed like the `certificates` input."
  value       = { for k, v in scaleway_lb_certificate.this : k => v.id }
}

output "acl_ids" {
  description = "IDs of the ACLs, keyed `<frontend key>/<acl key>`."
  value       = { for k, v in scaleway_lb_acl.this : k => v.id }
}

output "route_ids" {
  description = "IDs of the routes, keyed like the `routes` input."
  value       = { for k, v in scaleway_lb_route.this : k => v.id }
}

output "certificates" {
  description = "Let's Encrypt certificates keyed like the input: `id`, `status` (`ready` once issued), `common_name` and `not_valid_after`. Public data, not sensitive."
  value = {
    for k, v in scaleway_lb_certificate.this : k => {
      id              = v.id
      status          = v.status
      common_name     = v.common_name
      not_valid_after = v.not_valid_after
    }
  }
}
