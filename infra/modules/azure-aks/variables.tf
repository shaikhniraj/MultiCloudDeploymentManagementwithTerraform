
variable "name" {
  type        = string
  description = "Name prefix for the cluster and its network"
  default     = "cloudcart-azure"
}

variable "location" {
  type        = string
  description = "Azure region"
}

variable "system_vm_size" {
  type        = string
  description = "VM size of the nodes (2 vCPUs, 8 GB). AKS does not support B-series for system nodes."
  default     = "Standard_D2as_v5"
}

variable "system_node_count" {
  type        = number
  description = "Number of regular nodes"
  default     = 2
}

variable "spot_node_count" {
  type        = number
  description = "Number of Spot nodes. 0 means no Spot pool."
  default     = 0
}

variable "tags" {
  type        = map(string)
  description = "Tags added to every resource"
}

variable "ops_user_object_id" {
  type        = string
  description = "Object ID of the operations user who may use kubectl on this cluster (empty = nobody)"
  default     = ""
}
