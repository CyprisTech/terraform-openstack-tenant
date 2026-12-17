# The module called as its users call it: as a child module, with inputs known only
# after apply. A check of the module that cannot be evaluated at plan time, or a lookup
# that fails while a destroy runs, fails here on Terraform (issues 3 and 7).

mock_provider "openstack" {
  mock_resource "openstack_networking_port_v2" {
    defaults = {
      all_fixed_ips = ["192.168.10.20"]
    }
  }
  mock_resource "openstack_lb_loadbalancer_v2" {
    defaults = {
      vip_port_id = "port-vip"
    }
  }
}

run "plan_with_inputs_known_after_apply" {
  command = plan

  module {
    source = "./tests/fixtures/consumer"
  }
}

# Applied, then destroyed at the end of the file: the destroy evaluates the module with
# the instances and the adopted objects already gone.
run "apply_and_destroy" {
  command = apply

  module {
    source = "./tests/fixtures/consumer"
  }

  assert {
    condition     = toset(keys(output.instances)) == toset(["web-1", "web-2"])
    error_message = "The instances are keyed like the input."
  }
}
