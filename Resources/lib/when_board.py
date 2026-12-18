"""Read, preview and apply the owner's rules through the When engine, as a single revision.

Appetite is one list, saved whole. A setting (a limit, a permission, a house rule) keeps its plain value in the policy store,
where its own switch or slider writes it; here it only gains or loses rules, and an untouched one is left alone.
"""
import copy
import hashlib
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(sys.argv[1]).resolve()))
import when as w


def appetite(row):
    return row["target"].startswith("appetite.") and row.get("scope", "global") == "global"


# Pace has a schedule of its own, and Keep-warm's hours are a clock already.
APART = ("appetite.", "advice.", "hook.", "ops.weekpace", "keepwarm.band_")


def setting(target):
    """Whether the owner can put rules on this setting here."""
    return not target.startswith(APART)


def said(value):
    """A value as the app's choices carry it: always text, with whole numbers whole."""
    return str(int(value)) if w.number(value) and float(value).is_integer() else value if value is None else str(value)


def meant(target, text, registry):
    if registry[target]["type"] != "number":
        return text
    try:
        return float(text) if "." in text else int(text)
    except (TypeError, ValueError):
        raise w.Invalid("Use a number for this setting") from None


def pause(timer):
    if timer:
        result = {"until": w.deadline(timer, {}, 0)}
        if "reset" in timer:
            result["reset"] = timer["reset"]["id"]
        return result


def display_rule(rule, preset=None):
    result = {k: rule[k] for k in ("id", "value", "name", "ended_at") if k in rule}
    result["enabled"] = rule.get("enabled", True)
    if preset:
        result["preset"] = preset
    if rule.get("snooze"):
        result["snooze"] = pause(rule["snooze"])
    condition = copy.deepcopy(rule.get("when") or {})
    if not condition.keys() & {"all", "any"}:
        condition = {"all": [condition] if condition else []}
    ends = int("end" in rule)
    def normalize(term, top=True):
        nonlocal ends
        for key in ("lt", "lte", "gt", "gte"):
            limit = term.get("meter", {}).get(key)
            if limit is not None:
                w.require(float(limit).is_integer(), "Edit this rule's decimal limit in When first")
                term["meter"][key] = int(limit)
        if "reset" in term:
            term["reset"] = {"test": "before", "edge": "end", "offset_s": 0, **term["reset"]}
        if "until" in term:
            # the app draws one end for the whole rule, so an end inside an "or" has no place there
            ends += 1
            w.require(top and ends == 1, "Edit this rule's end times in When first")
            term["until"] = w.instant(term["until"])
        w.require("from" not in term, "Edit absolute starts in When first")
        for child in term.get("all", term.get("any", [])):
            normalize(child, top and term is condition and "all" in term)
    normalize(condition)
    if "end" in rule:
        end = rule["end"]
        if "reset" in end:
            timer = {"reset": {"edge": "end", "test": "before", "offset_s": 0, **end["reset"],
                               "bound": end.get("anchor", {}).get("reset_at", 0)}}
        else:
            timer = {"until": w.instant(end["until"])}
        if "any" in condition:
            condition = {"all": [condition]}
        condition["all"].append(timer)
    result["when"] = condition
    return result


def shown(row, links):
    """The row as the app draws it, and whether it could be: rules written by hand may ask for more than it has room for."""
    try:
        return display(row, links), True
    except w.Invalid:
        return display(dict(row, rules=[]), {}), False


def display(row, links):
    result = dict(id=row["id"], target=row["target"], scope="global",
                  about=row.get("about") or row["target"][9:], words=row.get("words", ""),
                  base=row.get("base") or "usual", snooze=pause(row.get("snooze")))
    result["rules"] = [display_rule(r, links.get(r["id"])) for r in row["rules"]]
    return result


def same_window(meter, when, facts):
    """Whether the reset the owner saw is still the next one, give or take the limit moving it a little."""
    coming = (facts.get(meter) or {}).get("resets_at")
    return w.number(coming) and abs(coming - when) < (9000 if ".five_hour" in meter else 302400)


def timer_for(value, facts, now, old=None):
    if old and pause(old) == value:
        return old
    if value.get("reset") and same_window(value["reset"], value["until"], facts):
        return w.prepare_timer({"reset": {"id": value["reset"]}}, facts, now)
    return w.prepare_timer({"until": value["until"]}, facts, now)


