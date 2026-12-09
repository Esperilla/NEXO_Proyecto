terraform {
  required_version = ">= 1.8.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.14"
    }
    wireguard = {
      source  = "OJFord/wireguard"
      version = "~> 0.3"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }

  # Estado local en tofu/terraform.tfstate (ignorado por Git). Ver docs/adr/ADR-01-aprovisionamiento.md
}

provider "azurerm" {
  features {
    resource_group {
      # Permite que "tofu destroy" elimine el grupo aunque Azure haya creado recursos auxiliares dentro
      prevent_deletion_if_contains_resources = false
    }
  }
  # La suscripción se toma de ARM_SUBSCRIPTION_ID (nexo.ps1 la obtiene de "az account show")
}
