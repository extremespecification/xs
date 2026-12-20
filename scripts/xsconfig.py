"""xsconfig: the settings XS enforces, read from xs.toml at the repo's root.

One file, committed on main beside AGENTS.md: AGENTS.md holds the rules in prose, xs.toml the values a command
reads and enforces. Each setting has one source, resolved in this order, the last that sets it wins:

  1. the default of the schema below;
  2. xs.toml; in a repo without it, the lines of AGENTS.md that XS read before xs.toml existed ("- WIP limit: 3"),
     so an older project keeps working unchanged until `xs config migrate` writes its xs.toml;
  3. the environment variable of the setting, where it has one (CHECK_GATE, LAND_FORGE...): a run's override.

With xs.toml present, the settings lines of AGENTS.md are ignored, and `xs config check` names them.

xs.toml is TOML, read here by a strict subset parser, since XS runs on python 3.9, which has no tomllib: tables,
keys, strings, integers, booleans and arrays of them. Anything else is refused with its line, never guessed.
An unknown table or key, a wrong type or a value outside its choices is an error: a typo never passes silently
as a default.
"""
import json, os, re

SCHEMA_VERSION = 1
FILE = "xs.toml"

# Each setting: key "table.name" -> (type, default, choices, env variables, what it does and who reads it).
# type: int, str, bool, list (of strings). A default None means "none": the setting imposes nothing.
SETTINGS = {
    "work.wip_limit": ("int", None, None, (), "tasks doing at once; xs start refuses one more (none: no limit)"),
    "specs.approval": ("str", "owner", ("owner", "none"), (), "xs spec ready asks for the owner's approval unless none"),
    "adrs.max": ("int", None, None, (), "live ADRs at most; xs adr proposed refuses one past it (none: no cap)"),
    "decisions.by": ("str", "owner", ("owner", "forum"),
                     (), "who decides what the spec does not settle: the owner, or first the forum (skills/forum)"),
    "land.merge_train": ("str", "local", ("local", "github", "gitlab"), ("LAND_FORGE",),
                         "land queues in the local integrator, or in the forge's merge queue or train"),
    "checks.change": ("str", "", None, ("CHECK_CHANGE",),
                      "what a branch passes at land (empty: make check-change, if the Makefile has it)"),
    "checks.gate": ("str", "make check", None, ("CHECK_GATE", "CHECK"), "what each round of the integrator passes before main moves"),
    "checks.docs": ("str", "", None, ("CHECK_DOCS",),
                    "what a round passes in place of the gate when main gained only specs and ADRs (empty: make check-docs, if any)"),
    "checks.release": ("str", "", None, ("CHECK_RELEASE",), "what main passes before a release"),
    "checks.forget_build": ("str", "", None, ("FORGET_BUILD",),
                            "run in a landed worktree before it is removed (empty: make forget-build, if any)"),
    "metrics.thresholds": ("list", [], None, (), "the thresholds the retrospective reads, e.g. \"lead time p90 under 24 h\""),
    "design.tool": ("str", "", None, (), "the skill or agent that owns the look (empty: none)"),
    "design.check": ("str", "", None, (), "checks the rendered pages; non-zero only on a mechanical finding"),
    "design.asks_person": ("list", [], None, (), "the design tool's commands that stop for an answer"),
    "plan.required": ("bool", False, None, (), "the guard denies an implementer's first write until its task has a plan (xs plan)"),
    "plan.step_lines": ("int", 400, None, (), "the lines a step of a plan should stay under; a warning, never a refusal"),
    "plan.exclude": ("list", [], None, (), "globs the line count leaves out: fixtures, test data, generated files"),
}
# a table of free keys: [agents] name = "headless command" (xs start --run <name>)
FREE_TABLES = {"agents": "the headless command of each agent xs start --run launches, reading the brief on its input"}
TABLE_ORDER = ["work", "specs", "adrs", "decisions", "land", "checks", "agents", "plan", "design", "metrics"]


class ConfigError(Exception):
    pass


# --- reading TOML: a strict subset ----------------------------------------------------------------------------------

_BARE = re.compile(r"[A-Za-z0-9_-]+")
_ESC = {"b": "\b", "t": "\t", "n": "\n", "f": "\f", "r": "\r", '"': '"', "\\": "\\"}


