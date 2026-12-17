# Stage 07, first part: a network that the tenant of stage 07 adopts by name, as
# a private network shared with the project. It is created first, by its own
# configuration, because adopted objects are looked up at plan time.

resource "openstack_networking_network_v2" "other" {
  name = "it07-other"
}

resource "openstack_networking_subnet_v2" "other" {
  name       = "it07-other-main"
  network_id = openstack_networking_network_v2.other.id
  cidr       = "192.168.158.0/24"
  ip_version = 4
  # No gateway: nothing routes through this network.
  no_gateway = true
}
