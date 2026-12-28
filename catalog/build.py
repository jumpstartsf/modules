#!/usr/bin/env python3
"""Writes what each module and golden path costs and needs, from catalog.yaml.

    python3 catalog/build.py           write the pages
    python3 catalog/build.py --check   fail when the catalog misses something or
                                       a page is out of date

It writes modules/README.md and docs/golden-paths.md between their catalog
markers, and every modules/<name>/README.md. Needs PyYAML.
"""
import fnmatch
import posixpath
import re
import sys
from pathlib import Path

import yaml

ROOT = Path(__file__).resolve().parent.parent
ENVS = ("dev", "prod")
NOTE = "<!-- Written by catalog/build.py from catalog/catalog.yaml. Change that file instead. -->"


# ---- Costs ---------------------------------------------------------------------

def month(line, env):
    """What a cost line comes to in one environment, as (low, high)."""
    value = line.get("month", 0)
    if isinstance(value, dict):
        value = value[env]
    return tuple(value) if isinstance(value, list) else (value, value)


def total(lines, env):
    costs = [month(line, env) for line in lines]
    return sum(low for low, _ in costs), sum(high for _, high in costs)


def add(*ranges):
    return sum(r[0] for r in ranges), sum(r[1] for r in ranges)


def usd(cost):
    low, high = cost
    if high == 0:
        return "$0"
    if high < 1:
        return "Under $1"
    if round(low) == round(high):
        return f"${high:.0f}"
    return f"${low:.0f} to ${high:.0f}"


def exact(line):
    """A cost line's amount, for a module's own page."""
    if "month" not in line:
        return "By use"
    value = line["month"]
    if isinstance(value, dict):
        return ", ".join(f"${value[env]:.2f} in {env}" if value[env] else f"$0 in {env}" for env in ENVS)
    if isinstance(value, list):
        return f"${value[0]} to ${value[1]}"
    return f"${value:.2f}" if value else "$0"


def short_cost(module):
    if module.get("planned"):
        return "$0 by itself"
    lines = module["cost"]
    dev, prod = (usd(total(lines, env)) for env in ENVS)
    text = dev if dev == prod else f"{dev} in dev, {prod} in prod"
    by_use = any("month" not in line for line in lines)
    if text == "$0" and by_use:
        return "By use"
    if "plus" in module:
        return f"{text}, plus {module['plus']}"
    return f"{text}, plus use" if by_use else text


# ---- Checks --------------------------------------------------------------------

def problems(cat, root):
    """Everything the catalog leaves out or gets wrong."""
    modules, paths, bad = cat["modules"], cat["golden_paths"], []
    folders = {p.parent.name for p in root.glob("modules/*/main.tf")}

    for name in sorted(folders - set(modules)):
        bad.append(f"modules/{name} isn't in the catalog: add what it costs and what it needs first")
    for name, m in modules.items():
        for key in ("group", "status", "summary", "cost", "needs"):
            if key not in m:
                bad.append(f"{name}: {key} is missing. Write an empty one when there is none")
        if m.get("group") not in cat["groups"]:
            bad.append(f"{name}: unknown group {m.get('group')}")
        for line in m.get("cost", []):
            if "price" not in line:
                bad.append(f"{name}: {line['item']} has no price")
        linked = {**m.get("needs", {}), **m.get("optional", {})}
        for other in linked:
            if other not in modules:
                bad.append(f"{name}: needs {other}, which isn't in the catalog")
        if m.get("planned"):
            if name in folders:
                bad.append(f"{name} exists now: take planned off, and add its cost")
            continue
        if name not in folders:
            bad.append(f"{name} is in the catalog, but modules/{name} doesn't exist")
            continue

        code = "\n".join(p.read_text() for p in sorted((root / "modules" / name).glob("*.tf")))
        covered = {t for line in m.get("cost", []) for t in line.get("covers", [])}
        types = set(re.findall(r'^resource "([a-z0-9_]+)"', code, re.M))
        for t in sorted(types - covered):
            if not any(fnmatch.fnmatch(t, free) for free in cat["free"]):
                bad.append(f"{name}: say what {t} costs, under cost with covers, or list it under free")
        for t in sorted(covered - types):
            bad.append(f"{name}: covers {t}, which the module doesn't have")
        inputs = (root / "modules" / name / "variables.tf").read_text()
        for other in sorted(folders - {name, "config"} - set(linked)):
            if re.search(rf"\b{re.escape(other)}\b(?!-)", inputs):
                bad.append(f"{name}: variables.tf takes something from {other}, so list it under needs or optional")

    for name in modules:
        if name in needed(modules, name):
            bad.append(f"{name}: needs itself, through what it needs")

    defaults = yaml.safe_load((root / "modules/config/defaults.yaml").read_text())
    settings = {p.get("setting") for p in paths.values()} - {None}
    for key in sorted(set(defaults["golden_paths"]) - settings):
        bad.append(f"golden_paths.{key} in defaults.yaml isn't in the catalog: add its cost and what it needs first")
    for key in sorted(settings - set(defaults["golden_paths"])):
        bad.append(f"golden path setting {key} isn't under golden_paths in defaults.yaml")
    for name, p in paths.items():
        used = p.get("modules", []) + p.get("shared", [])
        for key in ("name", "summary"):
            if key not in p:
                bad.append(f"golden path {name}: {key} is missing")
        for other in used:
            if other not in modules:
                bad.append(f"golden path {name}: uses {other}, which isn't in the catalog")
        if not used and not (p.get("needs") or p.get("setup")):
            bad.append(f"golden path {name}: say what it needs first, under needs or setup")
    return bad


