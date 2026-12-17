# Stage 07 — changes to a deployed tenant that used to fail or cost too much.
# Creates: 1 network with 2 routers on one subnet ("a" and "b") and an interface of
# router "b" on a second network (other/) adopted by name; 1 server group with 1 instance in it.
# Driven by changes.sh, which deploys it with the previous release, upgrades it to
# this version, then changes one variable at a time and checks what the plan and
# the apply do:
#   gateway      the router that holds the subnet's gateway address moves (a -> b)
#   -replace     the router "b" is replaced with its interface on the other network
#   group_key    the server group is renamed (a moved block written by changes.sh)
#   user_data    a change that is ignored: the plan warns, until the instance is replaced
#   group_policy a policy change that Nova cannot apply: the plan warns

variable "gateway" {
  type    = string
  default = "a"
}

variable "group_key" {
  type    = string
  default = "it07-g1"
}

variable "group_policy" {
  type    = string
  default = "soft-anti-affinity"
}

variable "user_data" {
  type    = string
  default = null
}

module "tenant" {
  source = "../../.."

  tenant = {
    existing = {
      networks = {
        ext = { name = var.external_network }
        # Created by other/ (changes.sh creates it first).
        other = { name = "it07-other", subnets = { main = { name = "it07-other-main" } } }
      }
    }

    networks = {
      it07-app = {
        subnets = { main = { cidr = "192.168.157.0/24", dns_nameservers = var.dns_nameservers } }
        routers = {
          a = { external_network = "ext", internal_subnet = "main", default_gateway = var.gateway == "a" }
          b = {
            external_network = "ext"
            internal_subnet  = "main"
            default_gateway  = var.gateway == "b"
            interfaces       = { other = { network = "other", subnet = "main" } }
          }
        }
      }
    }

    server_groups = {
      (var.group_key) = { policy = var.group_policy }
    }

    instances = {
      it07-app-1 = {
        az           = var.az
        flavor       = var.flavor
        image        = var.image
        server_group = var.group_key
        user_data    = var.user_data
        ports        = { main = { network = "it07-app", subnet = "main" } }
      }
    }
  }
}

output "gateway_routers" {
  value = { for k, r in module.tenant.networks["it07-app"].routers : k => r.internal_ip }
}
