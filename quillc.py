"""
quillc - the Quill compiler.

    source (.q) --lex--> tokens --parse--> AST --analyze--> diagnostics
                                             \\--optimize--> smaller AST --serialize--> .qc

* analyze()   static checks: undefined variables, wrong argument counts, unreachable code,
              unused variables, break/continue/return in the wrong place, constant division by zero ...
* optimize()  constant folding, dead-code removal, constant-condition simplification
* dump_qc()/load_qc()   the compiled file format (.qc): magic header + zlib-compressed JSON
* run_qc()    execute a compiled program (no lexing/parsing needed)
* disassemble()  readable stack-code listing of a program (for inspection)
* build_standalone()  wrap a compiled program into a stand-alone .exe with PyInstaller
"""
import base64
import datetime
import hashlib
import json
import os
import shutil
import subprocess
import sys
import zlib

import quill
from quill import QuillError, Interpreter, Parser, lex

COMPILER_VERSION = "2.5"
LANGUAGE_VERSION = "1.0"
IR_FORMAT = 1
MAGIC = b"QUILLC1\n"

TAGS = {"let", "assign", "expr", "if", "while", "for", "return", "break", "continue",
        "lit", "var", "list", "dict", "fn", "call", "index", "neg", "not", "and", "or", "bin"}
TERMINATORS = ("return", "break", "continue")


class CompileError(Exception):
    pass


# =============================================================================
# helpers
# =============================================================================

def parse_source(src):
    """-> AST (list of statement tuples). Raises QuillError on syntax errors."""
    return Parser(lex(src)).program()


def count_nodes(n):
    if isinstance(n, tuple) and n and isinstance(n[0], str) and n[0] in TAGS:
        return 1 + sum(count_nodes(c) for c in n[1:])
    if isinstance(n, (list, tuple)):
        return sum(count_nodes(c) for c in n)
    return 0


def count_tag(n, tag):
    if isinstance(n, tuple) and n and isinstance(n[0], str) and n[0] in TAGS:
        return (1 if n[0] == tag else 0) + sum(count_tag(c, tag) for c in n[1:])
    if isinstance(n, (list, tuple)):
        return sum(count_tag(c, tag) for c in n)
    return 0


def _builtin_names():
    return set(Interpreter().globals.vars)


# =============================================================================
# static analysis
# =============================================================================

class _Info:
    def __init__(self, kind, line, params=None):
        self.kind, self.line, self.params = kind, line, params
        self.used = False


class _Scope:
    def __init__(self, parent, kind):
        self.parent, self.kind = parent, kind            # kind: global | fn | block
        self.decl = {}                                   # name -> _Info (everything declared here)
        self.defined = set()                             # names whose declaration already executed
        self.fn_depth = (parent.fn_depth if parent else 0) + (1 if kind == "fn" else 0)


