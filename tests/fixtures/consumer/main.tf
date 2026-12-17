# A configuration that calls the module as its users do: as a child module, with inputs
# that are only known after apply (cloud-init data built from other resources, a
# network adopted by the ID of a resource created in the same apply). Used by
# tests/consumer.tftest.hcl, with a mocked provider.

terraform {
  required_version = ">= 1.9"

  required_providers {
    openstack = {
      source  = "terraform-provider-openstack/openstack"
      version = "~> 3.2"
    }
  }
}

# Created in the same apply: their IDs are unknown at plan time.
resource "openstack_networking_network_v2" "shared" {
  name = "shared"
}

resource "openstack_networking_subnet_v2" "shared" {
  network_id = openstack_networking_network_v2.shared.id
  cidr       = "192.168.200.0/24"
}

resource "openstack_networking_secgroup_v2" "seed" {
  name = "seed"
}

module "tenant" {
  source = "../../.."

  tenant = {
    existing = {
      networks = {
        public = { id = "net-public" }
        shared = {
          id      = openstack_networking_network_v2.shared.id
          subnets = { main = { id = openstack_networking_subnet_v2.shared.id } }
        }
      }
    }

    networks = {
      app = {
        subnets = { main = { cidr = "192.168.10.0/24" } }
        routers = {
          out    = { external_network = "public", internal_subnet = "main", default_gateway = true }
          planes = { internal_subnet = "main", interfaces = { shared = { network = "shared", subnet = "main" } } }
        }
      }
    }

    security_groups = {
      web = { rules = { http = { direction = "ingress", protocol = "tcp", port_min = 80, port_max = 80 } } }
    }

    server_groups = { web = { policy = "soft-anti-affinity" } }

    instances = {
      for i in [1, 2] : "web-${i}" => {
        az           = "nova"
        flavor       = "m1.small"
        image        = "ubuntu"
        server_group = "web"
        # Built from a resource of the same apply, as a bootstrap script that carries
        # an address or an identifier: unknown at plan time.
        user_data = "#cloud-config\n# seed ${openstack_networking_secgroup_v2.seed.id}\n"
        ports     = { main = { network = "app", subnet = "main", security_groups = ["web"] } }
      }
    }

    load_balancers = {
      web = {
        vip = { network = "app", subnet = "main" }
        listeners = {
          http = { protocol = "TCP", port = 80, pool = { protocol = "TCP", members = ["web-1.main", "web-2.main"] } }
        }
      }
    }
  }
}

output "instances" {
  description = "The instances of the module, keyed like the input."
  value       = module.tenant.instances
}
