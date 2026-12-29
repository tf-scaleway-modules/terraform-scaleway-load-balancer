# Testing

Two suites: unit tests that never contact Scaleway, and an integration fixture that applies the module to a real account. Run the cheap checks first.

## Format, lint, validate, scan

```sh
tofu fmt -check -recursive
tflint --init && tflint --recursive
tofu init -backend=false && tofu validate
for d in examples/*/ tests/integration/; do (cd "$d" && tofu init -backend=false && tofu validate); done
mise run scan     # trivy config and trivy fs, as the Trivy CI job
```

`pre-commit run -a` runs the formatting and lint hooks and regenerates the terraform-docs block of the README.

## Unit tests

```sh
mise run test     # tofu test
```

`tests/main.tftest.hcl` uses `mock_provider "scaleway"`, so it needs no account, no key and no network beyond `tofu init`. It covers:

- the defaults and the arguments sent to the Load Balancer and its sub-resources (private-only shape, public IPv4 and dual stack, supplied `ip_ids`, regional Private Network ids, health-check types, certificates, redirect ACL, routes);
- one rejected-input run per validation block and per precondition, each valid except for the rule under test;
- one run per `check` in `checks.tf` (`expect_failures = [check.<name>]`) and a clean configuration that raises none;
- the outputs of a private and a public Load Balancer (`command = apply` on the mock provider).

CI runs the suite in the `validate-opentofu` job (GitHub Actions).

## Integration tests

`tests/integration/` applies the module to a real Scaleway account (region `fr-par`, zone `fr-par-1`). It is run by `mise run test-integration` and by the `integration` GitHub workflow, never by the unit suite. `tests/integration/run.sh` has two modes:

