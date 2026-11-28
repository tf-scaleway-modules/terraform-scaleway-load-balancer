output "lb_id" {
  description = "The ID of the Load Balancer."
  value       = module.load_balancer.lb_id
}

output "hostname" {
  description = "Public host name served by the Load Balancer."
  value       = local.hostname
}

output "public_endpoint" {
  description = "Public addresses of the Load Balancer."
  value       = module.load_balancer.public_endpoint
}

output "certificates" {
  description = "Let's Encrypt certificates of the Load Balancer."
  value       = module.load_balancer.certificates
}
