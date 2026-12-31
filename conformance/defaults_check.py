"""Whether every function R, Python and Stata share has a case that calls it by default.

conformance/defaults.json names, for each function in the three languages'
surfaces (conformance/fixtures/expected/api_surface.json), the parity case that
calls it with no optional argument. An argument that says where or on what the
call works (a folder, a key) may be passed, and is then listed in `passes`; an
argument that says how never may. The drivers are read, not run.

    python conformance/defaults_check.py            # the problems, or PASS
    python conformance/defaults_check.py --calls    # the calls found for each function
"""
from __future__ import annotations

import ast
import json
import re
import sys
from pathlib import Path

LANGS = ("r", "python", "stata")
QUIET = {"verbose", "debug"}            # what is printed, never what is returned
STATA_OUT = {"frame", "saving"}         # where Stata puts what R and Python return


def load(repo: Path, rel: str) -> dict:
    return json.loads((repo / rel).read_text(encoding="utf-8"))


def surface(repo: Path) -> dict:
    return load(repo, "conformance/fixtures/expected/api_surface.json")


def shared(api: dict) -> list:
    return sorted(set(api["r"]) & set(api["python"]) & set(api["stata"]))


def split_top(text: str, sep: str = ",") -> list:
    """Split at `sep`, but not inside brackets or quotes."""
    out, depth, quote, start, i = [], 0, "", 0, 0
    while i < len(text):
        c = text[i]
        if quote:
            if c == "\\":
                i += 1
            elif c == quote:
                quote = ""
        elif c in "\"'":
            quote = c
        elif c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif c == sep and depth == 0:
            out.append(text[start:i])
            start = i + 1
        i += 1
    return [x.strip() for x in out + [text[start:]] if x.strip()]


def balanced(text: str, start: int) -> str:
    """What stands between the bracket at `start` and its closing one."""
    depth, quote, i = 0, "", start
    while i < len(text):
        c = text[i]
        if quote:
            if c == "\\":
                i += 1
            elif c == quote:
                quote = ""
        elif c in "\"'":
            quote = c
        elif c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
            if depth == 0:
                return text[start + 1:i]
        i += 1
    return text[start + 1:]


def arg_name(entry: str) -> str:
    return re.split(r"\s*=\s*", entry, maxsplit=1)[0].strip()


def optional(entries: list) -> set:
    return {arg_name(e) for e in entries if "=" in e}


# --- Python -----------------------------------------------------------------

def python_calls(source: str, api: dict) -> dict:
    """{case id: {function: [optional arguments each call passes]}}."""
    tree = ast.parse(source)
    ids: dict = {}
    for n in ast.walk(tree):
        if isinstance(n, ast.Dict):
            for k, v in zip(n.keys, n.values):
                if isinstance(k, ast.Constant) and isinstance(k.value, str):
                    for w in ast.walk(v):
                        if isinstance(w, ast.Name):
                            ids.setdefault(w.id, set()).add(k.value)
    out: dict = {}
    for fd in (n for n in tree.body if isinstance(n, ast.FunctionDef)):
        alias, inside = {}, set()
        for n in ast.walk(fd):
            # A helper that only hands its arguments on is the function by another name.
            if isinstance(n, ast.FunctionDef) and n is not fd and isinstance(n.body[0], ast.Return):
                c = n.body[0].value
                if isinstance(c, ast.Call) and isinstance(c.func, ast.Attribute) and c.func.attr in api:
                    alias[n.name] = c.func.attr
                    inside.add(id(c))
            if not (isinstance(n, ast.Assign) and isinstance(n.targets[0], ast.Name)):
                continue
            v = n.value
            if isinstance(v, ast.Lambda) and isinstance(v.body, ast.Call):
                inside.add(id(v.body))
                v = v.body.func
            if isinstance(v, ast.Attribute) and v.attr in api:
                alias[n.targets[0].id] = v.attr
        for n in ast.walk(fd):
            if not isinstance(n, ast.Call) or id(n) in inside:
                continue
            f = n.func
            name = f.attr if isinstance(f, ast.Attribute) else alias.get(getattr(f, "id", None))
            if name not in api:
                continue
            order = []
            for e in api[name]:
                if e.startswith("*"):
                    break
                order.append(arg_name(e))
            used = [order[i] if i < len(order) and not isinstance(a, ast.Starred) else "*"
                    for i, a in enumerate(n.args)] + [k.arg or "**" for k in n.keywords]
            opt = optional(api[name]) - QUIET
            got = sorted(u for u in used if u in opt or u in ("*", "**"))
            for case in ids.get(fd.name, ()):
                out.setdefault(case, {}).setdefault(name, []).append(got)
    return out


