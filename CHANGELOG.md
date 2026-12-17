# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html). Before `v1.0.0`, minor versions may contain breaking changes; each one comes with migration notes.

## [Unreleased]

## [0.1.9] - 2026-12-17

Replaces `v0.1.7` and `v0.1.8` (yanked). **From `v0.1.6` or earlier, the migration of `v0.1.7` applies**: run `scripts/migrate-gateway-attachment.py` on a saved plan before the first apply. Checked before its tag against openstack-landing-zone (its 17 configurations, on OpenTofu 1.9.0 and latest, Terraform 1.9.0 and latest).

### Fixed

- **Configurations that call the module on Terraform**: the plan-time tests failed when the cloud-init data of an instance is built from other resources (`Check block assertion known after apply`). The ignored change of cloud-init data, image or boot device is now shown by the plan itself: the record `terraform_data.config` of the instance is updated in place, the instance is not replaced. The `check` of v0.1.7 is removed: it cannot be evaluated while its inputs are unknown.
- **Adopted subnets and security groups given by an ID created in the same apply** no longer fail the plan on Terraform (`Invalid for_each argument`): the lookups are keyed on whether a name is given, never on whether an ID is known. Each adopted subnet now needs exactly one of `id` or `name`, like networks and security groups.

### Added

- Tests of the module as its users call it: `tests/fixtures/consumer` calls the module as a child module with inputs known only after apply (cloud-init built from another resource, a network and a subnet adopted by IDs created in the same apply), planned, applied and destroyed with a mocked provider, on every tool of the CI.

## [0.1.8] - 2026-12-17 [YANKED]

Yanked: the plan-time tests of a configuration that calls this version fail on Terraform when the cloud-init data of an instance is built from other resources. Use v0.1.9.

Replaces `v0.1.7`, tagged but not released: its server group `check` failed the mocked tests of the configurations that call the module. **From `v0.1.6` or earlier, the migration of `v0.1.7` applies**: run `scripts/migrate-gateway-attachment.py` on a saved plan before the first apply.

### Fixed

- The `check` of the server groups (v0.1.7) failed the mocked tests of a configuration that calls the module: a mocked provider returns no policy for the group, and the check compared it with the model. A group whose policy is not read back is no longer compared. Found by the tests of openstack-landing-zone.
- The member addresses of a load balancer no longer fail with `Invalid index` while a destroy evaluates them after their instances are gone; a second destroy was needed (issue 8).

## [0.1.7] - 2026-12-17 [YANKED]

Yanked: its server group `check` failed the mocked tests of the configurations that call the module, and the issue of v0.1.8 applies too. Use v0.1.9.

**Configurations deployed with an earlier version: run `scripts/migrate-gateway-attachment.py` on a saved plan before the first apply** (see the migration note under *Fixed*). Without it, the apply does not converge on a router that has routes.

### Added

- A `check` warns at every plan when a subnet has several routers and none sets `default_gateway`: the first router in key order then holds the gateway address, and a router added later with a key that sorts first would take it, moving the default route of every instance. Set `default_gateway = true` on the router that must keep it. This will be an error in `v0.2.0`.
- `scripts/migrate-gateway-attachment.py`: the state migration of the gateway attachment (see *Fixed*), with unit tests run by the CI.
- Integration stage `07-changes`: a deployed tenant upgraded from `v0.1.6`, then changed step by step (gateway address moved between routers, router with an interface replaced, server group renamed, ignored changes warned about).

### Fixed

