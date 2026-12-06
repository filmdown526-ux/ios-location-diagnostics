"""Summarize diagnostic JSONL locally. The report contains distances, not raw coordinates."""

import argparse
import json
import math
import statistics
import sys
from collections import Counter, defaultdict
from pathlib import Path

PHASE_MARKERS = {"phase_start", "set_marker", "clear_marker", "session_start", "location_updates_started"}


def read_rows(path):
    partial = 0
    rows = []
    with path.open("rb") as stream:
        for line_number, raw in enumerate(stream, 1):
            if not raw.strip():
                continue
            try:
                row = json.loads(raw)
            except (ValueError, UnicodeError) as error:
                if not raw.endswith(b"\n"):
                    partial += 1
                    break
                raise ValueError(f"{path}:{line_number}: invalid JSONL") from error
            if (
                not isinstance(row, dict)
                or not isinstance(row.get("session_id"), str)
                or not isinstance(row.get("event"), str)
                or not isinstance(row.get("phase"), str)
                or (row.get("trial_id") is not None and type(row["trial_id"]) is not int)
                or row.get("schema_version", 1) != 1
            ):
                raise ValueError(f"{path}:{line_number}: invalid or unsupported record")
            rows.append(row)
    return rows, partial


def number(value):
    if type(value) in (int, float) and math.isfinite(value):
        return value
    return None


def distribution(values):
    values = sorted(result for value in values if (result := number(value)) is not None)
    if not values:
        return {"count": 0, "median": None, "p95": None}
    index = (len(values) - 1) * 0.95
    lower = math.floor(index)
    upper = math.ceil(index)
    p95 = values[lower] + (values[upper] - values[lower]) * (index - lower)
    return {"count": len(values), "median": statistics.median(values), "p95": p95}


def elapsed(row):
    seconds = row.get("monotonic_trial_seconds")
    return number(seconds if seconds is not None else row.get("monotonic_session_seconds"))


def first_after(rows, origin):
    if origin is None:
        return None
    return next((time - origin for row in rows if (time := elapsed(row)) is not None and time >= origin), None)


def flag_counts(rows, name):
    def flag(value):
        if type(value) is bool:
            return str(value).lower()
        return "unknown"

    return dict(Counter(flag(row.get(name)) for row in rows))


def summarize_phase(trial, phase, rows):
    markers = [row for row in rows if row["event"] in PHASE_MARKERS]
    primary = next((row for row in markers if row["event"] == "location_updates_started"), None)
    if primary is None:
        primary = next((row for row in markers if row["event"] != "session_start"), None)
    origin = elapsed(primary or markers[0]) if markers else None
    fixes = [row for row in rows if row["event"] == "fix"]
    valid = [row for row in fixes if row.get("fix_valid") is True]
    fresh = [row for row in valid if row.get("fix_fresh") is True and row.get("within_phase_window") is not False]
    steady = [
        row for row in fresh
        if row.get("duplicate_timestamp") is not True and (number(row.get("stable_fixes")) or 0) >= 3
    ]
    eligible_coordinates = [row for row in fixes if row.get("coordinate_valid") is True]
    ages = [age for row in fixes if (age := number(row.get("fix_age_seconds"))) is not None]

    return {
        "trial_id": trial,
        "phase": phase,
        "fixes": len(fixes),
        "invalid_fixes": len(fixes) - len(valid),
        "fresh_valid_fixes_in_window": len(fresh),
        "steady_state_fixes": len(steady),
        "duplicate_timestamps": sum(row.get("duplicate_timestamp") is True for row in fixes),
        "negative_fix_age": sum(age < 0 for age in ages),
        "source_missing": sum(row.get("source_information_available") is False for row in fixes),
        "simulated_flag_counts": flag_counts(fixes, "is_simulated_by_software"),
        "accessory_flag_counts": flag_counts(fixes, "is_produced_by_accessory"),
        "timeouts": sum(row["event"] == "timeout" for row in rows),
        "errors": sum(row["event"] == "error" for row in rows),
        "first_valid_fix_after_marker_seconds": first_after(valid, origin),
        "first_fresh_valid_fix_after_marker_seconds": first_after(fresh, origin),
        "first_stable_fix_after_marker_seconds": first_after(steady, origin),
        "fix_age_seconds": distribution(ages),
        "callback_interval_seconds": distribution(row.get("callback_interval_seconds") for row in fixes),
        "horizontal_accuracy_meters": distribution(
            row.get("horizontal_accuracy") for row in fixes if row.get("horizontal_accuracy_valid") is True
        ),
        "vertical_accuracy_meters": distribution(
            row.get("vertical_accuracy") for row in fixes if row.get("vertical_accuracy_valid") is True
        ),
        "physical_distance_meters": distribution(row.get("physical_distance_meters") for row in eligible_coordinates),
        "target_distance_meters": distribution(row.get("target_distance_meters") for row in eligible_coordinates),
        "steady_physical_distance_meters": distribution(row.get("physical_distance_meters") for row in steady),
        "steady_target_distance_meters": distribution(row.get("target_distance_meters") for row in steady),
        "speed_meters_per_second": distribution(row.get("speed") for row in fixes if row.get("speed_valid") is True),
        "valid_course_count": sum(row.get("course_valid") is True for row in fixes),
        "permission_events": [
            {"status": row.get("authorization_status"), "accuracy": row.get("accuracy_authorization")}
            for row in rows if row["event"] == "authorization"
        ],
    }


def summarize_session(session_id, rows):
    groups = defaultdict(list)
    for row in rows:
        if row["phase"] != "completed":
            groups[row.get("trial_id"), row["phase"]].append(row)

    complete = {row.get("trial_id"): row for row in rows if row["event"] == "trial_complete"}
    end = next((row for row in reversed(rows) if row["event"] == "session_end"), None)
    setup = next((row.get("setup") for row in rows if row["event"] == "session_start"), None)
    return {
        "session_id": session_id,
        "physical_reference_kind": setup.get("physical_reference_kind") if isinstance(setup, dict) else None,
        "cycles_completed": len(complete),
        "cycles_target_and_recovery_observed": sum(row.get("reached_target") is True for row in complete.values()),
        "end_reason": end.get("reason") if end is not None else "session_end_not_recorded",
        "phases": [summarize_phase(trial, phase, group) for (trial, phase), group in groups.items()],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", nargs="+", type=Path, help="exported .jsonl files")
    args = parser.parse_args()
    sessions = {}
    ignored = 0
    try:
        for path in args.files:
            rows, partial = read_rows(path)
            by_session = defaultdict(list)
            for row in rows:
                by_session[row["session_id"]].append(row)
            for session_id, group in by_session.items():
                if session_id in sessions:
                    raise ValueError(f"{path}: session appears in more than one input file")
                sessions[session_id] = summarize_session(session_id, group)
            ignored += partial
    except (OSError, ValueError, OverflowError) as error:
        parser.exit(2, f"{error}\n")

    json.dump({"ignored_partial_lines": ignored, "sessions": list(sessions.values())}, sys.stdout, indent=2)
    print()


if __name__ == "__main__":
    main()
