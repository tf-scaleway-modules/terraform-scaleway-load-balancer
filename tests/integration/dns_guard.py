"""DNS scope guard (P1) for the integration fixture and examples/complete.

Usage: python3 -I dns_guard.py <plan.json> <suffix>

Reads `tofu show -json <plan>` and exits 1 unless every scaleway_domain_record
change is a pure create or delete in the zone leminnov.net with a name under
`tfmod-it` that contains this run's suffix. Any other scaleway_domain_* resource
in the plan is refused as well.
"""

import json
import sys

ZONE = "leminnov.net"
PARENT = "tfmod-it"


def main() -> int:
    plan = json.load(open(sys.argv[1]))
    suffix = sys.argv[2].lower()
    if not suffix:
        print("dns guard: empty suffix", file=sys.stderr)
        return 1
    errors = []
    checked = 0
    for rc in plan.get("resource_changes", []):
        rtype = rc.get("type", "")
        if not rtype.startswith("scaleway_domain"):
            continue
        address = rc.get("address", rtype)
        change = rc["change"]
        actions = change["actions"]
        if actions == ["no-op"]:
            continue
        if rtype != "scaleway_domain_record":
            errors.append("%s: only scaleway_domain_record may change (%s)" % (address, actions))
            continue
        if actions not in (["create"], ["delete"]):
            errors.append("%s: must be a pure create or delete, got %s" % (address, actions))
            continue
        values = change["after"] if actions == ["create"] else change["before"]
        name = values.get("name") or ""
        if values.get("dns_zone") != ZONE:
            errors.append("%s: dns_zone is %r, must be %s" % (address, values.get("dns_zone"), ZONE))
        if not (name == PARENT or name.endswith("." + PARENT)) or suffix not in name.lower():
            errors.append("%s: name %r must be under %s and contain %r" % (address, name, PARENT, suffix))
        checked += 1
    if errors:
        for e in errors:
            print("dns guard: REFUSED: " + e, file=sys.stderr)
        return 1
    print("dns guard: %d record change(s), all in %s under %s with suffix %s" % (checked, ZONE, PARENT, suffix))
    return 0


sys.exit(main())