class Analyzer:
    def __init__(self, extra=None):
        self.diags = []                                  # (severity, line, message)
        self.builtins = _builtin_names() | set(extra or ())     # extra: names the host (Quill OS) adds
        self.line = 0
        self.loop_depth = 0

    def err(self, msg, line=None):
        self.diags.append(("error", line or self.line, msg))

    def warn(self, msg, line=None):
        self.diags.append(("warning", line or self.line, msg))

    # ---- scopes ---------------------------------------------------------------
    def predeclare(self, stmts, scope):
        for st in stmts:
            if st[0] == "let":
                info = _Info("fn" if st[3][0] == "fn" else "let", st[1],
                             st[3][2] if st[3][0] == "fn" else None)
                if st[2] in scope.decl:
                    scope.decl[st[2]].params = None        # declared twice: arity unknown
                else:
                    scope.decl[st[2]] = info

    def resolve(self, name, scope):
        s = scope
        while s:
            if name in s.decl:
                return s, s.decl[name]
            s = s.parent
        return None, None

    def use(self, name, scope):
        s, info = self.resolve(name, scope)
        if info is None:
            if name not in self.builtins:
                self.err(f"undefined variable '{name}'")
            return None
        info.used = True
        if name not in s.defined and scope.fn_depth <= s.fn_depth:
            self.warn(f"'{name}' is used before it is defined")
        return info

    # ---- statements -----------------------------------------------------------
    def block(self, stmts, scope):
        self.predeclare(stmts, scope)
        terminated = False
        for st in stmts:
            if terminated:
                self.warn("unreachable code", st[1])
                break
            self.stmt(st, scope)
            if st[0] in TERMINATORS:
                terminated = True
        for name, info in scope.decl.items():
            if (scope.kind != "global" and info.kind == "let" and not info.used
                    and not name.startswith("_")):
                self.warn(f"variable '{name}' is never used", info.line)

    def stmt(self, st, scope):
        tag, self.line = st[0], st[1]
        if tag == "let":
            self.expr(st[3], scope)
            name = st[2]
            if name in scope.defined:
                self.warn(f"'{name}' is already declared in this scope")
            elif name in self.builtins and scope.kind != "global":
                self.warn(f"'{name}' shadows a built-in")
            elif name in self.builtins:
                self.warn(f"'{name}' replaces a built-in")
            scope.defined.add(name)
        elif tag == "assign":
            target = st[2]
            if target[0] == "var":
                s, info = self.resolve(target[1], scope)
                if info is None:
                    self.err(f"assignment to undeclared variable '{target[1]}' (declare it with let)")
                else:
                    info.params = None                    # reassigned: arity no longer known
            else:
                self.expr(target, scope)
            self.expr(st[3], scope)
        elif tag == "expr":
            self.expr(st[2], scope)
        elif tag == "if":
            self.expr(st[2], scope)
            self.block(st[3], _Scope(scope, "block"))
            if st[4] is not None:
                self.block(st[4], _Scope(scope, "block"))
        elif tag == "while":
            self.expr(st[2], scope)
            self.loop_depth += 1
            self.block(st[3], _Scope(scope, "block"))
            self.loop_depth -= 1
        elif tag == "for":
            self.expr(st[3], scope)
            inner = _Scope(scope, "block")
            inner.decl[st[2]] = _Info("for", st[1])
            inner.decl[st[2]].used = True
            inner.defined.add(st[2])
            self.loop_depth += 1
            self.block(st[4], inner)
            self.loop_depth -= 1
        elif tag == "return":
            if scope.fn_depth == 0:
                self.err("'return' outside of a function")
            if st[2] is not None:
                self.expr(st[2], scope)
        elif tag in ("break", "continue"):
            if self.loop_depth == 0:
                self.err(f"'{tag}' outside of a loop")

    # ---- expressions ----------------------------------------------------------
    def expr(self, n, scope):
        tag = n[0]
        if tag == "lit":
            return
        if tag == "var":
            self.use(n[1], scope)
        elif tag == "list":
            for x in n[1]:
                self.expr(x, scope)
        elif tag == "dict":
            for k, v in n[1]:
                self.expr(k, scope)
                self.expr(v, scope)
        elif tag == "fn":
            inner = _Scope(scope, "fn")
            for p in n[2]:
                inner.decl[p] = _Info("param", self.line)
                inner.decl[p].used = True
                inner.defined.add(p)
            saved, self.loop_depth = self.loop_depth, 0
            self.block(n[3], inner)
            self.loop_depth = saved
        elif tag == "call":
            self.expr(n[1], scope)
            for a in n[2]:
                self.expr(a, scope)
            if n[1][0] == "var":
                s, info = self.resolve(n[1][1], scope)
                if info is not None and info.params is not None and len(n[2]) != len(info.params):
                    self.err(f"function '{n[1][1]}' expects {len(info.params)} argument(s), got {len(n[2])}")
        elif tag == "index":
            self.expr(n[1], scope)
            self.expr(n[2], scope)
        elif tag in ("neg", "not"):
            self.expr(n[1], scope)
        elif tag in ("and", "or"):
            self.expr(n[1], scope)
            self.expr(n[2], scope)
        elif tag == "bin":
            self.expr(n[2], scope)
            self.expr(n[3], scope)
            if n[1] in ("/", "%") and n[3][0] == "lit" and not isinstance(n[3][1], bool) \
                    and isinstance(n[3][1], (int, float)) and n[3][1] == 0:
                self.warn("division by zero" if n[1] == "/" else "modulo by zero")


