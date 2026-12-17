# Mocked tests of the server groups. Nova cannot update a group, and replacing
# it replaces every instance in it: its policy and rules are never changed in
# place. The mock does not return what was stored, so the refusal of a changed
# policy is checked on a real cloud (integration stage 07-changes).

mock_provider "openstack" {}

variables {
  tenant = {
    server_groups = {
      web = { policy = "anti-affinity", max_server_per_host = 1 }
      db  = { policy = "soft-anti-affinity" }
    }
  }
}

run "create_the_groups" {
  command = apply

  assert {
    condition     = openstack_compute_servergroup_v2.this["web"].policies == tolist(["anti-affinity"]) && openstack_compute_servergroup_v2.this["db"].policies == tolist(["soft-anti-affinity"])
    error_message = "A group is created with its policy."
  }

  assert {
    condition     = toset(keys(output.server_groups)) == toset(["web", "db"])
    error_message = "Server groups are keyed like the input."
  }
}
