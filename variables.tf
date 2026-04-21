variable region {
  type        = string
  default     = "us-east-1"
  description = "AWS region"
}

variable vpc_cidr {
  type        = string
  default     = "10.0.0.0/16"
  description = "VPC CIDR"
}

variable vpc_azs {
  type        = list(string)
  default     = ["us-east-1a", "us-east-1b"]
  description = "VPC AZs"
}
