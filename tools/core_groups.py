"""Partition Swift Testing discovery and verify one serial Core event stream."""

import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import re


DISCOVERY = "34311f932d0d6832c20a0f74eaa12c30450107e4733144318454e6efe4f866e2"
SUITES = {
    "deletion": {"OwnerPracticeDeletionV2ExecutionTests"},
    "retirement": {"VideoMotionStoreUnattributedRetirementTests"},
    "admission": {"PracticeSetupChannelTests", "PracticeHistoryAdmissionTests",
                  "VideoMotionStoreAdmissionTests"},
}
# Build 8 baselines: functions, parameterized cases, SHA-256 of sorted
# "<full function ID> <case count>\n" lines (zero for ordinary tests).
BASELINE = {
    "deletion": (18, 32, "0be20457db381911727c74f2fe7d75e810da27938e475a9b377c4fb8dad893df"),
    "retirement": (1, 4, "b85d064d3d52a93532ef9762634717392a97b2a06534adfb7f2faf96bba1aac8"),
    "admission": (65, 172, "19ee64caed03f34b33abd99048b1f27f1db2701cf46a745d8613a3159029cee3"),
    "remaining": (583, 699, "19b90570ec8684d3e7173df557dd64190d38027d3969770d0eaac7cd9df3ed1b"),
}


def require(condition, reason):
    if not condition:
        raise ValueError(reason)


def digest(lines):
    return hashlib.sha256("".join(line + "\n" for line in lines).encode()).hexdigest()


def select(group, path):
    names = path.read_text(encoding="utf-8").splitlines()
    require(len(names) == len(set(names)) == 667 and digest(sorted(names)) == DISCOVERY,
            "Expected the 667 unique Build 8 Core test IDs. Review discovery changes.")
    all_suites = {name.split("/")[0].removeprefix("PadelCoreTests.") for name in names}
    groups = dict(SUITES, remaining=all_suites.difference(*SUITES.values()))
    require(set.union(*groups.values()) == all_suites
            and sum(map(len, groups.values())) == len(all_suites), "Invalid suite partition")
    for key, suites in groups.items():
        pattern = r"^PadelCoreTests\.(?:" + "|".join(map(re.escape, sorted(suites))) + r")/.+$"
        selected = set(filter(re.compile(pattern).fullmatch, names))
        require(selected and len(selected) == BASELINE[key][0], f"Wrong selection for {key}")
        if key == group:
            result = pattern, selected
    return result


def declaration(payload):
    """Keep the raw ID for event matching. Only strip its verified source suffix."""
    raw = payload["id"]
    if payload["kind"] == "suite":
        require(raw == "PadelCoreTests." + payload["name"], "Invalid suite ID")
        return raw
    source = payload["sourceLocation"]
    filename = source["fileID"].removeprefix("PadelCoreTests/")
    suffix = f"/{filename}:{source['line']}:{source['column']}"
    name = raw.removesuffix(suffix)
    require(payload["kind"] == "function" and name != raw
            and name.split("/")[-1] == payload["name"]
            and payload["isParameterized"] is (not name.endswith("()")),
            f"Invalid function declaration for {raw}")
    return name


def verify(group, functions, stream):
    expected = functions | {name.split("/")[0] for name in functions}
    declared = {}
    pending = set(expected)
    cases = Counter()
    stack = []  # --no-parallel nests suite, function, then one parameterized case
    phase = "discovery"
    for number, line in enumerate(stream, 1):
        record = json.loads(line)
        event = record["payload"]
        kind = event["kind"]
        where = f"{kind} at line {number}"
        if record["kind"] == "test":
            name = declaration(event)
            require(phase == "discovery" and name in pending,
                    f"Unexpected or duplicate declaration for {name}")
            declared[event["id"]] = name
            pending.remove(name)
            continue

        require(record["kind"] == "event", f"Invalid record {where}")
        symbols = {message["symbol"] for message in event["messages"]}
        require(symbols <= {"pass", "default", "details"}, f"Unexpected result {where}")
        if kind == "runStarted":
            require(phase == "discovery" and not pending, f"Incomplete discovery or extra {where}")
            phase = "running"
            pending = set(expected)
            continue
        require(phase == "running", f"Outside run: {where}")
        if kind == "runEnded":
            require(not pending and not stack and "pass" in symbols, f"Incomplete run at {where}")
            phase = "complete"
            continue

        name = declared[event["testID"]]
        if kind == "testStarted":
            parent = [name.split("/")[0]] if name in functions else []
            require(name in pending and stack == parent, f"Unexpected {where} for {name}")
            pending.remove(name)
            stack.append(name)
        elif kind == "testEnded":
            require(stack and stack.pop() == name, f"Unmatched {where} for {name}")
        elif kind in {"testCaseStarted", "testCaseEnded"}:
            require(name in functions and not name.endswith("()") and stack[1:2] == [name],
                    f"Unexpected {where} for {name}")
            if kind == "testCaseStarted":
                require(len(stack) == 2, f"Overlapping cases for {name}")
                stack.append(None)
            else:
                require(len(stack) == 3, f"Unmatched {where} for {name}")
                stack.pop()
                cases[name] += 1
        else:
            raise ValueError(f"Failed, skipped or unsupported event: {where}")

    require(phase == "complete", "Missing successful end of run")
    _, total, checksum = BASELINE[group]
    require(sum(cases.values()) == total
            and digest(f"{name} {cases[name]}" for name in sorted(functions)) == checksum,
            f"Expected {total} parameterized cases with the Build 8 per-function counts")
    print(f"{group} passed: {len(functions)} functions, {total} parameterized cases")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=("filter", "verify"))
    parser.add_argument("group", choices=BASELINE)
    parser.add_argument("test_list", type=Path)
    parser.add_argument("events", type=Path, nargs="?")
    args = parser.parse_args()
    if (args.action == "verify") != (args.events is not None):
        parser.error("Only verify requires an event stream")
    pattern, functions = select(args.group, args.test_list)
    if args.action == "filter":
        print(pattern)
    else:
        with args.events.open(encoding="utf-8") as stream:
            verify(args.group, functions, stream)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, OSError, TypeError, AttributeError) as error:
        raise SystemExit(f"Core verification failed: {error}")