def rule_for(source, target, facts, now, previous=None, registry=None):
    rule = {k: source[k] for k in ("id", "value", "enabled", "name") if k in source}
    timers, seen = [], []
    whole = source["when"]
    def convert(term, top=True):
        if "until" in term:
            w.require(top, "Keep the end time outside the groups")
            timers.append(term)
            return None
        if "bound" in term.get("reset", {}):
            w.require(top, "Keep the end time outside the groups")
            r = term["reset"]
            timers.append({"reset": {"id": r["id"], "offset_s": r["offset_s"]}})
            seen.append(r["bound"])
            return None
        for group in ("all", "any"):
            if group in term:
                items = [v for c in term[group] if (v := convert(c, term is whole and group == "all"))]
                return {group: items} if items else None
        return term
    conditions = convert(source["when"])
    if conditions:
        rule["when"] = conditions
    w.require(len(timers) <= 1, "Keep one end time per rule")
    if timers:
        rule["end"] = timers[0]
    if registry:
        rule["value"] = meant(target, rule.get("value"), registry)
    old = (previous or {}).get("end", {})
    kept = bool(seen and old.get("anchor") and old["anchor"]["reset_at"] == seen[0] and old.get("reset") == timers[0]["reset"])
    over = None
    # no reset is picked yet on a rule saved while off: switched on, it takes the coming one
    if seen and seen[0] and rule["enabled"] and not kept:
        spec = timers[0]["reset"]
        if seen[0] + spec["offset_s"] <= now:
            # the reset picked has come and gone, so the rule is over; it must not take the next one instead
            over = seen[0] + spec["offset_s"]
            rule["enabled"] = False
        else:
            w.require(same_window(spec["id"], seen[0], facts), "That reset has moved. Pick the end again.")
    w.prepare_rule(rule, target, registry or {}, facts, now)
    if over is not None:
        rule["ended_at"] = over
        rule["end"] = dict(timers[0], anchor={"reset_at": seen[0], "window_id": None, "deadline": over})
    elif not rule["enabled"] and source.get("ended_at") is not None:
        rule["ended_at"] = source["ended_at"]
    if over is None and old and timers and "reset" in timers[0]:
        if old.get("reset") == timers[0]["reset"] and old.get("anchor"):
            if "ended_at" in previous and rule["enabled"]:
                rule["end"] = w.arm(timers[0], facts, now, old["anchor"])
            elif previous.get("enabled") or not rule["enabled"]:
                rule["end"] = old
    if source.get("snooze") and source["snooze"]["until"] > now:
        rule["snooze"] = timer_for(source["snooze"], facts, now, (previous or {}).get("snooze"))
    return rule


def row_for(entry, facts, now, previous=None):
    row = w.prepare_row({k: entry[k] for k in ("id", "target", "scope", "about", "words", "base")}, {})
    w.require(appetite(row), "Choose a global Appetite setting")
    old = {r["id"]: r for r in (previous or {}).get("rules", [])}
    row["rules"] = [rule_for(r, row["target"], facts, now, old.get(r["id"])) for r in entry["rules"]]
    w.require(len(row["rules"]) <= 16 and len({r["id"] for r in row["rules"]}) == len(row["rules"]),
              "Choose at most 16 distinct rules")
    if entry.get("snooze") and entry["snooze"]["until"] > now:
        row["snooze"] = timer_for(entry["snooze"], facts, now, (previous or {}).get("snooze"))
    return row