# --- R ----------------------------------------------------------------------

def r_calls(source: str, api: dict) -> dict:
    out: dict = {}
    # A helper that only hands its arguments on is the function by another name.
    helpers = dict(re.findall(r"(\w+) <- function\(\.\.\.\) (\w+)\(\.\.\.", source))
    parts = re.split(r"^\t([a-z][a-z0-9_]*) = function\(id\)", source, flags=re.M)
    for case, body in zip(parts[1::2], parts[2::2]):
        body = re.sub(r"^\s*#.*$", "", body, flags=re.M)
        found = out.setdefault(case, {})
        for name in api:
            opt = optional(api[name]) - QUIET
            order = [arg_name(e) for e in api[name]]
            names = [name] + [h for h, fn in helpers.items() if fn == name and f"{h} <- function(...) {fn}(" in body]
            for m in re.finditer(r"(?<![\w.])(?:" + "|".join(map(re.escape, names)) + r")\(", body):
                free, used = [], []
                given = split_top(balanced(body, m.end() - 1))
                if "..." in given:
                    continue                    # the helper itself, not a call
                for a in given:
                    k = re.match(r"([A-Za-z.][\w.]*)\s*=(?!=)", a)
                    if k:
                        used.append(k.group(1))
                    else:
                        free.append(a)
                left = [x for x in order if x not in used and x != "..."]
                used += left[:len(free)]
                found.setdefault(name, []).append(sorted(u for u in used if u in opt))
            if re.search(r"do\.call\(\s*\"?" + re.escape(name) + r"\b", body):
                found.setdefault(name, []).append(["**"])
    return out


# --- Stata ------------------------------------------------------------------

def stata_options(syntax: str) -> dict:
    """{full option name in lower case: (shortest form, required)}."""
    out = {}
    for one in syntax.split(" | "):
        rest = re.sub(r"^syntax\b", "", one)
        req = re.sub(r"\[[^\[\]]*\]", " ", rest)
        for text, required in ((rest, False), (req, True)):
            text = text.partition(",")[2] if "," in text else ""
            for o in re.findall(r"([A-Za-z_]\w*)(?:\([^()]*\))?", text):
                caps = re.match(r"(?:no)?[A-Z]*", o).group(0)
                short = (caps if re.search("[A-Z]", caps) else o).lower()
                if required or o.lower() not in out:
                    out[o.lower()] = (short, required)
    return out


def stata_calls(source: str, api: dict) -> dict:
    out: dict = {}
    text = re.sub(r"[ \t]///[^\n]*\n\s*", " ", source.replace("\r\n", "\n"))
    for m in re.finditer(r"^program define case_(\w+)\n(.*?)^end$", text, flags=re.M | re.S):
        found = out.setdefault(m.group(1), {})
        words = dict(re.findall(r"^    local (s|cols) (?:`\"|\")?(.*?)(?:\"'|\")?$", m.group(2), flags=re.M))
        lines = [x for x in m.group(2).split("\n") if not x.lstrip().startswith("*")]
        for name in api:
            opts = stata_options(api[name])
            for line in lines:
                line = re.sub(r"`(\w+)'", lambda k: words.get(k.group(1), k.group(0)), line)
                for c in re.finditer(r"(?:^|[\s(])" + re.escape(name) + r"(?=[\s,]|$)", line):
                    head = line[:c.start() + 1]
                    if re.search(r"^\s*(local|global|file|mata|display|di)\b", head) or head.count('"') % 2:
                        continue
                    wrapped = head.endswith("(")
                    call = balanced(line, c.start()) if wrapped else line[c.end():]
                    call = call[len(name):] if wrapped else call
                    tail = split_top(call)
                    after = " ".join(tail if call.lstrip().startswith(",") else tail[1:])
                    after = re.sub(r"\([^()]*(?:\([^()]*(?:\([^()]*\)[^()]*)*\)[^()]*)*\)", " ", after)
                    got = []
                    for w in re.findall(r"[A-Za-z_]\w*", after):
                        full = [o for o, (short, _) in opts.items()
                                if o.startswith(w.lower()) and w.lower().startswith(short)]
                        if full and opts[full[0]][1] or full and full[0] in STATA_OUT:
                            continue
                        got.append(full[0] if full else w)
                    found.setdefault(name, []).append(sorted(got))
    return out


