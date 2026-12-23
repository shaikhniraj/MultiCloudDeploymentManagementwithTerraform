
terraform {
  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
  }
}

# Resource group for the AKS cluster and its network.
resource "azurerm_resource_group" "this" {
  name     = "${var.name}-rg"
  location = var.location
  tags     = var.tags
}

# Virtual network for the AKS nodes.
resource "azurerm_virtual_network" "this" {
  name                = "${var.name}-vnet"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  address_space       = ["10.20.0.0/16"]
  tags                = var.tags
}

# Subnet for the AKS nodes.
resource "azurerm_subnet" "nodes" {
  name                 = "nodes"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.20.1.0/24"]
}

# AKS cluster with two regular system nodes.
resource "azurerm_kubernetes_cluster" "this" {
  name                = var.name
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  dns_prefix          = var.name
  sku_tier            = "Free"
  tags                = var.tags

  default_node_pool {
    name            = "system"
    vm_size         = var.system_vm_size
    node_count      = var.system_node_count
    vnet_subnet_id  = azurerm_subnet.nodes.id
    os_disk_size_gb = 32

    upgrade_settings {
      max_surge = "10%"
    }
  }

  identity {
    type = "SystemAssigned"
  }

  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    load_balancer_sku   = "standard"
  }
}

# Optional Spot node pool. Disabled when spot_node_count is zero.
resource "azurerm_kubernetes_cluster_node_pool" "spot" {
  count = var.spot_node_count > 0 ? 1 : 0

  name                  = "spot"
  kubernetes_cluster_id = azurerm_kubernetes_cluster.this.id
  vm_size               = var.system_vm_size
  node_count            = var.spot_node_count
  vnet_subnet_id        = azurerm_subnet.nodes.id
  mode                  = "User"
  priority              = "Spot"
  eviction_policy       = "Delete"
  spot_max_price        = -1
  tags                  = var.tags
}

# Optional cluster-admin access for the operations user.
resource "azurerm_role_assignment" "ops_cluster_admin" {
  count = var.ops_user_object_id != "" ? 1 : 0

  scope                = azurerm_kubernetes_cluster.this.id
  role_definition_name = "Azure Kubernetes Service Cluster Admin Role"
  principal_id         = var.ops_user_object_id
}
# The cluster's own identity must be able to use our subnet (nodes and load balancers).
resource "azurerm_role_assignment" "cluster_network" {
  scope                = azurerm_subnet.nodes.id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_kubernetes_cluster.this.identity[0].principal_id
}