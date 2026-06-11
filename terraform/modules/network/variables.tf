variable "vpc_cidr" {
  description = "CIDR block for the shared VPC."
  type        = string
  default     = "10.20.0.0/16"
}

variable "azs" {
  description = "The two availability zones to span."
  type        = list(string)
  default     = ["ap-southeast-3a", "ap-southeast-3b"]
}

variable "public_subnet_cidrs" {
  description = "Public subnet CIDRs, one per AZ (ALB + NAT + IGW)."
  type        = list(string)
  default     = ["10.20.0.0/24", "10.20.1.0/24"]
}

variable "private_app_subnet_cidrs" {
  description = "Private app subnet CIDRs, one per AZ (EC2 ASGs, internal ALB, projector Lambda ENIs)."
  type        = list(string)
  default     = ["10.20.10.0/24", "10.20.11.0/24"]
}

variable "private_data_subnet_cidrs" {
  description = "Private data subnet CIDRs, one per AZ (RDS subnet group)."
  type        = list(string)
  default     = ["10.20.20.0/24", "10.20.21.0/24"]
}

variable "tags" {
  description = "Base tags applied to all network resources."
  type        = map(string)
  default     = {}
}
