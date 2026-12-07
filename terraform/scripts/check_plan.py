#!/usr/bin/env python3
"""Safety gate for a saved Terraform plan, used by the Jenkins pipeline.

Usage:
    terraform show -json tfplan | python3 scripts/check_plan.py \
        --allowed-types aws_instance \
        --protected-ids i-0916ecf82fe9db042 \
        --max-creates 1 \
        --summary-file .tfplan-summary.txt \
        --status-file .tfplan-status \
        --create-names-file .tfplan-create-names

The plan is REJECTED (exit code 1) when it:
  * deletes, replaces or forgets any resource,
  * creates or updates a managed resource type that is not allowed,
  * creates more resources than --max-creates,
  * touches, or has in its state, any protected EC2 instance ID
    (that would mean the wrong state/backend is in use).

Outputs:
  summary file      : one human-readable line per change (shown at approval)
  status file       : "changes" or "no-changes"
  create-names file : Name tags of aws_instance resources to be created
                      (Jenkins checks AWS for existing instances with them)

Standard library only, so it runs on any agent with python3.
"""

import argparse
import json
import sys

ALLOWED_ACTIONS = {("no-op",), ("read",), ("create",), ("update",)}
NO_CHANGE_ACTIONS = {("no-op",), ("read",)}
SYMBOLS = {("create",): "+ create", ("update",): "~ update"}


def iter_state_resources(module):
    """Yield every resource in a state module, including child modules."""
    if not module:
        return
    for resource in module.get("resources", []) or []:
        yield resource
    for child in module.get("child_modules", []) or []:
        yield from iter_state_resources(child)


def name_tag(values):
    if not isinstance(values, dict):
        return None
    for key in ("tags", "tags_all"):
        tags = values.get(key)
        if isinstance(tags, dict) and tags.get("Name"):
            return tags["Name"]
    return None


def check(plan, allowed_types, protected_ids, max_creates):
    violations = []
    summary = []
    create_names = []
    creates = 0
    has_changes = False

    if plan.get("errored"):
        violations.append("The plan reports errored=true.")

    # 1. The current state must not contain a protected instance.
    prior = (plan.get("prior_state") or {}).get("values") or {}
    for resource in iter_state_resources(prior.get("root_module")):
        rid = (resource.get("values") or {}).get("id")
        if rid in protected_ids:
            violations.append(
                f"State contains protected instance {rid} ({resource.get('address')}). "
                "Wrong backend/state in use - did someone run init -migrate-state?"
            )

    # 2. Every planned resource change.
    for rc in plan.get("resource_changes", []) or []:
        address = rc.get("address", "?")
        change = rc.get("change") or {}
        actions = tuple(change.get("actions") or [])
        before = change.get("before") if isinstance(change.get("before"), dict) else {}
        after = change.get("after") if isinstance(change.get("after"), dict) else {}

        if before.get("id") in protected_ids or after.get("id") in protected_ids:
            violations.append(f"{address} refers to protected instance {before.get('id') or after.get('id')}.")

        if rc.get("mode") == "data" or actions in NO_CHANGE_ACTIONS:
            continue

        has_changes = True

        if actions not in ALLOWED_ACTIONS:
            violations.append(
                f"{address}: action {list(actions)} is not allowed "
                "(destroy, replace and forget are rejected)."
            )
            summary.append(f"! {'/'.join(actions)}  {address}")
            continue

        if rc.get("type") not in allowed_types:
            violations.append(f"{address}: resource type {rc.get('type')} is not in the allowed list {sorted(allowed_types)}.")

        label = address
        if actions == ("create",):
            creates += 1
            name = name_tag(after)
            if rc.get("type") == "aws_instance":
                if not name:
                    violations.append(f"{address}: an instance to be created must have a Name tag.")
                else:
                    create_names.append(name)
            if name:
                label = f"{address} (Name={name})"

        summary.append(f"{SYMBOLS[actions]}  {label}")

    if creates > max_creates:
        violations.append(f"The plan creates {creates} resources; at most {max_creates} expected.")

    # 3. Output-only changes still need an apply to be recorded.
    for name, oc in (plan.get("output_changes") or {}).items():
        if tuple(oc.get("actions") or []) not in NO_CHANGE_ACTIONS:
            has_changes = True
            summary.append(f"  output  {name} ({'/'.join(oc.get('actions') or [])})")

    # 4. Drift is informational only.
    for drift in plan.get("resource_drift", []) or []:
        summary.append(f"  drift   {drift.get('address')} changed outside Terraform")

    return violations, summary, create_names, has_changes


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--allowed-types", default="aws_instance", help="Comma-separated managed resource types that may be created/updated")
    parser.add_argument("--protected-ids", default="", help="Comma- or space-separated resource IDs that must never appear")
    parser.add_argument("--max-creates", type=int, default=1)
    parser.add_argument("--summary-file", required=True)
    parser.add_argument("--status-file", required=True)
    parser.add_argument("--create-names-file", required=True)
    args = parser.parse_args()

    allowed_types = {t.strip() for t in args.allowed_types.split(",") if t.strip()}
    protected_ids = {p for p in args.protected_ids.replace(",", " ").split() if p}

    try:
        plan = json.load(sys.stdin)
    except json.JSONDecodeError as exc:
        print(f"PLAN GUARD: could not parse plan JSON: {exc}", file=sys.stderr)
        return 1

    violations, summary, create_names, has_changes = check(
        plan, allowed_types, protected_ids, args.max_creates
    )

    if not summary:
        summary = ["(no infrastructure changes)"]

    with open(args.summary_file, "w", encoding="utf-8") as fh:
        fh.write("\n".join(summary) + "\n")
    with open(args.status_file, "w", encoding="utf-8") as fh:
        fh.write("changes\n" if has_changes else "no-changes\n")
    with open(args.create_names_file, "w", encoding="utf-8") as fh:
        fh.write("".join(f"{n}\n" for n in create_names))

    print("Planned infrastructure changes:")
    for line in summary:
        print(f"  {line}")

    if violations:
        print("\nPLAN GUARD: plan REJECTED:", file=sys.stderr)
        for v in violations:
            print(f"  - {v}", file=sys.stderr)
        return 1

    print("\nPLAN GUARD: plan accepted (" + ("changes" if has_changes else "no changes") + ").")
    return 0


if __name__ == "__main__":
    sys.exit(main())
