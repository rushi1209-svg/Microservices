variable "region" {
  type    = string
  default = "us-east-1"
}

variable "name_prefix" {
  type    = string
  default = "microservices"
}

variable "environment" {
  description = "dev, stage or prod. One cluster per environment."
  type        = string
  default     = "dev"
}

variable "vpc_id" {
  description = "VPC of the EKS cluster. MSK brokers are reachable only inside the VPC."
  type        = string
}

variable "subnet_ids" {
  description = "One private subnet per Availability Zone (three)."
  type        = list(string)
  validation {
    condition     = length(var.subnet_ids) == 3
    error_message = "Provide exactly three subnets, one per AZ."
  }
}

variable "client_security_group_ids" {
  description = "Security groups of the clients allowed to connect (for example the EKS node or pod security group)."
  type        = list(string)
}

variable "kafka_version" {
  description = "TODO: confirm a version MSK currently offers (aws kafka list-kafka-versions) and that the client libraries support it."
  type        = string
  default     = "3.8.x"
}

variable "broker_instance_type" {
  description = "TODO: size from real throughput. Graviton kafka.m7g.large is a common starting point."
  type        = string
  default     = "kafka.m7g.large"
}

variable "broker_count" {
  description = "Must be a multiple of 3 (one broker per AZ at minimum)."
  type        = number
  default     = 3
}

variable "broker_volume_gb" {
  description = "EBS storage per broker."
  type        = number
  default     = 100
}

variable "log_retention_days" {
  type    = number
  default = 90
}

variable "associate_scram_secret" {
  description = "Set true only after the SCRAM secret has a value (see main.tf)."
  type        = bool
  default     = false
}