def parse_toml(text, name=FILE):
    """A dict of tables from TOML text: [table] headers, key = value, values a string, an integer, a boolean or an
    array of them, arrays across lines. Raises ConfigError with the line for anything outside this subset."""
    root, cur, seen = {}, None, set()
    lines = text.splitlines()
    i = 0
    while i < len(lines):
        n, line = i + 1, lines[i]
        i += 1
        s = line.strip()
        if not s or s.startswith("#"):
            continue

        def fail(msg):
            raise ConfigError(f"{name}:{n}: {msg}")
        if s.startswith("["):
            m = re.fullmatch(r"\[\s*([A-Za-z0-9_-]+)\s*\]\s*(#.*)?", s)
            if not m:
                fail(f"a table header is [name]; nested tables and arrays of tables are not read: {s}")
            if m.group(1) in seen:
                fail(f"table [{m.group(1)}] defined twice")
            seen.add(m.group(1))
            cur = root.setdefault(m.group(1), {})
            continue
        m = re.match(r'\s*("(?:[^"\\]|\\.)*"|[A-Za-z0-9_-]+)\s*=\s*', line)
        if not m:
            fail(f"expected key = value: {s}")
        key = _string(m.group(1), fail) if m.group(1).startswith('"') else m.group(1)
        rest = line[m.end():]
        # an array may span lines: gather until its brackets close outside strings
        while rest.lstrip().startswith("[") and _depth(rest) > 0 and i < len(lines):
            rest += "\n" + lines[i]
            i += 1
        value, tail = _value(rest, fail)
        if tail.strip() and not tail.strip().startswith("#"):
            fail(f"unexpected text after the value: {tail.strip()}")
        target = root if cur is None else cur
        if key in target:
            fail(f"key {key} defined twice")
        target[key] = value
    return root


def _depth(s):
    """The brackets left open in s, outside strings and comments."""
    d, q, j = 0, None, 0
    while j < len(s):
        c = s[j]
        if q:
            if c == "\\" and q == '"':
                j += 1
            elif c == q:
                q = None
        elif c in "\"'":
            q = c
        elif c == "#":
            while j < len(s) and s[j] != "\n":
                j += 1
            continue
        elif c == "[":
            d += 1
        elif c == "]":
            d -= 1
        j += 1
    return d


def _string(tok, fail):
    if tok.startswith("'"):
        return tok[1:-1]
    out, j, body = [], 0, tok[1:-1]
    while j < len(body):
        c = body[j]
        if c == "\\":
            j += 1
            e = body[j] if j < len(body) else ""
            if e in _ESC:
                out.append(_ESC[e])
            elif e == "u" and re.fullmatch(r"[0-9A-Fa-f]{4}", body[j + 1:j + 5]):
                out.append(chr(int(body[j + 1:j + 5], 16)))
                j += 4
            else:
                fail(f"unknown escape \\{e} in a string")
        else:
            out.append(c)
        j += 1
    return "".join(out)


def _value(s, fail):
    """The value at the start of s, and the rest of s after it."""
    s = s.lstrip()
    m = re.match(r'"(?:[^"\\\n]|\\.)*"', s) or re.match(r"'[^'\n]*'", s)
    if m:
        return _string(m.group(0), fail), s[m.end():]
    if s.startswith('"""') or s.startswith("'''"):
        fail("multi-line strings are not read: write the value on one line")
    m = re.match(r"(true|false)(?![A-Za-z0-9_])", s)
    if m:
        return m.group(1) == "true", s[m.end():]
    m = re.match(r"[+-]?\d[\d_]*(?![\d.eE:A-Za-z_-])", s)
    if m:
        return int(m.group(0).replace("_", "")), s[m.end():]
    if s.startswith("["):
        items, rest = [], s[1:]
        while True:
            rest = re.sub(r"^(\s|#[^\n]*)*", "", rest)
            if rest.startswith("]"):
                return items, rest[1:]
            if not rest:
                fail("an array is not closed")
            v, rest = _value(rest, fail)
            if isinstance(v, list):
                fail("nested arrays are not read")
            items.append(v)
            rest = re.sub(r"^(\s|#[^\n]*)*", "", rest)
            if rest.startswith(","):
                rest = rest[1:]
            elif not rest.startswith("]"):
                fail("array items are separated by commas")
    if s.startswith("{"):
        fail("inline tables are not read: write a [table]")
    fail(f"a value is a string in quotes, an integer, true, false or an array: {s.strip()[:40]}")