def analyze(ast, extra=None):
    a = Analyzer(extra)
    g = _Scope(None, "global")
    a.block(ast, g)
    return sorted(a.diags, key=lambda d: (d[1], d[0] != "error"))


# =============================================================================
# optimizer
# =============================================================================

class Optimizer:
    def __init__(self):
        self.interp = Interpreter()
        self.folded = 0
        self.dead = 0
        self.simplified = 0

    def lit(self, v):
        return ("lit", v)

    def fold(self, n):
        try:
            v = self.interp.e_bin(n, None)
        except Exception:
            return n
        if isinstance(v, str) and len(v) > 1000:
            return n
        if isinstance(v, int) and not isinstance(v, bool) and v.bit_length() > 4096:
            return n
        if isinstance(v, float) and (v != v or v in (float("inf"), float("-inf"))):
            return n
        self.folded += 1
        return ("lit", v)

    def expr(self, n):
        tag = n[0]
        if tag in ("lit", "var"):
            return n
        if tag == "list":
            return ("list", [self.expr(x) for x in n[1]])
        if tag == "dict":
            return ("dict", [(self.expr(k), self.expr(v)) for k, v in n[1]])
        if tag == "fn":
            return ("fn", n[1], n[2], self.block(n[3]))
        if tag == "call":
            return ("call", self.expr(n[1]), [self.expr(a) for a in n[2]])
        if tag == "index":
            return ("index", self.expr(n[1]), self.expr(n[2]))
        if tag == "neg":
            e = self.expr(n[1])
            if e[0] == "lit" and isinstance(e[1], (int, float)):
                self.folded += 1
                return ("lit", -e[1])
            return ("neg", e)
        if tag == "not":
            e = self.expr(n[1])
            if e[0] == "lit":
                self.folded += 1
                return ("lit", not e[1])
            return ("not", e)
        if tag in ("and", "or"):
            a, b = self.expr(n[1]), self.expr(n[2])
            if a[0] == "lit":
                self.simplified += 1
                if tag == "and":
                    return b if a[1] else a
                return a if a[1] else b
            return (tag, a, b)
        if tag == "bin":
            a, b = self.expr(n[2]), self.expr(n[3])
            node = ("bin", n[1], a, b)
            if a[0] == "lit" and b[0] == "lit":
                return self.fold(node)
            return node
        return n

    def block(self, stmts):
        out = []
        for st in stmts:
            new = self.stmt(st)
            if new is None:
                continue
            out.append(new)
            if new[0] in TERMINATORS:          # everything after is unreachable (counted by optimize())
                break
        return out

    def stmt(self, st):
        tag = st[0]
        if tag == "let":
            return ("let", st[1], st[2], self.expr(st[3]))
        if tag == "assign":
            target = st[2]
            if target[0] == "index":
                target = ("index", self.expr(target[1]), self.expr(target[2]))
            return ("assign", st[1], target, self.expr(st[3]))
        if tag == "expr":
            e = self.expr(st[2])
            if e[0] == "lit":                               # a bare literal does nothing
                self.dead += 1
                return None
            return ("expr", st[1], e)
        if tag == "if":
            cond = self.expr(st[2])
            then = self.block(st[3])
            els = self.block(st[4]) if st[4] is not None else None
            if cond[0] == "lit":
                self.simplified += 1
                if cond[1]:
                    return ("if", st[1], ("lit", True), then, None)
                if els is None:
                    self.dead += 1
                    return None
                return ("if", st[1], ("lit", True), els, None)
            return ("if", st[1], cond, then, els)
        if tag == "while":
            cond = self.expr(st[2])
            if cond[0] == "lit" and not cond[1]:
                self.dead += 1
                return None
            return ("while", st[1], cond, self.block(st[3]))
        if tag == "for":
            return ("for", st[1], st[2], self.expr(st[3]), self.block(st[4]))
        if tag == "return":
            return ("return", st[1], None if st[2] is None else self.expr(st[2]))
        return st