def project(row, facts, now, prior=None, plain=None, turn=None):
    """Use today's reading as a what-if until the observed reset, then leave a gap.

    `turn` is when the setting's own switch is due to change by itself, and to what."""
    own = row.get("base") is None
    known = {k: v for k, v in facts.items() if w.observation(v, now)[1]}
    blind = any(k not in known and (k != w.ACCOUNT or not facts.get(k)) for k in w.load_facts(row["rules"], w.facts_root()))
    end = now + 7 * w.DAY
    at = now
    slices = []
    while at < end:
        sample = {k: dict(v, at=at, good_until=end) for k, v in known.items()
                  if v.get("resets_at") is not None and at < v["resets_at"]}
        if w.ACCOUNT in facts:      # the preview assumes nobody switches accounts
            sample[w.ACCOUNT] = facts[w.ACCOUNT]
        if turn and at >= turn[0]:
            plain, turn = turn[1], None
        a = w.evaluate_row(dict(row, base=plain) if own else row, facts if at == now else sample, at, prior if at == now else None)
        # a reading can be fresh and still lack what a rule asks about, such as when the last window ended
        blind = blind or (at == now and a["uncertain"])
        stop = w.sooner(a["next_change"], end, turn[0] if turn else None)
        w.require(stop > at and len(slices) < 512, "Check the rule boundaries")
        why = a["reason"].split(" and ")[0].replace(" at ", " ")
        if why.startswith("Snoozed until"): why = "Snoozed"
        answer = dict(value=a["value"], winner=a["rule"], stale=a["stale"], reason=why)
        if blind and a["uncertain"] and not w.advice(row["target"]):
            # agents keep the switch's own value while a rule above cannot be judged, unless the answer is stricter
            safe = w.safe_value(row["target"], plain, a["value"])
            if safe != a["value"]:
                answer = dict(value=safe, winner=None, stale=True, reason="No reading")
        if slices and slices[-1]["answer"] == answer:
            slices[-1]["end"] = stop
        else:
            slices.append(dict(start=at, end=stop, answer=answer))
        at = stop
    for part in slices[:-1]:
        part["answer"]["next"] = part["end"]
    return slices


def read_board(doc, legacy, facts, at, prior):
    managed = {r["target"]: r for r in doc["rows"] if appetite(r)}
    rows = {**legacy, **managed}
    ui = doc.get("appetite_ui", {})
    entries, previews = [], []
    for target, row in rows.items():
        if target in ui.get("removed", []) and row.get("base") == "usual" and not row["rules"]:
            continue
        entries.append(shown(row, ui.get("links", {}).get(row["id"], {}))[0])
        previews.append(project(row, facts, at, prior.get(row["id"])) if row["rules"] else [])
    return dict(version=1, revision=doc["revision"], rows=entries, library=ui.get("library"),
                readings=readings(facts, at), previews=previews, legacy_stamp=stamp(legacy))


def stamp(legacy):
    return hashlib.sha256(json.dumps(legacy,sort_keys=True).encode()).hexdigest()


def apply(doc, data, legacy, facts, now):
    if data["revision"] != doc["revision"] or data.get("legacy_stamp") != stamp(legacy):
        raise w.Conflict("Rules changed. Reload before applying.")
    other = [r for r in doc["rows"] if not appetite(r)]
    old = {r["target"]: r for r in doc["rows"] if appetite(r)}
    new = []
    links = {}
    for entry in data["rows"]:
        target = entry["target"]
        links[entry["id"]] = {r["id"]: r["preset"] for r in entry["rules"] if "preset" in r}
        if target in old:
            origin = doc.get("appetite_ui", {}).get("links", {}).get(entry["id"], {})
            now_shown, whole = shown(old[target], origin)
            if now_shown == {"snooze": None, **entry}:
                new.append(old[target])
                continue
            w.require(whole, "Edit the rules for %s in When first" % now_shown["about"])
        if target in legacy and target not in old:
            original = display(legacy[target], {})
            if {k:v for k,v in original.items() if v is not None} == entry:
                continue
        if target in legacy:
            w.require(entry["words"] == legacy[target].get("words",""),
                      "Edit the original wording before adding an overlay")
        new.append(row_for(entry, facts, now, old.get(target)))
    removed = set(legacy) - {r["target"] for r in data["rows"]}
    for target in removed:
        new.append(dict(id=legacy[target]["id"], target=target, scope="global", base="usual",
                        about=legacy[target]["about"], rules=[]))
    w.require(len(new) <= 20 and len({r["target"] for r in new}) == len(new), "Check for duplicate topics or more than 20 rows")
    doc["rows"] = other + new
    w.require(len({r["id"] for r in doc["rows"]}) == len(doc["rows"]) <= 256, "Check for duplicate row IDs")
    library = data.get("library")
    for rule in library or []:
        w.require(not rule["enabled"], "Templates must be off")
        rule_for(rule,"appetite.template",facts,now)
    doc["appetite_ui"] = dict(library=library, links=links, removed=sorted(removed))
    doc["revision"] += 1


