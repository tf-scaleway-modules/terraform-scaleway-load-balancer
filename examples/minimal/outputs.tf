output "lb_id" {
  description = "The ID of the Load Balancer."
  value       = module.load_balancer.lb_id
}

output "private_endpoint" {
  description = "Private addresses of the Load Balancer."
  value       = module.load_balancer.private_endpoint
}

output "public_endpoint" {
  description = "Public addresses of the Load Balancer, null because it is private."
  value       = module.load_balancer.public_endpoint
}