def _dead_after_terminator(stmts):
    """Statements in one block that follow a return/break/continue (never executed)."""
    for i, st in enumerate(stmts):
        if st[0] in TERMINATORS:
            return len(stmts) - i - 1
    return 0


def _count_dead(n):
    """Total unreachable statements anywhere inside n."""
    total = 0
    if isinstance(n, list) and n and isinstance(n[0], tuple) and n[0] and isinstance(n[0][0], str) and n[0][0] in TAGS:
        total += _dead_after_terminator(n)
    if isinstance(n, (list, tuple)):
        for c in n:
            total += _count_dead(c)
    return total


def optimize(ast):
    """-> (new_ast, stats)"""
    before = count_nodes(ast)
    dead_before = _count_dead(ast)
    o = Optimizer()
    new = o.block(ast)
    after = count_nodes(new)
    stats = {"nodes_before": before, "nodes_after": after, "folded": o.folded,
             "simplified": o.simplified, "dead": dead_before + o.dead}
    return new, stats


# =============================================================================
# the compiled file (.qc)
# =============================================================================

def _jsonable(n):
    if isinstance(n, (tuple, list)):
        return [_jsonable(c) for c in n]
    return n


def compile_source(src, filename="<input>", optimize_on=True, force=False, extra=None):
    """Full pipeline. Never raises for user mistakes or internal problems.

    Returns dict: ok, ast, stats, diagnostics, meta, fatal.
      fatal = True when the program can't be compiled at all (syntax error / internal error);
              such problems cannot be overridden with force.  Semantic errors (undefined variable,
              wrong argument count ...) can be, with force=True.
    """
    result = {"ok": False, "ast": None, "stats": None, "diagnostics": [], "meta": None, "fatal": False}
    try:
        ast = parse_source(src)
    except QuillError as e:
        result["diagnostics"].append(("error", e.line or 0, e.msg))
        result["fatal"] = True
        return result
    except RecursionError:
        result["diagnostics"].append(("error", 0, "the program is nested too deeply to compile"))
        result["fatal"] = True
        return result
    except Exception as e:                                   # pragma: no cover - defensive
        result["diagnostics"].append(("error", 0, f"internal compiler error while reading the source: {e}"))
        result["fatal"] = True
        return result
    try:
        diags = analyze(ast, extra)
    except RecursionError:
        diags = [("warning", 0, "the program is nested too deeply to check completely")]
    except Exception as e:                                   # pragma: no cover - defensive
        diags = [("warning", 0, f"the checker stopped early ({type(e).__name__}: {e})")]
    result["diagnostics"] = diags
    if any(d[0] == "error" for d in diags) and not force:
        return result
    try:
        stats = {"nodes_before": count_nodes(ast), "nodes_after": count_nodes(ast),
                 "folded": 0, "simplified": 0, "dead": 0}
        if optimize_on:
            try:
                ast, stats = optimize(ast)
            except RecursionError:
                result["diagnostics"].append(("warning", 0, "too deeply nested to optimize; compiled without optimizing"))
                optimize_on = False
        stats["functions"] = count_tag(ast, "fn")
        stats["statements"] = sum(count_tag(ast, t) for t in ("let", "assign", "expr", "if", "while", "for",
                                                              "return", "break", "continue"))
    except RecursionError:
        result["diagnostics"].append(("error", 0, "the program is nested too deeply to compile"))
        result["fatal"] = True
        return result
    result.update(
        ok=True, ast=ast, stats=stats,
        meta={"format": IR_FORMAT, "compiler": COMPILER_VERSION, "language": LANGUAGE_VERSION,
              "source": os.path.basename(filename), "optimized": bool(optimize_on),
              "sha256": hashlib.sha256(src.encode("utf-8")).hexdigest(),
              "created": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")})
    return result


def dumps_qc(ast, meta, stats):
    payload = json.dumps({"meta": meta, "stats": stats, "ast": _jsonable(ast)},
                         separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    return MAGIC + zlib.compress(payload, 9)


def loads_qc(data):
    if not data.startswith(MAGIC):
        raise CompileError("not a Quill compiled file (bad header)")
    try:
        obj = json.loads(zlib.decompress(data[len(MAGIC):]).decode("utf-8"))
    except Exception:
        raise CompileError("compiled file is damaged")
    meta = obj.get("meta", {})
    if meta.get("format", 0) > IR_FORMAT:
        raise CompileError(f"compiled with a newer compiler (format {meta.get('format')}); "
                           f"this compiler reads format {IR_FORMAT}")
    return meta, obj["ast"], obj.get("stats", {})


def dump_qc(path, ast, meta, stats):
    data = dumps_qc(ast, meta, stats)
    with open(path, "wb") as f:
        f.write(data)
    return len(data)


def load_qc(path):
    with open(path, "rb") as f:
        return loads_qc(f.read())


def is_qc(path):
    try:
        with open(path, "rb") as f:
            return f.read(len(MAGIC)) == MAGIC
    except OSError:
        return False


def run_ast(interp, ast):
    """Execute an AST (from a .qc) the same way run_source executes source."""
    return quill.guarded(interp, lambda: interp.block(ast, interp.globals))


def run_qc(interp, path):
    meta, ast, _ = load_qc(path)
    return run_ast(interp, ast)


# =============================================================================
# disassembler: readable stack-code view (for inspection - programs run from the tree)
# =============================================================================

class _Dis:
    def __init__(self):
        self.lines = []
        self.n = 0

    def label(self):
        self.n += 1
        return f"L{self.n}"

    def emit(self, op, arg="", line=None, depth=0):
        ln = f"{line:04d}" if line is not None else "    "
        self.lines.append(f"{ln}  {'  ' * depth}{op:<14}{arg}".rstrip())

    def mark(self, lab, depth):
        self.lines.append(f"      {'  ' * depth}{lab}:")

    def stmts(self, stmts, depth):
        for st in stmts:
            self.stmt(st, depth)

    def stmt(self, st, d):
        tag, line = st[0], st[1] if len(st) > 1 else None
        if tag == "let":
            self.expr(st[3], d, line)
            self.emit("DEFINE", st[2], line, d)
        elif tag == "assign":
            t = st[2]
            if t[0] == "var":
                self.expr(st[3], d, line)
                self.emit("STORE", t[1], line, d)
            else:
                self.expr(t[1], d, line)
                self.expr(t[2], d, line)
                self.expr(st[3], d, line)
                self.emit("STORE_INDEX", "", line, d)
        elif tag == "expr":
            self.expr(st[2], d, line)
            self.emit("POP", "", line, d)
        elif tag == "if":
            lelse, lend = self.label(), self.label()
            self.expr(st[2], d, line)
            self.emit("JUMP_IF_FALSE", lelse, line, d)
            self.stmts(st[3], d + 1)
            if st[4] is not None:
                self.emit("JUMP", lend, None, d)
            self.mark(lelse, d)
            if st[4] is not None:
                self.stmts(st[4], d + 1)
                self.mark(lend, d)
        elif tag == "while":
            ltop, lend = self.label(), self.label()
            self.mark(ltop, d)
            self.expr(st[2], d, line)
            self.emit("JUMP_IF_FALSE", lend, line, d)
            self.stmts(st[3], d + 1)
            self.emit("JUMP", ltop, None, d)
            self.mark(lend, d)
        elif tag == "for":
            ltop, lend = self.label(), self.label()
            self.expr(st[3], d, line)
            self.emit("GET_ITER", "", line, d)
            self.mark(ltop, d)
            self.emit("FOR_ITER", f"{st[2]}, {lend}", line, d)
            self.stmts(st[4], d + 1)
            self.emit("JUMP", ltop, None, d)
            self.mark(lend, d)
        elif tag == "return":
            if st[2] is None:
                self.emit("LOAD_CONST", "nil", line, d)
            else:
                self.expr(st[2], d, line)
            self.emit("RETURN", "", line, d)
        elif tag == "break":
            self.emit("BREAK", "", line, d)
        elif tag == "continue":
            self.emit("CONTINUE", "", line, d)

    def expr(self, n, d, line):
        tag = n[0]
        if tag == "lit":
            v = n[1]
            self.emit("LOAD_CONST", "nil" if v is None else ("true" if v is True else "false" if v is False
                                                             else json.dumps(v, ensure_ascii=False)), line, d)
        elif tag == "var":
            self.emit("LOAD_VAR", n[1], line, d)
        elif tag == "list":
            for x in n[1]:
                self.expr(x, d, line)
            self.emit("MAKE_LIST", str(len(n[1])), line, d)
        elif tag == "dict":
            for k, v in n[1]:
                self.expr(k, d, line)
                self.expr(v, d, line)
            self.emit("MAKE_DICT", str(len(n[1])), line, d)
        elif tag == "fn":
            self.emit("MAKE_FUNCTION", f"{n[1] or '<anonymous>'}({', '.join(n[2])})", line, d)
            self.stmts(n[3], d + 2)
            self.emit("END_FUNCTION", "", None, d)
        elif tag == "call":
            self.expr(n[1], d, line)
            for a in n[2]:
                self.expr(a, d, line)
            self.emit("CALL", str(len(n[2])), line, d)
        elif tag == "index":
            self.expr(n[1], d, line)
            self.expr(n[2], d, line)
            self.emit("INDEX", "", line, d)
        elif tag == "neg":
            self.expr(n[1], d, line)
            self.emit("NEG", "", line, d)
        elif tag == "not":
            self.expr(n[1], d, line)
            self.emit("NOT", "", line, d)
        elif tag in ("and", "or"):
            lend = self.label()
            self.expr(n[1], d, line)
            self.emit("JUMP_IF_FALSE_KEEP" if tag == "and" else "JUMP_IF_TRUE_KEEP", lend, line, d)
            self.emit("POP", "", line, d)
            self.expr(n[2], d, line)
            self.mark(lend, d)
        elif tag == "bin":
            self.expr(n[2], d, line)
            self.expr(n[3], d, line)
            self.emit("BINARY", n[1], line, d)


def disassemble(ast):
    d = _Dis()
    d.stmts(ast, 0)
    d.emit("HALT", "", None, 0)
    return d.lines


def token_table(src):
    return [f"{t[2]:>5}  {t[0] if t[0] in ('num', 'str', 'id', 'eof') else 'keyword/op':<12} "
            f"{'' if t[0] == 'eof' else repr(t[1])}" for t in lex(src)]


# =============================================================================
# stand-alone executables (needs Python + PyInstaller on the building machine)
# =============================================================================

STUB = '''\
# Auto-generated by Quill Compiler: stand-alone launcher for a compiled Quill program.
import os
import sys
import threading

import quill
import quillc


def resource(name):
    base = getattr(sys, "_MEIPASS", os.path.dirname(os.path.abspath(__file__)))
    return os.path.join(base, name)


def own_console():
    if os.name != "nt":
        return False
    try:
        import ctypes
        pids = (ctypes.c_uint * 8)()
        n = ctypes.windll.kernel32.GetConsoleProcessList(pids, 8)
        return n <= (2 if getattr(sys, "frozen", False) else 1)
    except Exception:
        return False


def main():
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(errors="replace")
        except Exception:
            pass
    interp = quill.Interpreter()
    code = quillc.run_qc(interp, resource("program.qc"))
    if own_console():
        try:
            input("\\nPress Enter to close . . . ")
        except EOFError:
            pass
    return code


if __name__ == "__main__":
    sys.setrecursionlimit(200000)
    threading.stack_size(128 * 1024 * 1024)
    out = []
    t = threading.Thread(target=lambda: out.append(main()), daemon=True)
    t.start()
    t.join()
    sys.exit(out[0] if out else 1)
'''


def runtime_sources_dir():
    """Folder holding quill.py / quill_ui.py / quillc.py as real source files."""
    if getattr(sys, "frozen", False):
        return os.path.join(getattr(sys, "_MEIPASS", ""), "runtime_src")
    return os.path.dirname(os.path.abspath(__file__))


def find_python():
    if not getattr(sys, "frozen", False):
        return [sys.executable]
    for name in ("py", "python", "python3"):
        p = shutil.which(name)
        if p:
            return [p] + (["-3"] if name == "py" else [])
    return None


def build_standalone(qc_path, name, icon=None, workdir=None, dry_run=False):
    """Create name.exe from a compiled program. Returns (ok, message, command_list)."""
    workdir = os.path.abspath(workdir or os.path.join(os.getcwd(), f"build_{name}"))
    stub = os.path.join(workdir, f"{name}_main.py")
    py = find_python()
    dist = os.path.abspath(os.path.join(os.getcwd(), "dist"))
    cmd = (py or ["python"]) + ["-m", "PyInstaller", "--onefile", "--console", "--clean", "--noconfirm",
                                "--name", name, "--paths", workdir,
                                "--hidden-import", "quill", "--hidden-import", "quill_ui",
                                "--hidden-import", "quillc",
                                "--add-data", os.path.join(workdir, "program.qc") + os.pathsep + ".",
                                "--distpath", dist, "--workpath", os.path.join(workdir, "work"),
                                "--specpath", workdir]
    if icon and os.path.isfile(icon):
        cmd += ["--icon", os.path.abspath(icon)]
    cmd.append(stub)
    if dry_run:
        return True, "dry run: nothing was built", cmd
    os.makedirs(workdir, exist_ok=True)
    src_dir = runtime_sources_dir()
    for mod in ("quill.py", "quill_ui.py", "quillc.py"):
        shutil.copy(os.path.join(src_dir, mod), os.path.join(workdir, mod))
    with open(stub, "w", encoding="utf-8") as f:
        f.write(STUB)
    if os.path.abspath(qc_path) != os.path.join(workdir, "program.qc"):
        shutil.copy(qc_path, os.path.join(workdir, "program.qc"))
    if py is None:
        return False, "Python was not found on this PC. Install Python (python.org), then try again.", cmd
    probe = subprocess.run(py + ["-m", "PyInstaller", "--version"], capture_output=True, text=True)
    if probe.returncode != 0:
        return False, ("PyInstaller is not installed. Run:  " + " ".join(py) +
                       " -m pip install pyinstaller   and then try again."), cmd
    proc = subprocess.run(cmd, capture_output=True, text=True)
    exe = os.path.join(dist, name + (".exe" if os.name == "nt" else ""))
    if proc.returncode != 0 or not os.path.isfile(exe):
        tail = "\n".join((proc.stderr or proc.stdout or "").strip().splitlines()[-8:])
        return False, "PyInstaller failed:\n" + tail, cmd
    return True, exe, cmd