# --- writing TOML ---------------------------------------------------------------------------------------------------

def quote(v):
    out = []
    for c in v:
        if c in ('"', "\\"):
            out.append("\\" + c)
        elif c == "\n":
            out.append("\\n")
        elif c == "\t":
            out.append("\\t")
        elif ord(c) < 0x20 or ord(c) == 0x7F:
            out.append(f"\\u{ord(c):04x}")
        else:
            out.append(c)
    return '"' + "".join(out) + '"'


def render_value(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, list):
        return "[" + ", ".join(render_value(x) for x in v) + "]"
    return quote(v)


def render(values, agents, note="", said=None):
    """xs.toml for these values: each table with every setting, the ones at "none" commented out, each with its doc.
    said: key -> the line of AGENTS.md it came from, kept as a comment when it said more than the value."""
    said = said or {}
    out = ["# xs.toml: the settings XS reads and enforces. The rules in prose stay in AGENTS.md.",
           "# `xs config` shows each value and where it comes from; `xs config check` validates this file.",
           "# An environment variable named beside a setting overrides it for one run."]
    if note:
        out.append(f"# {note}")
    out += ["", f"schema = {SCHEMA_VERSION}"]
    for table in TABLE_ORDER:
        out += ["", f"[{table}]"]
        if table in FREE_TABLES:
            out.append(f"# {FREE_TABLES[table]}")
            if not agents:
                out.append('# implementer = "claude -p --model sonnet"')
            for name, cmd in agents.items():
                key = name if _BARE.fullmatch(name) else quote(name)
                if f"agents.{name}" in said:
                    out.append(f"# AGENTS.md said: {said[f'agents.{name}']}")
                out.append(f"{key} = {quote(cmd)}")
            continue
        for key, (typ, default, choices, env, doc) in SETTINGS.items():
            t, name = key.split(".", 1)
            if t != table:
                continue
            extra = (f" ({' | '.join(choices)})" if choices else "") + (f" [env {', '.join(env)}]" if env else "")
            out.append(f"# {doc}{extra}")
            if key in said:
                out.append(f"# AGENTS.md said: {said[key]}")
            v = values.get(key, default)
            out.append(f"# {name} = <none>" if v is None else f"{name} = {render_value(v)}")
    return "\n".join(out) + "\n"


# --- AGENTS.md: where the settings were before xs.toml ---------------------------------------------------------------

# the patterns xs has always read, kept as they were so an older AGENTS.md reads the same
LEGACY = {
    "work.wip_limit": (r"WIP limit:\s*(\d+)", re.I, int),
    "specs.approval": (r"^- Spec approval:\s*(owner|none)\b", re.M | re.I, str.lower),
    "adrs.max": (r"^- ADRs:\s*at most\s*(\d+)", re.M | re.I, int),
    "decisions.by": (r"^[-*\s]*Decisions:\s*(owner|forum)\b", re.M | re.I, str.lower),
    "land.merge_train": (r"^- Merge train:\s*(local|github|gitlab)\b", re.M, str),
    "design.tool": (r"^[-*\s]*Design tool:[ \t]*(.+?)[ \t]*$", re.M, str),
    "design.check": (r"^[-*\s]*Design check:[ \t]*(.+?)[ \t]*$", re.M, str),
    "design.asks_person": (r"^[-*\s]*Asks a person:[ \t]*(.+?)[ \t]*$", re.M, str),
    "metrics.thresholds": (r"^[-*\s]*Thresholds:[ \t]*(.+?)[ \t]*$", re.M, str),
}
LEGACY_AGENT = re.compile(r"^[-*\s]*Agent ([A-Za-z0-9_.-]+):[ \t]*(.*?)[ \t]*$", re.M)
# a line of AGENTS.md that only holds a setting: what migrate removes, and what check reports beside xs.toml
LEGACY_LINE = re.compile(r"^[-*]\s*(WIP limit|Spec approval|ADRs|Decisions|Merge train|Thresholds|Design tool|Design check|"
                         r"Asks a person|Agent [A-Za-z0-9_.-]+):.*$", re.M)


