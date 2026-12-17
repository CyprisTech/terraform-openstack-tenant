"""Unit tests of scripts/migrate-gateway-attachment.py: which attachments a plan migrates."""

import importlib.util
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[2] / "scripts" / "migrate-gateway-attachment.py"
spec = importlib.util.spec_from_file_location("migrate", SCRIPT)
migrate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(migrate)

NET = 'module.tenant.module.network["app"]'


def change(address, actions, before=None, after=None):
    return {"address": address, "change": {"actions": actions, "before": before, "after": after}}


class Moves(unittest.TestCase):
    def test_gateway_attachment_moved_and_port_forgotten(self):
        plan = {"resource_changes": [
            change(f'{NET}.openstack_networking_router_interface_v2.this["out"]', ["delete"], before={"router_id": "r1"}),
            change(f'{NET}.openstack_networking_port_v2.router["out"]', ["delete"], before={"id": "p1"}),
            change(f'{NET}.openstack_networking_router_interface_v2.gateway["main"]', ["create"], after={"router_id": "r1"}),
        ]}
        self.assertEqual(migrate.moves(plan), [(
            f'{NET}.openstack_networking_router_interface_v2.this["out"]',
            f'{NET}.openstack_networking_router_interface_v2.gateway["main"]',
            f'{NET}.openstack_networking_port_v2.router["out"]',
        )])

    def test_other_router_left_alone(self):
        # The gateway is created on a router whose old attachment stays (the other router of the subnet).
        plan = {"resource_changes": [
            change(f'{NET}.openstack_networking_router_interface_v2.this["transit"]', ["delete"], before={"router_id": "r2"}),
            change(f'{NET}.openstack_networking_router_interface_v2.gateway["main"]', ["create"], after={"router_id": "r1"}),
        ]}
        self.assertEqual(migrate.moves(plan), [])

    def test_new_router_and_other_module(self):
        plan = {"resource_changes": [
            # A new router: its ID is unknown at plan time, nothing exists to move.
            change(f'{NET}.openstack_networking_router_interface_v2.gateway["main"]', ["create"], after={}),
            # The same router ID in another network module is not a pair.
            change('module.tenant.module.network["db"].openstack_networking_router_interface_v2.this["out"]', ["delete"],
                   before={"router_id": "r9"}),
            change(f'{NET}.openstack_networking_router_interface_v2.gateway["db"]', ["create"], after={"router_id": "r9"}),
        ]}
        self.assertEqual(migrate.moves(plan), [])

    def test_replacement_is_not_a_move(self):
        plan = {"resource_changes": [
            change(f'{NET}.openstack_networking_router_interface_v2.this["out"]', ["delete", "create"], before={"router_id": "r1"}),
            change(f'{NET}.openstack_networking_router_interface_v2.gateway["main"]', ["create"], after={"router_id": "r1"}),
        ]}
        self.assertEqual(migrate.moves(plan), [])


if __name__ == "__main__":
    unittest.main()
