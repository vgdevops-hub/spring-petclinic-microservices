#!/usr/bin/env python3
"""Refuses a Terraform plan that does anything other than what the current upgrade stage allows.
Usage: tf-plan-guard.py <plan.json> <stage>
Stages: nodrift | control_plane | addons | nodes | access_sync | rollback_addons
Produce the JSON with:  terraform show -json tfplan > plan.json
"""
import json
import sys

# stage -> {resource address prefix: (allowed actions, attributes allowed to change)}; require = resources that MUST change
RULES = {
    "nodrift":         {"allow": {}, "require": []},
    "control_plane":   {"allow": {"aws_eks_cluster.main": ({"update"}, {"version"})},                       "require": ["aws_eks_cluster.main"]},
    "addons":          {"allow": {"aws_eks_addon.this[": ({"update"}, {"addon_version"})},                   "require": []},
    "rollback_addons": {"allow": {"aws_eks_addon.this[": ({"update"}, {"addon_version"})},                   "require": []},
    "nodes":           {"allow": {"aws_eks_node_group.main": ({"update"}, {"version"})},                     "require": ["aws_eks_node_group.main"]},
    "access_sync":     {"allow": {"aws_eks_cluster.main": ({"update"}, {"vpc_config"})},                     "require": []},
}


def differs(before, after, unknown):
    """True if before and after really differ, treating values that are only known after apply as unchanged."""
    if unknown is True:
        return False
    if isinstance(unknown, dict) and isinstance(before, dict) and isinstance(after, dict):
        return any(differs(before.get(k), after.get(k), unknown.get(k, False)) for k in set(before) | set(after))
    if isinstance(unknown, list) and isinstance(before, list) and isinstance(after, list) and len(before) == len(after):
        return any(differs(b, a, u) for b, a, u in zip(before, after, unknown + [False] * (len(before) - len(unknown))))
    return before != after


def changed_attrs(change):
    before = change.get("before") or {}
    after = change.get("after") or {}
    unknown = change.get("after_unknown") or {}
    return sorted(k for k in set(before) | set(after) if differs(before.get(k), after.get(k), unknown.get(k, False)))


def main():
    if len(sys.argv) != 3 or sys.argv[2] not in RULES:
        print(__doc__)
        return 2
    plan = json.load(open(sys.argv[1]))
    stage = sys.argv[2]
    rules = RULES[stage]
    problems, seen = [], set()
    print(f"Plan guard, stage '{stage}':")
    for rc in plan.get("resource_changes", []):
        actions = rc["change"]["actions"]
        if actions in (["no-op"], ["read"]):
            continue
        addr = rc["address"]
        rule = next((v for k, v in rules["allow"].items() if addr == k or (k.endswith("[") and addr.startswith(k))), None)
        attrs = changed_attrs(rc["change"])
        print(f"  {','.join(actions):8} {addr}   changed: {', '.join(attrs) or '-'}")
        if rule is None:
            problems.append(f"{addr} is not allowed to change in stage '{stage}' ({','.join(actions)})")
            continue
        allowed_actions, allowed_attrs = rule
        seen.add(next(k for k in rules["allow"] if addr == k or (k.endswith("[") and addr.startswith(k))))
        if set(actions) != allowed_actions:
            problems.append(f"{addr}: action {','.join(actions)} is not allowed (expected {','.join(sorted(allowed_actions))})")
        extra = [a for a in attrs if a not in allowed_attrs]
        if extra:
            problems.append(f"{addr}: unexpected attribute change(s): {', '.join(extra)}")
    for need in rules["require"]:
        if need not in seen:
            problems.append(f"{need} must change in this stage but the plan does not touch it (is the version already applied?)")
    if problems:
        print("\nREFUSED - the plan is not the change that was approved:")
        for p in problems:
            print("  -", p)
        if stage != "access_sync" and any("vpc_config" in p for p in problems):
            print("  hint: the API allow-list drifted (your IP or the Jenkins IP changed). Run ACTION=SYNC_ACCESS first.")
        return 1
    print("OK - only the expected change.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
