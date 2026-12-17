#!/usr/bin/env python3
"""Migrates the state of a configuration to the gateway attachment of v0.1.7, without touching the cloud.

Up to v0.1.6, every router of a network is attached through a port of its own:
port_v2.router["<router>"] and router_interface_v2.this["<router>"]. From v0.1.7, the router that
holds the gateway address of a subnet is attached by subnet: router_interface_v2.gateway["<subnet>"],
whose port Neutron owns. Applied as is, the plan destroys the old attachment and creates the new
one: Neutron refuses the second attachment of the router to the subnet, and refuses to detach a
router interface that one of its routes goes through (the apply then waits until its timeout).

The existing interface already is what v0.1.7 describes. This script reads a saved plan of the
configuration and, for each module instance where the plan destroys router_interface_v2.this[R]
and creates router_interface_v2.gateway[S] on the same router, moves the interface to its new
address (state mv) and forgets the port (state rm): Neutron deletes it with the interface, the
day the interface goes. The next plan changes nothing on the cloud for these routers.

    tofu plan -out=upgrade.tfplan
    scripts/migrate-gateway-attachment.py upgrade.tfplan          # prints what it would do
    scripts/migrate-gateway-attachment.py upgrade.tfplan --apply  # does it
    tofu plan                                                     # nothing destroyed or created

Run it in the directory of the configuration, with the environment of its plan (TF_DATA_DIR,
workspace), or pass --chdir. --tool terraform for Terraform. Exit code 0 also when nothing is to do.
"""

import argparse
import json
import re
import subprocess
import sys

INTERFACE = "openstack_networking_router_interface_v2"
PORT = "openstack_networking_port_v2"
OLD = re.compile(rf'^(?P<module>.*)\.{INTERFACE}\.this\["(?P<router>[^"]+)"\]$')
NEW = re.compile(rf'^(?P<module>.*)\.{INTERFACE}\.gateway\["(?P<subnet>[^"]+)"\]$')


def tool_cmd(args, *rest):
    cmd = [args.tool]
    if args.chdir:
        cmd.append(f"-chdir={args.chdir}")
    return cmd + list(rest)


def moves(plan):
    """The (interface from, interface to, port) of each gateway attachment to migrate."""
    destroyed, created = {}, {}
    for change in plan.get("resource_changes", []):
        actions = change["change"]["actions"]
        old, new = OLD.match(change["address"]), NEW.match(change["address"])
        if old and "delete" in actions and "create" not in actions:
            router_id = (change["change"].get("before") or {}).get("router_id")
            destroyed[(old["module"], router_id)] = (change["address"], old["router"])
        elif new and actions == ["create"]:
            router_id = (change["change"].get("after") or {}).get("router_id")
            if router_id:  # unknown at plan time: a new router, nothing to move
                created[(new["module"], router_id)] = change["address"]
    found = []
    for key, target in sorted(created.items()):
        if key not in destroyed:
            continue
        source, router = destroyed[key]
        found.append((source, target, f'{key[0]}.{PORT}.router["{router}"]'))
    return found


def main():
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("plan", help="a plan saved with plan -out, made with this version of the module")
    parser.add_argument("--apply", action="store_true", help="change the state (default: print only)")
    parser.add_argument("--tool", default="tofu", help="tofu (default) or terraform")
    parser.add_argument("--chdir", help="the directory of the configuration")
    args = parser.parse_args()

    shown = subprocess.run(tool_cmd(args, "show", "-json", args.plan), capture_output=True, text=True)
    if shown.returncode != 0:
        sys.exit(f"show -json {args.plan} failed:\n{shown.stderr}")
    found = moves(json.loads(shown.stdout))
    if not found:
        print("nothing to migrate")
        return 0
    for source, target, port in found:
        print(f"state mv {source} {target}")
        print(f"state rm {port}")
        if args.apply:
            for cmd in (tool_cmd(args, "state", "mv", source, target), tool_cmd(args, "state", "rm", port)):
                done = subprocess.run(cmd, capture_output=True, text=True)
                if done.returncode != 0:
                    sys.exit(f"{' '.join(cmd[1:])} failed:\n{done.stderr}")
    if args.apply:
        print(f"migrated {len(found)} gateway attachment(s): plan again before applying")
    else:
        print("nothing changed: run again with --apply")
    return 0


if __name__ == "__main__":
    sys.exit(main())
