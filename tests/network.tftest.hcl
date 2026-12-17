# Mocked tests: no cloud required. They check that resource keys come from
# the input only, so that a single plan is enough.

mock_provider "openstack" {
  # all_fixed_ips is computed by Neutron; on a real cloud it is unknown at
  # plan time, the mock needs a concrete value.
  mock_resource "openstack_networking_port_v2" {
    defaults = {
      all_fixed_ips = ["192.0.2.1"]
    }
  }
}

variables {
  name = "app"
  subnets = {
    main = { cidr = "192.168.10.0/24", allocation_pools = [{ start = "192.168.10.20", end = "192.168.10.250" }] }
    db   = { cidr = "192.168.11.0/24", host_routes = [{ destination = "10.99.0.0/16", nexthop = "192.168.11.1" }] }
  }
  routers = {
    to-transit = {
      external_network_id = "ext-transit"
      internal_subnet     = "main"
      advertise_routes    = ["10.10.0.0/22", "10.10.4.0/22"]
    }
    to-public = {
      external_network_id = "ext-public"
      external_subnet_id  = "ext-public-v4"
      external_ip         = "203.0.113.10"
      internal_subnet     = "main"
      internal_ip         = "192.168.10.1"
    }
  }
}

run "keys_follow_the_input" {
  command = plan

  module {
    source = "./modules/network"
  }

  assert {
    condition     = toset(keys(openstack_networking_subnet_v2.this)) == toset(["main", "db"])
    error_message = "Subnets must be keyed by their input keys."
  }

  assert {
    condition     = toset(keys(openstack_networking_router_v2.this)) == toset(["to-transit", "to-public"])
    error_message = "Routers must be keyed by their input keys."
  }

  assert {
    condition     = toset(keys(openstack_networking_subnet_route_v2.this)) == toset(["db/10.99.0.0/16", "main/10.10.0.0/22", "main/10.10.4.0/22"])
    error_message = "Host routes must be keyed by subnet and destination, known at plan time."
  }

  assert {
    condition     = openstack_networking_subnet_v2.this["main"].name == "app-main"
    error_message = "Subnets are named <network>-<key>."
  }

  assert {
    condition     = length(openstack_networking_router_v2.this["to-transit"].external_fixed_ip) == 0 && length(openstack_networking_router_v2.this["to-public"].external_fixed_ip) == 1
    error_message = "external_fixed_ip is set only when external_subnet_id is given."
  }
}

run "first_router_is_the_default_gateway" {
  command = plan

  # The choice by key order is kept, with a warning (an error in v0.2.0).
  expect_failures = [check.explicit_default_gateway]

  module {
    source = "./modules/network"
  }

  variables {
    subnets = { main = { cidr = "192.168.10.0/24", gateway_ip = "192.168.10.1" } }
    routers = {
      a-out     = { external_network_id = "ext-public", internal_subnet = "main" }
      b-transit = { external_network_id = "ext-transit", internal_subnet = "main", advertise_routes = ["10.10.0.0/22"] }
    }
  }

  assert {
    condition     = keys(openstack_networking_router_interface_v2.gateway) == ["main"] && !contains(keys(openstack_networking_port_v2.router), "a-out")
    error_message = "Without explicit addresses, the first router is attached by subnet and takes the subnet's gateway address: no port of its own."
  }

  assert {
    condition     = openstack_networking_port_v2.router["b-transit"].fixed_ip[0].ip_address == null
    error_message = "Other routers get a port with an allocated address."
  }
}

run "explicit_default_gateway" {
  command = plan

  module {
    source = "./modules/network"
  }

  variables {
    subnets = { main = { cidr = "192.168.10.0/24", gateway_ip = "192.168.10.1" } }
    routers = {
      a-transit = { external_network_id = "ext-transit", internal_subnet = "main" }
      b-out     = { external_network_id = "ext-public", internal_subnet = "main", default_gateway = true }
    }
  }

  assert {
    condition     = keys(openstack_networking_port_v2.router) == ["a-transit"] && openstack_networking_port_v2.router["a-transit"].fixed_ip[0].ip_address == null
    error_message = "default_gateway = true picks the router attached by subnet; the others get a port."
  }
}

run "no_automatic_gateway_when_addresses_are_explicit" {
  command = plan

  module {
    source = "./modules/network"
  }

  assert {
    condition     = length(openstack_networking_router_interface_v2.gateway) == 0 && openstack_networking_port_v2.router["to-transit"].fixed_ip[0].ip_address == null && openstack_networking_port_v2.router["to-public"].fixed_ip[0].ip_address == "192.168.10.1"
    error_message = "When a router of the subnet sets internal_ip, nothing is automatic: every router has a port."
  }
}