def _placeholder(v):
    """A template value never filled: <none | ...>, or none itself."""
    return not v or v.startswith("<") or v.lower() in ("none", "none yet")


def _first_command(rest):
    tick = re.search(r"`([^`\n]+)`", rest)  # a line may add prose and other commands after the first backticked one
    return tick.group(1) if tick else rest


def legacy(text, said=None):
    """The settings an AGENTS.md states, in the lines xs read before xs.toml: (values, agents). said, a dict, receives
    for each setting the whole line it came from, when that line says more than the value (prose a person wrote)."""
    values = {}
    said = {} if said is None else said

    def keep(key, m, value):
        line = text[text.rfind("\n", 0, m.start(1)) + 1:].split("\n", 1)[0].strip()
        bare = re.sub(r"[`\s]", "", line.split(":", 1)[1]) if ":" in line else ""
        if bare != re.sub(r"[`\s]", "", render_value(value) if not isinstance(value, str) else value):
            said[key] = line
    for key, (pat, flags, conv) in LEGACY.items():
        m = re.search(pat, text, flags)
        if not m:
            continue
        raw = m.group(1).strip()
        if SETTINGS[key][0] == "list":
            if _placeholder(raw):
                continue
            items = re.findall(r'"([^"]+)"', raw) if key == "metrics.thresholds" and '"' in raw else re.split(r"\s*,\s*", raw)
            values[key] = [x.strip().strip("`") for x in items if x.strip()]
            keep(key, m, ", ".join(values[key]))
        elif SETTINGS[key][0] == "str" and SETTINGS[key][2] is None:
            if _placeholder(raw):
                continue
            values[key] = re.sub(r"\s*\(.*\)$", "", _first_command(raw)) if key == "design.tool" else _first_command(raw)
            keep(key, m, values[key])
        else:
            values[key] = conv(raw)
            keep(key, m, raw)
    agents = {}
    for m in LEGACY_AGENT.finditer(text):
        name, rest = m.group(1), m.group(2)
        if name not in agents and not _placeholder(rest.strip()):
            agents[name] = _first_command(rest)
            keep(f"agents.{name}", m, agents[name])
    return values, agents


# --- the config -----------------------------------------------------------------------------------------------------

def _typed(key, v, where):
    typ, _, choices, _, _ = SETTINGS[key]
    ok = {"int": isinstance(v, int) and not isinstance(v, bool), "str": isinstance(v, str), "bool": isinstance(v, bool),
          "list": isinstance(v, list) and all(isinstance(x, str) for x in v)}[typ]
    if not ok:
        raise ConfigError(f"{where}: {key} is a{'n' if typ == 'int' else ''} {typ}{' of strings' if typ == 'list' else ''}, "
                          f"not {render_value(v) if isinstance(v, (int, str, list)) else v!r}")
    if choices and v not in choices:
        raise ConfigError(f"{where}: {key} is one of {', '.join(choices)}, not {v!r}")
    if typ == "int" and v < 0:
        raise ConfigError(f"{where}: {key} is not negative")


def from_file(data, where=FILE):
    """Validate a parsed xs.toml: (values, agents). Raises ConfigError naming the first problem."""
    version = data.get("schema")
    if version is None:
        raise ConfigError(f"{where}: no schema = {SCHEMA_VERSION} line")
    if version != SCHEMA_VERSION:
        raise ConfigError(f"{where}: schema {version!r}; this xs reads schema {SCHEMA_VERSION}: update xs")
    tables = {k.split(".")[0] for k in SETTINGS} | set(FREE_TABLES)
    values, agents = {}, {}
    for t, body in data.items():
        if t == "schema":
            continue
        if not isinstance(body, dict):
            raise ConfigError(f"{where}: {t} = ... outside any table: only schema sits at the top")
        if t not in tables:
            raise ConfigError(f"{where}: unknown table [{t}]; the tables are {', '.join(TABLE_ORDER)}")
        for k, v in body.items():
            if t == "agents":
                if not isinstance(v, str) or not v.strip():
                    raise ConfigError(f"{where}: agents.{k} is the agent's command, a string")
                agents[k] = v
                continue
            key = f"{t}.{k}"
            if key not in SETTINGS:
                near = [s.split(".", 1)[1] for s in SETTINGS if s.startswith(t + ".")]
                raise ConfigError(f"{where}: unknown key {key}; [{t}] has {', '.join(near)}")
            _typed(key, v, where)
            values[key] = v
    return values, agents