def needed(modules, name):
    """Every module that must exist before this one, however far back."""
    seen, todo = [], list(modules[name].get("needs", {}))
    while todo:
        other = todo.pop(0)
        if other not in seen and other in modules:
            seen.append(other)
            todo += modules[other].get("needs", {})
    return seen


def in_order(modules, names):
    """The same modules, each after the ones it needs."""
    done = []

    def visit(name):
        for other in modules[name].get("needs", {}):
            if other in names:
                visit(other)
        if name not in done:
            done.append(name)

    for name in names:
        visit(name)
    return done


# ---- Pages ---------------------------------------------------------------------

def link(modules, name, base):
    """A module's name, linked to its page. A planned one has no page yet."""
    if modules[name].get("planned"):
        return f"`{name}` (not built yet)"
    return f"[`{name}`]({base}{name}/README.md)"


def first_up(text):
    return text[0].upper() + text[1:]


def table(head, rows):
    return "\n".join(["| " + " | ".join(head) + " |", "|" + " --- |" * len(head)] + ["| " + " | ".join(r) + " |" for r in rows])


def rebase(text, up):
    """Links written for modules/README.md, from another folder."""
    return re.sub(r"\]\((?!https?:)([^)#]*)", lambda m: "](" + posixpath.normpath(up + m[1]), text)


def index_page(cat):
    modules, out = cat["modules"], []
    for group, title in cat["groups"].items():
        rows = []
        for name, m in modules.items():
            if m["group"] != group:
                continue
            title_cell = f"`{name}`" if m.get("planned") else f"[`{name}`]({name}/README.md)"
            needs = ", ".join(f"`{n}`" + (" (not built yet)" if modules[n].get("planned") else "") for n in m["needs"])
            rows.append([title_cell, m["status"], m["summary"], short_cost(m), needs or "Nothing"])
        out.append(f"## {title}\n\n" + table(["Module", "Status", "What it's for", "Cost a month", "Needs first"], rows))
    return "\n\n".join(out)


def prices_from(cat):
    return f"List prices, before tax and credits, checked {cat['checked']}. AWS prices are for {cat['region']}."


def module_page(cat, name):
    modules, m = cat["modules"], cat["modules"][name]
    out = [NOTE, f"# {name}", rebase(m["summary"], "../") + "."]
    if m["status"] == "Tested":
        out.append("Tested with a simulated cloud. It hasn't run in a real account yet.")

    out.append(f"## Cost\n\n**{short_cost(m)}** a month.")
    if m["cost"]:
        out.append(table(["What", "A month", "Price"], [[l["item"], exact(l), rebase(l["price"], "../")] for l in m["cost"]]))
    if m.get("more"):
        lead = "What raises it" if m["cost"] else "What can add to it"
        out.append(f"{lead}:\n\n" + "\n".join(f"- {rebase(x, '../')}" for x in m["more"]))
    out.append(prices_from(cat))

    needs = [f"- {link(modules, n, '../')}: {why}" for n, why in m["needs"].items()]
    needs += [f"- {first_up(rebase(x, '../'))}" for x in m.get("setup", [])]
    out.append("## Needs first\n\n" + ("\n".join(needs) or "Nothing."))
    missing = [n for n in [*m["needs"], *needed(modules, name)] if modules[n].get("planned")]
    if missing:
        out.append(f"**`{missing[0]}` isn't built yet.** Until it is, this module only works with a network of your own.")
    if m.get("optional"):
        out.append("Only for some settings:\n\n" + "\n".join(f"- {link(modules, n, '../')}: {why}" for n, why in m["optional"].items()))
    before = in_order(modules, needed(modules, name))
    if len(before) > len(m["needs"]):
        out.append("In order, with what those need: " + ", ".join(f"`{n}`" for n in before) + ".")
    if name != "config":
        out.append("Its settings come from [`config`](../config/README.md). [How to use a module](../README.md#using-one).")
    return "\n\n".join(out) + "\n"


def path_cost(cat, path, env, first):
    names = path.get("modules", []) + (path.get("shared", []) if first else [])
    return add((0, 0), *(total(cat["modules"][n]["cost"], env) for n in names))