def calls(repo: Path, api: dict) -> dict:
    d = repo / "conformance" / "drivers"
    read = {k: (d / f).read_text(encoding="utf-8") for k, f in
            (("r", "driver_r.R"), ("python", "driver_python.py"), ("stata", "driver_stata.do"))}
    return {"r": r_calls(read["r"], api["r"]), "python": python_calls(read["python"], api["python"]),
            "stata": stata_calls(read["stata"], api["stata"])}


def plain(name: str) -> str:
    """One spelling for an argument in the three languages: teams_root, TEAMSroot."""
    return re.sub(r"[_.]", "", name).lower()


def value(text: str) -> str:
    """A default value, spelled one way: R's vector of choices is its first one."""
    text = text.strip()
    many = re.match(r"c?\((.*)\)$", text, flags=re.S)
    if many:
        return "|".join(value(x) for x in split_top(many.group(1)))
    text = re.sub(r"^(\d+)L$", r"\1", text).replace("character|0", "")
    text = {"NULL": "None", "TRUE": "True", "FALSE": "False", "character(0)": ""}.get(text, text)
    return text.strip("\"'")


def signature_problems(api: dict, spec: dict) -> list:
    """Default values that differ between R and Python and are not in `different`."""
    errs, seen = [], set()
    for f in shared(api):
        r = {plain(arg_name(e)): e.partition("=")[2] for e in api["r"][f] if "=" in e}
        for e in api["python"][f]:
            name, _, py = e.partition("=")
            k = plain(name)
            if k in QUIET or k not in r or "=" not in e:
                continue
            a, b = value(r[k]), value(py)
            if a == b or ("|" in a and a.split("|")[0] == b):       # a list of choices: the first
                continue
            known = {plain(x) for x in spec["different"].get(f, {})}
            seen.add((f, k))
            if k not in known:
                errs.append(f"{f}: `{name.strip()}` is {r[k].strip()} by default in R and {py.strip()} in Python")
    for f, args in spec["different"].items():
        for a in args:
            if (f, plain(a)) not in seen:
                errs.append(f"{f}: `{a}` is listed in `different`, but R and Python agree")
    return errs


def problems(repo: Path) -> list:
    """Every problem, as 'function: message'; empty when each function is covered."""
    spec, api = load(repo, "conformance/defaults.json"), surface(repo)
    want, have, got = shared(api), spec["functions"], calls(repo, api)
    errs = [f"{f}: R, Python and Stata share it, so it needs a case that calls it by default"
            for f in want if f not in have]
    errs += [f"{f}: not a function the three languages share" for f in have if f not in want]
    for f in (x for x in want if x in have):
        e, path = have[f], repo / "conformance" / "cases" / f"{have[f]['case']}.json"
        if not path.exists():
            errs.append(f"{f}: there is no case {e['case']}")
            continue
        case = json.loads(path.read_text(encoding="utf-8"))
        if f not in case["surface"]:
            errs.append(f"{f}: case {e['case']} does not name it in `surface`")
        ok = {plain(p) for p in e["passes"]}
        for p in e["passes"]:
            if p not in spec["arguments"]:
                errs.append(f"{f}: `arguments` does not say why a call may pass `{p}`")
        for lang in LANGS:
            if lang not in case["languages"]:
                errs.append(f"{f}: case {e['case']} does not run in {lang}")
            elif lang not in e.get("by_hand", {}):
                found = got[lang].get(e["case"], {}).get(f, [])
                extra = [[a for a in c if plain(a) not in ok] for c in found]
                if [] not in extra:
                    errs.append(f"{f}: no call by default in {lang}, case {e['case']}: " + (
                        "it is not called" if not found else "it always passes " + ", ".join(min(extra, key=len))))
    return errs + signature_problems(api, spec)


def main() -> int:
    repo = Path(__file__).resolve().parents[1]
    if "--calls" not in sys.argv[1:]:
        errs = problems(repo)
        print("\n".join(["[defaults] FAIL"] + [f"  {e}" for e in errs]) if errs else
              f"[defaults] PASS: a case calls each of the {len(shared(surface(repo)))} shared functions by default")
        return int(bool(errs))
    api = surface(repo)
    got = calls(repo, api)
    for f in shared(api):
        print(f)
        cases = sorted({c for lang in LANGS for c in got[lang] if f in got[lang][c]},
                       key=lambda c: (sum(min(map(len, got[g].get(c, {}).get(f, [["?"] * 9]))) for g in LANGS), c))
        for c in cases[:4]:
            print("   ", c, {g: min(got[g].get(c, {}).get(f, [["NONE"]]), key=len) for g in LANGS})
    return 0


if __name__ == "__main__":
    sys.exit(main())