class Config:
    def __init__(self, root="."):
        self.root = root
        self.path = os.path.join(root, FILE)
        self.agents_md = os.path.join(root, "AGENTS.md")
        self.values, self.agents, self.sources = {}, {}, {}
        if os.path.isfile(self.path):
            self.origin = FILE
            self.values, self.agents = from_file(parse_toml(open(self.path, encoding="utf-8").read(), self.path), self.path)
        elif os.path.isfile(self.agents_md):
            self.origin = "AGENTS.md"
            self.values, self.agents = legacy(open(self.agents_md, encoding="utf-8").read())
        else:
            self.origin = None
        for k in self.values:
            self.sources[k] = self.origin

    def env_of(self, key):
        for e in SETTINGS[key][3]:
            if os.environ.get(e):
                return e
        return None

    def get(self, key):
        if key.startswith("agents."):
            return self.agents.get(key.split(".", 1)[1])
        if key not in SETTINGS:
            raise ConfigError(f"unknown setting {key}: xs config lists them")
        e = self.env_of(key)
        if e:
            v = os.environ[e]
            return {"int": int, "bool": lambda x: x.lower() in ("1", "true", "yes"), "list": lambda x: x.split(","),
                    "str": str}[SETTINGS[key][0]](v)
        return self.values.get(key, SETTINGS[key][1])

    def source(self, key):
        if key.startswith("agents."):
            return self.origin if key.split(".", 1)[1] in self.agents else None
        e = self.env_of(key)
        return f"env {e}" if e else self.sources.get(key, "default")

    def rows(self):
        """(key, value, source) for every setting and every agent."""
        out = [(k, self.get(k), self.source(k)) for k in SETTINGS]
        return out + [(f"agents.{n}", c, self.origin) for n, c in self.agents.items()]

    def leftover_lines(self):
        """With xs.toml, the settings lines of AGENTS.md that are now ignored."""
        if self.origin != FILE or not os.path.isfile(self.agents_md):
            return []
        return [m.group(0) for m in LEGACY_LINE.finditer(open(self.agents_md, encoding="utf-8").read())]


def show(value):
    if value is None:
        return "none"
    if isinstance(value, list):
        return ", ".join(value) if value else "none"
    if isinstance(value, bool):
        return "true" if value else "false"
    return str(value) if value != "" else '""'


def as_json(cfg):
    return json.dumps({"file": cfg.origin, "schema": SCHEMA_VERSION,
                       "settings": {k: {"value": v, "source": s} for k, v, s in cfg.rows()}}, indent=2)


def strip_agents_md(text):
    """AGENTS.md without its settings lines; a section left with no bullet says where its settings went."""
    out = LEGACY_LINE.sub("", text)
    out = re.sub(r"\n{3,}", "\n\n", out)
    pointer = "The values are in `xs.toml` (`xs config` shows them, `xs config check` validates them)."
    for sec in ("Limits", "Agents", "Design tool"):
        m = re.search(rf"^## {sec}\n(.*?)(?=^## |\Z)", out, re.M | re.S)
        if m and not re.search(r"^[-*] ", m.group(1), re.M) and pointer not in m.group(1):
            body = m.group(1).rstrip("\n")
            out = out[:m.start(1)] + (body + "\n\n" if body.strip() else "") + pointer + "\n\n" + out[m.end(1):]
    return re.sub(r"\n{3,}", "\n\n", out).rstrip("\n") + "\n"


def legacy_has_settings(cfg):
    """An older AGENTS.md that states at least one setting: the projects the migration note is for."""
    return bool(cfg.values or cfg.agents)