def plain_values(path, registry, now):
    """What each setting is without rules: the owner's own value, or the default."""
    values = {key: entry.get("default") for key, entry in registry.items() if setting(key)}
    for row in w.legacy_policy(w.read_json(path / "policy.json", {}) or {}, registry):
        if row["scope"] == "global" and row["target"] in values:
            value = w.evaluate_row(row, {}, now)["value"]
            values[row["target"]] = values[row["target"]] if value is None else value
    return values


def plain_turns(path, registry, now):
    """The settings whose own switch is due to change by itself: when, and to what."""
    due = {}
    for row in w.legacy_policy(w.read_json(path / "policy.json", {}) or {}, registry):
        if row["scope"] == "global" and row["rules"] and row["base"] is not None and row["rules"][0]["when"]["until"] > now:
            due[row["target"]] = row["rules"][0]["when"]["until"], row["base"]
    return due


def readings(facts, at):
    """The meters that can be trusted now, as the app draws them."""
    meters = {}
    for key, fact in facts.items():
        if key != w.ACCOUNT and w.observation(fact, at)[1]:
            more = fact.get("more") or {}
            meters[key] = dict(percent=more.get("raw_percent", fact.get("value")), reset=fact.get("resets_at"),
                               start=more.get("previous_reset"))
    return meters


def resting(row, plain):
    """What a setting falls back to: the value kept with its rules, where there is one, stands before the switch."""
    return plain if row.get("base") is None else row["base"]


def week_of(row, plain, facts, now, prior=None, turn=None):
    preview = project(row, facts, now, prior, plain, turn) if row["rules"] else []
    for part in preview:
        part["answer"]["value"] = said(part["answer"]["value"])
    return preview


def read_settings(doc, registry, path, facts, now, prior):
    rows = {r["target"]: r for r in doc["rows"] if setting(r["target"]) and r.get("scope", "global") == "global"}
    entries, turns = [], plain_turns(path, registry, now)
    for target, plain in plain_values(path, registry, now).items():
        row = rows.get(target, {"id": "setting." + target, "target": target, "rules": []})
        # a rule written by hand can ask for more than the app can draw; it is shown working and left alone
        try:
            rules, locked = [dict(display_rule(r), value=said(r["value"])) for r in row["rules"]], False
        except w.Invalid:
            rules, locked = [], True
        item = registry[target]
        entries.append(dict(target=target, label=item["label"], group=item.get("group", ""), unit=item.get("unit", ""), plain=said(resting(row, plain)), rules=rules, locked=locked,
                            options=item.get("options") or (["allow", "block"] if item["type"] == "bool" else None),
                            snooze=pause(row.get("snooze")), preview=week_of(row, plain, facts, now, prior.get(row["id"]), turns.get(target))))
    return dict(version=1, revision=doc["revision"], settings=entries, account=w.signed_in(), readings=readings(facts, now))


def setting_row(entry, registry, facts, now, before):
    target = entry["target"]
    w.require(target in registry and setting(target), "Rules are not available for this setting")
    rules = {r["id"]: r for r in before.get("rules", [])}
    for rule in rules.values():
        display_rule(rule)      # refuses to write over one the app could not show
    row = w.prepare_row({"id": before.get("id", "setting." + target), "target": target, "scope": "global",
                         **({"base": before["base"]} if before.get("base") is not None else {})}, registry)
    row["rules"] = [rule_for(r, target, facts, now, rules.get(r["id"]), registry) for r in entry["rules"]]
    w.require(len(row["rules"]) <= 16 and len({r["id"] for r in row["rules"]}) == len(row["rules"]),
              "Choose at most 16 distinct rules")
    if entry.get("snooze") and entry["snooze"]["until"] > now:
        row["snooze"] = timer_for(entry["snooze"], facts, now, before.get("snooze"))
    return row


