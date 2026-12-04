variable "aws_region" {
  description = "Region of the load balancer. The ACM certificate must live in the SAME region as the ALB"
  type        = string
  default     = "ap-south-1"
}

variable "project" {
  type    = string
  default = "petclinic"
}

variable "domain_name" {
  description = "The domain you registered in Route 53, for example myname.click. Its hosted zone is created automatically at registration"
  type        = string
}

variable "app_host" {
  description = "Host name label for the application: <app_host>.<domain_name>"
  type        = string
  default     = "petclinic"
}