run "gateway_role_on_a_router" {
  command = apply

  module {
    source = "./modules/network"
  }

  variables {
    subnets = { main = { cidr = "192.168.10.0/24", gateway_ip = "192.168.10.1" } }
    routers = {
      a = { external_network_id = "ext-public", internal_subnet = "main", default_gateway = true }
      b = { external_network_id = "ext-transit", internal_subnet = "main" }
    }
  }

  assert {
    condition     = openstack_networking_router_interface_v2.gateway["main"].router_id == openstack_networking_router_v2.this["a"].id
    error_message = "The interface by subnet belongs to the router that holds the gateway role."
  }

  assert {
    condition     = output.routers["a"].internal_ip == "192.168.10.1" && output.routers["b"].internal_ip == "192.0.2.1"
    error_message = "The gateway router answers on the gateway address, the others on their allocated address."
  }
}

# Moving the role changes router_id of the one interface keyed by subnet (a
# replacement, so the address is free before the new router takes it), and the
# port of the router that gives up its role is created in its place.
run "gateway_role_moves_to_another_router" {
  command = plan

  module {
    source = "./modules/network"
  }

  variables {
    subnets = { main = { cidr = "192.168.10.0/24", gateway_ip = "192.168.10.1" } }
    routers = {
      a = { external_network_id = "ext-public", internal_subnet = "main" }
      b = { external_network_id = "ext-transit", internal_subnet = "main", default_gateway = true }
    }
  }

  assert {
    condition     = keys(openstack_networking_router_interface_v2.gateway) == ["main"] && openstack_networking_router_interface_v2.gateway["main"].router_id == openstack_networking_router_v2.this["b"].id
    error_message = "The interface keyed by subnet follows the role to the other router."
  }

  assert {
    condition     = keys(openstack_networking_port_v2.router) == ["a"]
    error_message = "The router that gives up the role gets a port of its own."
  }
}

run "rejects_two_default_gateways" {
  command = plan

  module {
    source = "./modules/network"
  }

  variables {
    routers = {
      a = { external_network_id = "x", internal_subnet = "main", default_gateway = true }
      b = { external_network_id = "y", internal_subnet = "main", default_gateway = true }
    }
  }

  expect_failures = [var.routers]
}

run "rejects_unknown_internal_subnet" {
  command = plan

  module {
    source = "./modules/network"
  }

  variables {
    routers = { bad = { external_network_id = "x", internal_subnet = "nope" } }
  }

  expect_failures = [var.routers]
}

run "rejects_external_ip_without_subnet" {
  command = plan

  module {
    source = "./modules/network"
  }

  variables {
    routers = { bad = { external_network_id = "x", internal_subnet = "main", external_ip = "203.0.113.5" } }
  }

  expect_failures = [var.routers]
}

run "interfaces_and_routes" {
  command = plan

  module {
    source = "./modules/network"
  }

  variables {
    subnets = { main = { cidr = "10.21.0.0/24" } }
    routers = {
      egress = { external_network_id = "ext-public", internal_subnet = "main" }
      planes = {
        internal_subnet = "main"
        internal_ip     = "10.21.0.2"
        interfaces = {
          svc_public = { network_id = "net-svc", subnet_id = "sub-svc", ip_address = "172.31.0.7" }
          monitoring = { network_id = "net-mon" }
        }
        routes = [
          { destination = "10.20.0.0/24", next_hop = "172.31.0.5" },
          { destination = "10.40.0.0/24", next_hop = "172.31.1.5" },
        ]
      }
    }
  }

  assert {
    condition     = toset(keys(openstack_networking_port_v2.interface)) == toset(["planes/svc_public", "planes/monitoring"])
    error_message = "Interfaces must be keyed by router and label."
  }

  assert {
    condition     = openstack_networking_port_v2.interface["planes/svc_public"].name == "app-planes-svc_public" && length(openstack_networking_port_v2.interface["planes/monitoring"].fixed_ip) == 0
    error_message = "Interface ports are named <network>-<router>-<label>; fixed_ip only when subnet_id is given."
  }

  assert {
    condition     = toset(keys(openstack_networking_router_route_v2.this)) == toset(["planes/10.20.0.0/24", "planes/10.40.0.0/24"])
    error_message = "Router routes must be keyed by router and destination, known at plan time."
  }

  assert {
    condition     = keys(output.routers["planes"].interfaces) == ["monitoring", "svc_public"] && length(output.routers["egress"].interfaces) == 0
    error_message = "The routers output lists the interfaces of each router by label."
  }
}

