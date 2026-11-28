# module-contract Specification

## Purpose
Supported tool and provider versions, input and output contract, what lands in state and the unit, integration and CI test contract of the module.

## Requirements

### Requirement: Supported tool and provider versions
The module SHALL declare `required_version = ">= 1.11.0"` and the provider `scaleway/scaleway` with constraint `~> 2.93` in `versions.tf`. Both OpenTofu and Terraform SHALL accept the module at that floor; no OpenTofu-only construct is used.

#### Scenario: Older OpenTofu or Terraform
- **WHEN** the module is initialised with OpenTofu or Terraform older than 1.11.0
- **THEN** initialisation fails on the `required_version` constraint

#### Scenario: Provider constraint
- **WHEN** the module is initialised
- **THEN** the `scaleway/scaleway` provider is selected within `~> 2.93`

#### Scenario: Terraform consumer
- **WHEN** the module and each example under `examples/` are initialised with `terraform init -backend=false` and checked with `terraform validate`
- **THEN** validation succeeds, exactly as with OpenTofu

### Requirement: No provider or backend configuration
The module SHALL NOT contain a `provider` or `backend` block, nor `local-exec` or any CLI call; the caller configures the Scaleway provider. Only the examples and the integration fixture declare a provider, each in its own `providers.tf`.

#### Scenario: Caller owns the provider
- **WHEN** a caller uses the module
- **THEN** the provider configuration comes from the caller and the module only declares `required_providers`

### Requirement: Required and optional inputs
The module SHALL expose 16 inputs, of which only `name` is required; every other input has a default. No input is typed `any`, every input has a `description`, and `version` is not used as an input name.

#### Scenario: Only name set with a private network
- **WHEN** the caller sets `name` and one `private_networks` entry
- **THEN** a private `LB-S` Load Balancer is planned

#### Scenario: Missing name
- **WHEN** the caller omits `name`
- **THEN** the configuration is rejected because the variable has no value

### Requirement: Input defaults and types
`project_id`, `zone` and `description` SHALL default to `null`, `type` to `LB-S`, `ssl_compatibility_level` to `modern`, `public_endpoint`, `public_ipv6` and `allow_public_access` to `false`, `tags` and `ip_ids` to `[]`, and `private_networks`, `backends`, `certificates`, `frontends` and `routes` to `{}`. Maps of resources are `map(object(...))` keyed by a caller-chosen key.

#### Scenario: Secure defaults
- **WHEN** the caller sets only `name` and a private network
- **THEN** `public_endpoint` is `false`, the type is `LB-S`, the SSL compatibility level is `modern` and no public IP is planned

#### Scenario: Wrong type
- **WHEN** the caller passes a map to `tags`
- **THEN** the configuration is rejected with a type error

### Requirement: Outputs
The module SHALL expose outputs `lb_id`, `lb_name`, `zone`, `region`, `project_id`, `public_endpoint`, `private_endpoint`, `connection_host`, `backend_ids`, `frontend_ids`, `certificate_ids`, `acl_ids`, `route_ids` and `certificates`, each with a `description`. `public_endpoint` is `null` for a private Load Balancer.

#### Scenario: Private Load Balancer
- **WHEN** the module is applied with `public_endpoint = false`
- **THEN** `public_endpoint` and `connection_host` are `null` and `private_endpoint` lists the private addresses

#### Scenario: Public Load Balancer
- **WHEN** the module is applied with `public_endpoint = true`
- **THEN** `public_endpoint.ipv4` is the flexible IPv4 and `connection_host` equals it

#### Scenario: Maps of created objects
- **WHEN** the caller defines backends, frontends, certificates and routes
- **THEN** the id outputs are maps with the caller's keys, and ACL ids are keyed `<frontend key>/<acl key>`

### Requirement: What lands in state
The module SHALL NOT take or store any secret: no sensitive input exists, certificates are Let's Encrypt only (private key held by Scaleway) and no output is sensitive. State holds ids, IP addresses, certificate fingerprints and validity dates, and ACL, route and health-check configuration.

