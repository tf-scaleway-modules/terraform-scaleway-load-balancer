output "hostname" {
  description = "Host name of the Let's Encrypt certificate and of the DNS record."
  value       = local.hostname
}

output "prefix" {
  description = "Name prefix of every resource of the run."
  value       = local.prefix
}

output "public" {
  description = "Outputs of the public Load Balancer module."
  value = {
    lb_id            = module.public.lb_id
    public_endpoint  = module.public.public_endpoint
    certificates     = module.public.certificates
    ip_id            = scaleway_lb_ip.public.id
    private_endpoint = module.public.private_endpoint
  }
}

output "private" {
  description = "Outputs of the private Load Balancer module."
  value = {
    lb_id            = module.private.lb_id
    public_endpoint  = module.private.public_endpoint
    private_endpoint = module.private.private_endpoint
  }
}

output "created" {
  description = "Outputs of the Load Balancer with module-created IPs."
  value = {
    lb_id           = module.created.lb_id
    public_endpoint = module.created.public_endpoint
  }
}