run "rejects_interface_ip_without_subnet" {
  command = plan

  module {
    source = "./modules/network"
  }

  variables {
    subnets = { main = { cidr = "10.21.0.0/24" } }
    routers = { r = { internal_subnet = "main", interfaces = { p = { network_id = "n", ip_address = "172.31.0.7" } } } }
  }

  expect_failures = [var.routers]
}

run "rejects_invalid_route" {
  command = plan

  module {
    source = "./modules/network"
  }

  variables {
    subnets = { main = { cidr = "10.21.0.0/24" } }
    routers = { r = { internal_subnet = "main", routes = [{ destination = "10.20.0.0", next_hop = "172.31.0.5" }] } }
  }

  expect_failures = [var.routers]
}

run "rejects_duplicate_route_destination" {
  command = plan

  module {
    source = "./modules/network"
  }

  variables {
    subnets = { main = { cidr = "10.21.0.0/24" } }
    routers = { r = { internal_subnet = "main", routes = [{ destination = "10.20.0.0/24", next_hop = "172.31.0.5" }, { destination = "10.20.0.0/24", next_hop = "172.31.0.6" }] } }
  }

  expect_failures = [var.routers]
}

run "route_to_another_router" {
  command = plan

  module {
    source = "./modules/network"
  }

  variables {
    subnets = { main = { cidr = "10.21.0.0/24" } }
    routers = {
      transit     = { internal_subnet = "main", default_gateway = true, routes = [{ destination = "172.31.0.0/24", next_hop_router = "publication" }, { destination = "0.0.0.0/0", next_hop_router = "egress" }] }
      publication = { external_network_id = "ext-publication", internal_subnet = "main" }
      egress      = { external_network_id = "ext-public", internal_subnet = "main" }
    }
  }

  assert {
    condition     = toset(keys(openstack_networking_router_route_v2.this)) == toset(["transit/172.31.0.0/24", "transit/0.0.0.0/0"])
    error_message = "Routes naming a router are keyed by router and destination, known at plan time."
  }

  assert {
    condition     = length(openstack_networking_subnet_route_v2.this) == 0
    error_message = "Routes on the gateway router push no host route to the subnet."
  }
}

run "rejects_route_with_both_next_hops" {
  command = plan

  module {
    source = "./modules/network"
  }

  variables {
    subnets = { main = { cidr = "10.21.0.0/24" } }
    routers = {
      r = { internal_subnet = "main", routes = [{ destination = "10.20.0.0/24", next_hop = "10.21.0.9", next_hop_router = "s" }] }
      s = { internal_subnet = "main" }
    }
  }

  expect_failures = [var.routers]
}

run "rejects_route_without_next_hop" {
  command = plan

  module {
    source = "./modules/network"
  }

  variables {
    subnets = { main = { cidr = "10.21.0.0/24" } }
    routers = { r = { internal_subnet = "main", routes = [{ destination = "10.20.0.0/24" }] } }
  }

  expect_failures = [var.routers]
}

run "rejects_next_hop_router_on_another_subnet" {
  command = plan

  module {
    source = "./modules/network"
  }

  variables {
    subnets = { main = { cidr = "10.21.0.0/24" }, other = { cidr = "10.22.0.0/24" } }
    routers = {
      r = { internal_subnet = "main", routes = [{ destination = "10.20.0.0/24", next_hop_router = "s" }] }
      s = { internal_subnet = "other" }
    }
  }

  expect_failures = [var.routers]
}

run "rejects_unknown_or_self_next_hop_router" {
  command = plan

  module {
    source = "./modules/network"
  }

  variables {
    subnets = { main = { cidr = "10.21.0.0/24" } }
    routers = { r = { internal_subnet = "main", routes = [{ destination = "10.20.0.0/24", next_hop_router = "r" }, { destination = "10.30.0.0/24", next_hop_router = "nope" }] } }
  }

  expect_failures = [var.routers]
}

run "single_router_needs_no_default_gateway" {
  command = plan

  module {
    source = "./modules/network"
  }

  variables {
    subnets = { main = { cidr = "192.168.10.0/24" } }
    routers = { out = { external_network_id = "ext-public", internal_subnet = "main" } }
  }
}