#### Scenario: No secret-bearing input
- **WHEN** the module's variables are inspected
- **THEN** none is `sensitive`, and no custom certificate chain can be supplied

#### Scenario: Integration secret control
- **WHEN** the integration run searches a random sentinel in the plan, state and logs
- **THEN** the positive control finds it and the real artifacts do not contain it

### Requirement: No perpetual diff
After an apply, a second `plan` SHALL be empty (exit code 0 with `-detailed-exitcode`). The module SHALL send identifiers in the form the provider reads back: zonal ids for the Load Balancer sub-resources, regional `<region>/<uuid>` for Private Networks and IPAM IPs.

#### Scenario: Bare Private Network UUID
- **WHEN** `private_networks = { net = { pn_id = "<uuid>" } }` is applied
- **THEN** the second plan is empty and the attachment is not replaced

### Requirement: Unit, integration and CI contract
`tests/main.tftest.hcl` SHALL use a mock provider and hold a rejected-input run per validation and precondition, a run per `check` (`command = plan` where possible) and output assertions. `tests/integration/run.sh` SHALL support `MODE=owner|least` (`least` prints `SKIPPED` without its keys), always destroy on exit, and list leftovers without deleting.

#### Scenario: Unit suite
- **WHEN** `tofu test` runs
- **THEN** every validation, precondition and check has a run and the suite needs no account

#### Scenario: Least privilege keys absent
- **WHEN** `MODE=least` runs without `SCW_ACCESS_KEY_LEAST`
- **THEN** it prints `SKIPPED` and exits 0

### Requirement: Fixture DNS scope
A fixture that writes DNS SHALL abort before apply unless every `scaleway_domain_record` change of the saved plan is a pure create or delete with `dns_zone = "leminnov.net"` and a name under `tfmod-it` containing the run suffix; the same guard SHALL run before applying `examples/complete`. A record surviving a failed destroy SHALL be reported loudly.

#### Scenario: Foreign DNS change
- **WHEN** the saved plan contains an update of a record outside `tfmod-it`
- **THEN** `run.sh` aborts before apply

#### Scenario: Exact IP count
- **WHEN** the public run is applied
- **THEN** the server reports exactly `length(ip_ids)` public IPs, and the private-only scenario reports zero

### Requirement: CI validation
CI SHALL run `tofu test` on every pull request and push to `main` in the `validate-opentofu` job of the GitHub workflows, required by the release, and SHALL also run `validate-examples` (`tofu init -backend=false` and `tofu validate` in every `examples/*` directory) and `security-trivy` (`trivy config` and `trivy fs`, `.trivyignore.yaml` for justified exceptions, version equal to the `mise.toml` pin); the release workflow lists them in `needs:`.

#### Scenario: Release with a failing scan
- **WHEN** `security-trivy` fails in the tag workflow
- **THEN** the release job does not run

#### Scenario: Release with a failing unit test
- **WHEN** `tofu test` fails in the tag workflow
- **THEN** the release job does not run

### Requirement: Integration entry points
`run.sh` SHALL have modes `owner` (`SCW_ACCESS_KEY`, `SCW_SECRET_KEY`), `complete` (`examples/complete` with the owner keys; `mise run test-examples`) and `least` (`SCW_ACCESS_KEY_LEAST`, `SCW_SECRET_KEY_LEAST`). `mise run test-integration` SHALL run it, and the `integration` workflow SHALL run it (never on pull requests) when the `scaleway-sandbox` secrets are set, one run at a time. `SECURITY.md` lists the permission sets of the least-privilege run.

#### Scenario: CI secrets absent
- **WHEN** `SCW_ACCESS_KEY`, `SCW_SECRET_KEY` or `SCW_DEFAULT_PROJECT_ID` is not set
- **THEN** the `integration` workflow prints `SKIPPED` and runs no test
