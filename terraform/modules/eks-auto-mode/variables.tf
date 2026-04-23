variable "name" { type = string }
variable "region" { type = string }
variable "eks_cluster_version" { type = string }
variable "vpc_id" { type = string }
variable "vpc_cidr" { type = string }
variable "subnet_ids" { type = list(string) }
variable "domain" { type = string }
variable "efs_file_system_id" { type = string }
variable "gpu_nodepool_capacity_type" { type = list(string) }
variable "gpu_nodepool_instance_family" { type = list(string) }
variable "enable_nginx" {
  type    = bool
  default = true
}
variable "enable_lws" {
  type    = bool
  default = true
}

variable "enable_llm_d" {
  type    = bool
  default = false
}
variable "hf_token" {
  type      = string
  sensitive = true
  default   = ""
}
variable "llm_d_gpu_instance_type" {
  type    = string
  default = "g6e.48xlarge"
}
variable "llm_d_gpu_node_count" {
  type    = number
  default = 1
}

terraform {
  required_version = ">= 1.5"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.15.0"
    }
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 2.38.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 2.17.0"
    }
    kubectl = {
      source  = "alekc/kubectl"
      version = "~> 2.1.3"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5.3"
    }
  }
}