def path_needs(cat, path):
    """What must exist before a golden path, besides its own modules."""
    modules, own = cat["modules"], path.get("shared", []) + path.get("modules", [])
    found = dict(path.get("needs", {}))
    for name in own:
        for other in modules[name]["needs"]:
            if other not in own:
                found.setdefault(other, modules[name]["needs"][other])
    return found


def path_setup(cat, path):
    out = [rebase(x, "../modules/") for name in path.get("shared", []) + path.get("modules", []) for x in cat["modules"][name].get("setup", [])]
    return out + path.get("setup", [])


def paths_page(cat):
    modules, paths, out = cat["modules"], cat["golden_paths"], []

    rows = []
    for p in paths.values():
        needs = [f"`{n}`" + (" (not built yet)" if modules[n].get("planned") else "") for n in path_needs(cat, p)]
        needs = ", ".join(needs) or "; ".join(p["setup"])
        title = f"[{p['name']}](#{anchor(p['name'])})"
        if p.get("shared"):
            rows.append([f"{title}, the first in an environment", *(usd(path_cost(cat, p, e, True)) for e in ENVS), needs])
            rows.append([f"{p['name']}, each one after that", *(usd(path_cost(cat, p, e, False)) for e in ENVS), "The first one"])
        else:
            more = ", plus use" if "usage" in p else ""
            rows.append([title, *(usd(path_cost(cat, p, e, False)) + more for e in ENVS), needs])
    out.append(table(["Golden path", "Dev, a month", "Prod, a month", "Needs first"], rows))

    base = add(*(total(modules[n]["cost"], "prod") for n in cat["foundation"]))
    rows = []
    for ex in cat["examples"]:
        app = add(*(path_cost(cat, paths[p], e, True) for p in ex["paths"] for e in ENVS))
        rows.append([ex["name"], usd(app), usd(add(app, base))])
    out.append("## Common setups\n\nDev and prod together. The foundation is your accounts, audit logs and GuardDuty at the "
               f"startup scale, {usd(base)} a month whatever you run. On the free scale it is under $1.\n\n"
               + table(["What you run", "The app", "With the foundation"], rows)
               + "\n\nGitHub Team ($4 a person) and Google Workspace ($7 a person) come on top, unless you use their free plans. "
               "So do [CI minutes](https://github.com/jumpstartsf/reusable-workflows/blob/main/docs/costs.md) past what your GitHub plan includes.")

    for p in paths.values():
        part = [f"## {p['name']}", rebase(p["summary"], "../modules/") + "."]
        if "config" in p:
            part.append(f"```yaml\n{p['config'].strip()}\n```")
        used = p.get("shared", []) + p.get("modules", [])
        if used:
            cost = []
            for n in used:
                each = "shared by the environment" if n in p.get("shared", []) else "each"
                cost.append(f"- {link(modules, n, '../modules/')}, {each}: {short_cost(modules[n])}")
            part.append("**Cost a month:**\n\n" + "\n".join(cost))
        else:
            part.append("**Cost a month:** $0" + (f", plus {p['usage']}" if "usage" in p else ""))
        needs = [f"- {link(modules, n, '../modules/')}: {why}" for n, why in path_needs(cat, p).items()]
        needs += [f"- {first_up(x)}" for x in path_setup(cat, p)]
        part.append("**Needs first:**\n\n" + "\n".join(needs))
        if "guide" in p:
            part.append(f"[How to set it up]({p['guide']})")
        out.append("\n\n".join(part))
    out.append(prices_from(cat) + " Sources: " + ", ".join(f"[{k}]({v})" for k, v in cat["sources"].items()) + ".")
    return "\n\n".join(out)


def anchor(title):
    return re.sub(r"[^a-z0-9 -]", "", title.lower()).replace(" ", "-")


def between(text, body):
    start, end = "<!-- catalog:start -->", "<!-- catalog:end -->"
    head, rest = text.split(start)
    return f"{head}{start}\n{NOTE}\n\n{body}\n\n{end}{rest.split(end)[1]}"


def pages(cat, root):
    out = {}
    for path, body in (("modules/README.md", index_page(cat)), ("docs/golden-paths.md", paths_page(cat))):
        out[root / path] = between((root / path).read_text(), body)
    for name, m in cat["modules"].items():
        if not m.get("planned"):
            out[root / "modules" / name / "README.md"] = module_page(cat, name)
    return out


def main():
    cat = yaml.safe_load((ROOT / "catalog/catalog.yaml").read_text())
    bad = problems(cat, ROOT)
    if not bad:
        for path, text in pages(cat, ROOT).items():
            if "--check" not in sys.argv:
                path.write_text(text)
            elif not path.exists() or path.read_text() != text:
                bad.append(f"{path.relative_to(ROOT)} is out of date: run python3 catalog/build.py")
    for b in bad:
        print(f"::error::{b}" if "--check" in sys.argv else b, file=sys.stderr)
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