| Mode | Keys | What it proves |
|------|------|----------------|
| `owner` | `SCW_ACCESS_KEY`, `SCW_SECRET_KEY` | Three `LB-S`: `public` (supplied flexible IP, Private Network, Let's Encrypt certificate for `lb-<suffix>.lb.tfmod-it.leminnov.net`, HTTP frontend redirecting to HTTPS, HTTPS frontend, route), `private` (Private Network only) and `created` (module-created IPv4 + IPv6, deny + invert allow-list ACL); the server reports type, status, SSL level, exactly `len(ip_ids)` = 1 public IP on `public`, 0 on `private` and 2 on `created`, the attachments, a failing backend health check, the certificate `ready` and the redirect ACL; `curl` gets the 301 on HTTP and a 503 with a verified certificate on HTTPS; the account secret key is in no plan artifact, state or log (positive control first); the DNS guard accepts only the fixture record; the second plan is empty; destroy; no resource of the run is left |
| `complete` | owner keys | `examples/complete` applied from a copy (`mise run test-examples`): DNS guard, one `LB-S` with a supplied IP, DNS record, Let's Encrypt certificate, redirect, HTTPS, host route and Private Network; server assertions, the same `curl` checks, the secret check, the refresh step and an empty second plan, guarded destroy and the leftover listing |
| `least` | `SCW_ACCESS_KEY_LEAST`, `SCW_SECRET_KEY_LEAST`; prints `SKIPPED` when unset | The same flow with the least-privilege keys listed in `SECURITY.md` |

Every name carries the prefix `tfmod-lb-it-<suffix>` (the GitHub run ID or the epoch, then the mode) and the tag `purpose=module-test`. The run destroys what it created on exit, also on failure or interruption (`EXIT`, `INT`, `TERM`). The leftover check only lists resources by prefix (Load Balancer, IP, Private Network, DNS record) and never deletes; if a destroy fails, `run.sh` prints the listing and the path of the kept state.

The backend target is the Load Balancer's own flexible IP on a port nobody listens on (the API only accepts Scaleway-owned server IPs, so an RFC 5737 address is refused): it keeps the run cheap and fast and makes the health check fail on purpose, so the Load Balancer answers 503 while the redirect, the certificate and the TLS handshake are still fully asserted.

### Second plan and refresh

The Load Balancer reads its private addresses from IPAM, and `scaleway_lb_ip.lb_id` is filled after the attach, so the first refresh after the apply reports them as drift. `run.sh` runs one `plan -refresh-only` + apply, asserts that the drift is limited to those read-backs (`private_ips`, `lb_id`, and an empty list read back instead of null), and then requires `plan -detailed-exitcode` to exit 0. `MODE=complete` runs the same step (the module still refreshes `private_ips`), and its output re-exports no private endpoint.

### DNS guard

Before every apply and destroy of the fixture, `tests/integration/dns_guard.py` parses `tofu show -json` of the saved plan and aborts unless every `scaleway_domain_record` change is a pure create or delete in `leminnov.net` under `tfmod-it` with this run's suffix. `MODE=complete` (`mise run test-examples`) runs the same guard before applying and destroying `examples/complete`; to apply the example by hand, run `dns_guard.py <plan.json> <suffix>` on its saved plan first. A record that survives a failed destroy is reported as `DANGLING DNS RECORD` with the instruction to delete it by hand.

### DNS and Let's Encrypt

The fixture creates one `A` record `lb-<suffix>.lb.tfmod-it` in the `leminnov.net` zone before the certificate (Let's Encrypt must resolve the name to the Load Balancer) and destroys it with the run; nothing else in the zone is touched. The key therefore needs DNS write access to that zone. Let's Encrypt allows 50 certificates per registered domain per week, so the number of runs is bounded; each run uses a unique name.

### Plan files

`run.sh` unpacks the saved plan (a zip) and searches every member, plus the plan JSON, the plan output, the raw state, the state JSON and the state file, for the account secret key of the run, read from a 0600 file (positive control first, never in an argument list). The module itself has no secret, so the real key is the needle: it proves the credentials never reach the plan, the state or the logs. Treat any saved plan file as a secret, never persist or upload it.

### Cost and duration

An `LB-S` and a flexible IPv4 cost about EUR 0.02 per hour; the VPC, Private Network, DNS record and Let's Encrypt certificate are free. One `owner` run takes about 10 to 15 minutes (Load Balancer creation, certificate issuance, deletion) and costs well under EUR 0.10. Figures are estimates until the Phase C run records the real ones.

### Known limitations

- Custom (PEM) certificates are not supported, so they are not tested.
- The health-check-failing backend means no end-to-end 200 response is asserted; the API accepts only private or Scaleway-owned server IPs, so the dummy backend is the Load Balancer's own IP on a closed port.

### Running in CI

The workflow `.github/workflows/integration.yml` needs `SCW_ACCESS_KEY`, `SCW_SECRET_KEY` and `SCW_DEFAULT_PROJECT_ID` (and optionally `SCW_ACCESS_KEY_LEAST` and `SCW_SECRET_KEY_LEAST`) as **secrets of the GitHub environment `scaleway-sandbox`**, created by a maintainer. The environment is restricted to the `main` branch and `v*` tags (deployment branches and tags), so a pull request or any other ref never receives the keys, and only the integration job declares it: no other job (pre-commit, changelog check, release) can read them. The workflow never runs on pull requests. Without the secrets it shows the test job as skipped, with a `SKIPPED` warning. It runs on release tags, on pushes to `main` that change `*.tf` or `tests/**`, weekly (Monday 03:17 UTC) and on manual dispatch, one run at a time (`concurrency: scaleway-sandbox`), with `tofu` and `scw` downloaded and checksum-verified. One workflow run executes the `owner` mode, then `MODE=complete` (`examples/complete`), then `least`; the job timeout is 30 minutes.

### Running locally

Pass the keys for the command only, from your secret store or `mise.local.toml` (gitignored), never through a committed file:

```sh
SCW_DEFAULT_PROJECT_ID=<project id> SCW_ACCESS_KEY=<key> SCW_SECRET_KEY=<secret> mise run test-integration
```

`MODE=owner tests/integration/run.sh` runs one mode; `mise run test-examples` (`MODE=complete`) applies `examples/complete` with a unique suffix (names `tfmod-lb-it-<suffix>`) and destroys it.