def try_setting(doc, data, registry, path, facts, now):
    """The week ahead with these rules, saving nothing."""
    entry = data["settings"][0]
    target = entry["target"]
    before = next((r for r in doc["rows"] if r["target"] == entry["target"] and r.get("scope", "global") == "global"), {})
    row = setting_row(entry, registry, facts, now, before)
    plain, turn, tried = plain_values(path, registry, now)[target], plain_turns(path, registry, now).get(target), meant(target, entry["base"], registry)
    if tried != resting(row, plain):
        # another plain value is being tried; setting it takes the place of the kept one and of a timed switch
        row.pop("base", None)
        plain, turn = tried, None
    return week_of(row, plain, facts, now, turn=turn)


def apply_settings(doc, data, registry, facts, now):
    """Replace the rules of the settings named, and leave every other row as it is."""
    if data["revision"] != doc["revision"]:
        raise w.Conflict("Rules changed. Reload before applying.")
    entries = {e["target"]: e for e in data["settings"]}
    w.require(len(entries) == len(data["settings"]), "Name each setting once")
    mine = lambda r: r["target"] in entries and r.get("scope", "global") == "global"
    old = {r["target"]: r for r in doc["rows"] if mine(r)}
    kept = [r for r in doc["rows"] if not mine(r)]
    for target, entry in entries.items():
        row = setting_row(entry, registry, facts, now, old.get(target, {}))
        if row["rules"] or "base" in row:
            kept.append(row)
    w.require(len({r["id"] for r in kept}) == len(kept) <= 256, "Check for duplicate row IDs")
    doc["rows"] = kept
    doc["revision"] += 1


def run_settings(command, path, now):
    data = json.load(sys.stdin) if command != "settings" else None
    registry = {e["key"]: e for e in w.read_json(path / "registry.json", [])}
    meters = [{"meter": {"id": name}} for name in w.METERS]
    if command == "settings-preview":
        doc = w.document(path)
        return try_setting(doc, data, registry, path, w.load_facts([meters, data], w.facts_root()), now)
    if data:
        w.owner_only(path)
    with w.locked(path):
        doc = w.document(path)
        facts = w.load_facts([doc["rows"], meters, data], w.facts_root())
        prior = w.previous_answers(w.read_json(path / "when.answers.json"), doc, now)
        w.update_timers(doc, facts, now)
        if data:
            apply_settings(doc, data, registry, facts, now)
            w.update_timers(doc, facts, now)
            prior = {}
        result = read_settings(doc, registry, path, facts, now, prior)
        if data:
            w.commit(path, doc, None, facts, now, True)
        return result


def run(command):
    # whole seconds, as the policy command counts them, so a read in the same second as a save already sees it
    path, now = w.root(), int(w.clock())
    if command in ("settings", "settings-preview", "settings-apply"):
        return run_settings(command, path, now)
    data = json.load(sys.stdin) if command != "list" else None
    meters = [{"meter": {"id": name}} for name in w.METERS]
    if command == "preview":
        facts = w.load_facts([meters, data], w.facts_root())
        return project(row_for(data, facts, now), facts, now)
    if command == "apply":
        w.owner_only(path)
    with w.locked(path):
        doc = w.document(path)
        legacy = {r["target"]: r for r in w.legacy_rows(path, {}) if appetite(r)}
        for row in legacy.values():
            if len(row["rules"]) == 1 and "when" not in row["rules"][0]:
                row["base"] = row["rules"][0]["value"]
                row["rules"] = []
        facts = w.load_facts([doc["rows"], meters, data], w.facts_root())
        prior = w.previous_answers(w.read_json(path / "when.answers.json"), doc, now)
        w.update_timers(doc, facts, now)
        if command == "apply":
            apply(doc, data, legacy, facts, now)
            prior = {}
            w.update_timers(doc, facts, now)
        result = read_board(doc, legacy, facts, now, prior)
        if command == "apply":
            w.commit(path, doc, None, facts, now, True)
        return result


if __name__ == "__main__":
    try:
        print(json.dumps(run(sys.argv[2]), allow_nan=False))
    except w.Invalid as error:
        print(str(error), file=sys.stderr)
        sys.exit(3 if isinstance(error, w.Conflict) else 2)
    except (KeyError, TypeError, ValueError, OSError):
        print("Could not read or save the rule document.", file=sys.stderr)
        sys.exit(2)