- Moving the gateway address of a subnet to another router (`default_gateway`, a router added before the one that held it, a change of egress) no longer fails with `IpAddressAlreadyAllocated`: the router that holds the gateway address is attached by subnet, one interface per subnet, so Neutron frees the address before the other router takes it, and every other router keeps its own port (issue 1). **Migration:** the router that holds the gateway address of a subnet moves from a port and an interface (`port_v2.router["<router>"]`, `router_interface_v2.this["<router>"]`) to an interface by subnet (`router_interface_v2.gateway["<subnet>"]`). Applied as is, the plan destroys the old attachment while it creates the new one: Neutron refuses the second attachment of the router to the subnet, and refuses to detach an interface that a route of the router goes through (the apply then waits until its timeout, and fails again on the next one). Before the first apply with this version, run [`scripts/migrate-gateway-attachment.py`](scripts/migrate-gateway-attachment.py) on a saved plan of each configuration: it moves the existing interface to its new address and forgets the old port (`state mv`, `state rm`), and the next plan changes nothing on the cloud for these routers. Tested on integration stage `07-changes` and on an upgrade of [openstack-landing-zone](https://github.com/CyprisTech/openstack-landing-zone) from its `v0.6.0` (ten stacks, no destruction, no request lost under load). Taking over a router attached by subnet is now a single `import` at `router_interface_v2.gateway["<subnet>"]` ([takeover](docs/takeover.md)).
- A change of the cloud-init data, the image or the boot device of an existing instance, which the module ignores on purpose, is no longer silent: a `check` warns at every plan, with the `-replace` command, until the instance is replaced (issue 3). Existing instances record the hash at their first apply with this version.
- Server groups: a group renamed with a `moved` block keeps its name instead of being replaced with every instance in it, and a change of policy or `max_server_per_host`, which Nova cannot apply to an existing group, is no longer applied by replacing the group: a `check` warns at every plan, and the docs give the way out (issue 4).
- Replacing a router now also replaces the ports it holds on other networks (`interfaces`). Neutron deletes them with the router; the interfaces pointed to a port that no longer existed (404) and a second apply was needed (issue 2).
- The lookups of the adopted objects (`existing` networks, subnets, security groups, DNS zones) no longer fail while Terraform 1.9.0 destroys the resources of a test: it evaluates their data sources as empty objects, and indexing into them gave `Invalid index ... is object with no attributes`. The lookups use `try`; in a plan or an apply the data source instances always exist, and a lookup that fails still fails in the data source. Seen in the tests of a consumer that applies the module (issue 7).

## [0.1.6] - 2026-11-18

No change for existing configurations.

### Added

- Guide [taking over existing objects](docs/takeover.md): adoption versus takeover, the `import` address of every object, what changes in place and what is replaced. An instance is replaced on takeover: the provider does not record the port of an imported instance.
- Integration stage `06-takeover`: objects created as with the CLI, then taken over by the module with `import` blocks; the rules of a group from a list generated from the API, with `for_each`.
- Takeover guide: a section *At scale* (one stack per project, inventory generated from the API, `import` with `for_each`).
- Router routes may name their next hop by router: `next_hop_router`, the key of another router of the same network on the same internal subnet, whose address allocated by Neutron becomes the next hop. With it, the routes to the other routers of a subnet can live on its default gateway instead of host routes, which Octavia load balancers copy once and never read again ([tenant model](docs/tenant-model.md#networks)).

### Changed

- `cloud-baseline`, planned for `v0.2.0`, moved to its own repository, `terraform-openstack-cloud-baseline`, with its own versions; README, architecture and tenant model updated.

## [0.1.5] - 2026-11-09

No change for existing configurations.

### Added

- OpenSSF Best Practices badge (passing).
- `CODEOWNERS`: the maintainers team reviews every change; ADRs name the maintainers as deciders.
- CodeQL workflow: static analysis of the GitHub Actions workflows and the Python scripts (HCL is not supported by CodeQL).
- README badges: tested OpenStack release, OpenSSF Scorecard, latest release, Terraform and OpenTofu registries; OpenSSF Scorecard workflow (weekly and on every push to `main`).

### Fixed

- `network`: the port of a router interface is replaced with its router. Neutron deletes the port with the router, and the next apply failed with `PortNotFound`.

## [0.1.4] - 2026-11-03

### Added

- Routers can join other networks through **interfaces** (`interfaces`, for example a private network shared with the project by RBAC) and carry **static routes** (`routes`, Neutron extra routes). The `networks` output lists each router's interfaces by label (`port_id`, `ip`).
- A router can be created **without a gateway**: `external_network` (composite) and `external_network_id` (network module) are now optional.

No change for existing configurations.

### Documentation

- Pitfalls: several floating IPs on one port were verified on OVN only; one floating IP per address is the simpler design.
- Testing: router interfaces and routes, as used by openstack-multitenant-reference on a private cloud.

## [0.1.3] - 2026-10-28

Documentation release: the README shown by the registries now matches the delivered state. No change to the modules' interface or behaviour.

### Added

- ADR-0002, the output contract of the composite (fulfils ADR-0001 D11), and ADR-0003, several floating IPs on one port (the `v0.1.2` decision).
- Documentation: real-cloud pitfalls (MTU, resolvers, source NAT, reply routing, PROXY protocol, quotas, images, DNS), project lifecycle (versions, release gates, support), diagram of references by key, documentation index in the README; fuller example READMEs and a diagram for `public-edge`.
- CI: documentation links and anchors checked (job `documentation links`).

### Changed

- README: features delivered in `v0.1.x` and planned for `v0.2.0` (`cloud-baseline`) listed apart; usage from the OpenTofu and Terraform registries; what the module demonstrates, with proofs; roadmap and test status of the public cloud.
- Example `public-edge`: the two proxies are placed on different hosts (`anti-affinity` server group).

## [0.1.2] - 2026-10-27

Adds floating IPs from several external networks on one port, used to expose instances on several network planes (for example public services and monitoring). Backward compatible: no change for existing configurations or states.

### Added

- Extra floating IPs on a port, one per external network: `extra_floating_ips`, keyed by a free label, with the same attributes as `floating_ip` (composite and `modules/instance`). `floating_ip` and its resources, state addresses and DNS record keys are unchanged; extra floating IPs use new resources keyed `<port>/<label>`. Port outputs gain `floating_ips` (label => address).
- `instances` output: the port `id`.
- Integration stage `05-extra-floating-ips`, passed on the private cloud with OpenTofu and Terraform.

## [0.1.1] - 2026-10-26

First published release. Fixes the minimum versions declared by `v0.1.0`.

### Fixed

- Minimum versions: OpenTofu and Terraform `>= 1.9`, not `>= 1.6`. The building blocks use a variable validation that refers to another variable, which both tools support from 1.9; `v0.1.0` declared 1.6 and failed to validate on 1.6 to 1.8.
- `modules/loadbalancer`: a listener without health monitor failed validation on versions that evaluate both sides of `||` (OpenTofu 1.9, Terraform 1.9).
- `modules/instance` README reference: regenerated (root volume resource, `boot.az`).
- CI: mocked tests also run on the lowest supported versions.

## [0.1.0] - 2026-10-26

First release: the tenant layers (building blocks, composite, output contract), tested with mocked providers on OpenTofu and Terraform and on a private OpenStack 2025.1 cloud.

### Added

- Example `three-tier-ha`: web, application and data tiers isolated by security groups, bastion, Octavia with PROXY protocol, anti-affinity server groups, data volumes, an inventory output for the configuration layer, and a README explaining the decisions and their trade-offs.
- Server groups in the composite (`server_groups`, `instances.*.server_group`): anti-affinity, affinity, soft variants, `max_server_per_host`.
- Integration tests on a real OpenStack cloud (`tests/integration/`), with a summary per run.
- Routers: `default_gateway`; when no router of a subnet sets an address, the first router in key order takes the subnet's gateway address.
- Composite validation of subnet and VIP references.
- Documentation: implementation map and known limitations in the architecture guide; README usage rewritten for the implemented interface.
- Tenant composite (root module): resolves keys to IDs for adopted and created objects, calls the building blocks, creates rules between local security groups, wires load balancer members to instance ports, and exposes the provider-neutral output contract (`instances`, `networks`, `security_groups`, `load_balancers`, `dns_zones`). Mocked test of a single plan on a complete tenant.
- CI validates every example on both tools; TFLint runs recursively, warnings included.
- Building blocks `modules/loadbalancer` (Octavia load balancer, listeners, pools, members keyed by name, health monitors, floating IP and DNS records on the VIP) and `modules/dns` (zones, optionally created for a project, and record sets in local, owned or shared zones), with mocked tests.
- Module `modules/cloudinit`: cloud-config rendering (hostname, users, packages, files, commands); data disks handled by idempotent systemd units that wait for the device, format only when empty, refuse partitioned devices and mount by label at every boot; bind mounts; tests.
- Building block `modules/instance`: ports keyed by name (security groups, allowed address pairs, optional port security), boot from image, new volume or existing volume, created or attached data volumes, floating IPs, DNS records on fixed and floating addresses; fixed lifecycle rules; mocked tests.
- Building blocks `modules/network` (network, subnets, routers attached through dedicated ports, host routes and advertised routes) and `modules/security-group` (rules keyed by name, `self` references), with mocked tests on OpenTofu and Terraform.
- Specification of the `v0.1.0` interface: the composite's `tenant` variable with validation rules, a hand-written tenant model reference (`docs/tenant-model.md`) and six examples (`examples/`).
- Repository skeleton: Apache-2.0 license, `.gitignore` blocking state, plan and `tfvars` files, EditorConfig, TFLint and pre-commit configuration (gitleaks, fmt, tflint, terraform-docs).
- CI on GitHub Actions: `fmt`, `init` and `validate` on OpenTofu and Terraform (lowest supported and latest), TFLint, gitleaks over the full history, Trivy configuration scan, README reference check. Actions pinned by commit SHA; Dependabot updates.
- Documentation rules for code (descriptions on every variable and output, enforced by TFLint; comments explain why).
- Documentation: README, architecture guide, operations guide, ADR-0001 (module design), contribution guide, Code of Conduct, security policy, support page, issue and pull request templates.

### Changed

- Instances booting from a new volume: the root volume is created by the module with an explicit Cinder availability zone (`boot.az`), instead of by Nova, which may not pass its zone to Cinder. Found by integration tests.
- Empty `availability_zone_hints` are sent as null; the provider read them back as unknown and recreated networks and routers on every plan. Found by integration tests.
- The composite no longer creates its project (`project`, `role_assignments` removed): Nova creates instances only in the project of the token. Project creation belongs to `cloud-baseline`.
- Adopted DNS zones always give their `name` (it builds record names); `id` is optional.
- `floating_ip.pool` is a key of `existing.networks`, like every other reference.
- Load balancers take an Octavia `flavor_id` instead of a `topology`: Octavia defines the topology in flavors, not on the load balancer.

### Removed

- `management_port` and `instances.*.management_port` / `management_egress`: a site convention rather than a general feature. A second port is declared in `ports`; see `examples/adopt-existing` for adding the same port to every instance.
- The pre-redesign code; it remains available in the history.

[Unreleased]: https://github.com/CyprisTech/terraform-openstack-tenant/compare/v0.1.9...HEAD
[0.1.9]: https://github.com/CyprisTech/terraform-openstack-tenant/compare/v0.1.8...v0.1.9
[0.1.8]: https://github.com/CyprisTech/terraform-openstack-tenant/compare/v0.1.7...v0.1.8
[0.1.7]: https://github.com/CyprisTech/terraform-openstack-tenant/compare/v0.1.6...v0.1.7
[0.1.6]: https://github.com/CyprisTech/terraform-openstack-tenant/compare/v0.1.5...v0.1.6
[0.1.5]: https://github.com/CyprisTech/terraform-openstack-tenant/compare/v0.1.4...v0.1.5
[0.1.4]: https://github.com/CyprisTech/terraform-openstack-tenant/compare/v0.1.3...v0.1.4
[0.1.3]: https://github.com/CyprisTech/terraform-openstack-tenant/compare/v0.1.2...v0.1.3
[0.1.2]: https://github.com/CyprisTech/terraform-openstack-tenant/compare/v0.1.1...v0.1.2
[0.1.1]: https://github.com/CyprisTech/terraform-openstack-tenant/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/CyprisTech/terraform-openstack-tenant/releases/tag/v0.1.0
