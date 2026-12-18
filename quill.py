#!/usr/bin/env python3
"""
Quill - a small, dynamically typed, expression-friendly programming language.

Usage:
    python3 quill.py program.q     run a file
    python3 quill.py               start the REPL

Pipeline: source -> lex() -> Parser -> AST (tuples) -> Interpreter
"""
import re
import sys
import math
import time
import threading

try:                      # console UI primitives (ui_* builtins); optional
    import quill_ui
except ImportError:       # pragma: no cover
    quill_ui = None

# ----------------------------------------------------------------------------
# Errors
# ----------------------------------------------------------------------------

class QuillError(Exception):
    def __init__(self, msg, line=None):
        super().__init__(msg)
        self.msg, self.line = msg, line


class ReturnEx(Exception):
    def __init__(self, value):
        self.value = value


class BreakEx(Exception):
    pass


class ContinueEx(Exception):
    pass


# ----------------------------------------------------------------------------
# Lexer
# ----------------------------------------------------------------------------

KEYWORDS = {"let", "fn", "if", "else", "while", "for", "in", "return",
            "break", "continue", "true", "false", "nil", "and", "or", "not"}

TOKEN_RE = re.compile(r'''
    (?P<skip>[ \t\r]+|\#[^\n]*)
  | (?P<nl>\n)
  | (?P<num>\d+(?:\.\d+)?)
  | (?P<str>"(?:\\.|[^"\\])*")
  | (?P<id>[A-Za-z_]\w*)
  | (?P<op>\*\*|==|!=|<=|>=|\+=|-=|\*=|/=|[-+*/%<>=(){}\[\],;:])
''', re.X | re.S)

ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "0": "\0"}


def unescape(s):
    return re.sub(r"\\(.)", lambda m: ESCAPES.get(m.group(1), m.group(1)), s, flags=re.S)


def lex(src):
    toks, pos, line = [], 0, 1
    while pos < len(src):
        m = TOKEN_RE.match(src, pos)
        if not m:
            raise QuillError(f"unexpected character {src[pos]!r}", line)
        pos, kind, text = m.end(), m.lastgroup, m.group()
        if kind == "nl":
            line += 1
        elif kind == "num":
            toks.append(("num", float(text) if "." in text else int(text), line))
        elif kind == "str":
            toks.append(("str", unescape(text[1:-1]), line))
            line += text.count("\n")
        elif kind == "id":
            toks.append((text if text in KEYWORDS else "id", text, line))
        elif kind == "op":
            toks.append((text, text, line))
    toks.append(("eof", None, line))
    return toks


# ----------------------------------------------------------------------------
# Parser (recursive descent) -> tuple-based AST
# ----------------------------------------------------------------------------

class Parser:
    def __init__(self, toks):
        self.t, self.i = toks, 0

    def peek(self):
        return self.t[self.i]

    def next(self):
        tok = self.t[self.i]
        self.i += 1
        return tok

    def check(self, kind):
        return self.t[self.i][0] == kind

    def match(self, *kinds):
        if self.t[self.i][0] in kinds:
            return self.next()
        return None

    def expect(self, kind):
        tok = self.peek()
        if tok[0] != kind:
            found = "end of input" if tok[0] == "eof" else repr(tok[1])
            raise QuillError(f"expected '{kind}' but found {found}", tok[2])
        return self.next()

    # --- statements ---------------------------------------------------------
    def program(self):
        stmts = []
        while not self.check("eof"):
            if self.match(";"):
                continue
            stmts.append(self.stmt())
        return stmts

    def block(self):
        self.expect("{")
        stmts = []
        while not self.check("}"):
            if self.check("eof"):
                raise QuillError("unterminated block, missing '}'", self.peek()[2])
            if self.match(";"):
                continue
            stmts.append(self.stmt())
        self.expect("}")
        return stmts

    def params(self):
        self.expect("(")
        names = []
        if not self.check(")"):
            names.append(self.expect("id")[1])
            while self.match(","):
                names.append(self.expect("id")[1])
        self.expect(")")
        return names

    def stmt(self):
        tok = self.peek()
        k, line = tok[0], tok[2]
        if k == "let":
            self.next()
            name = self.expect("id")[1]
            self.expect("=")
            return ("let", line, name, self.expr())
        if k == "fn" and self.t[self.i + 1][0] == "id":
            self.next()
            name = self.next()[1]
            params = self.params()
            return ("let", line, name, ("fn", name, params, self.block()))
        if k == "if":
            return self.if_stmt()
        if k == "while":
            self.next()
            cond = self.expr()
            return ("while", line, cond, self.block())
        if k == "for":
            self.next()
            var = self.expect("id")[1]
            self.expect("in")
            it = self.expr()
            return ("for", line, var, it, self.block())
        if k == "return":
            self.next()
            val = None
            nxt = self.peek()
            if not (nxt[0] in ("}", "eof", ";") or nxt[2] != line):
                val = self.expr()
            return ("return", line, val)
        if k == "break":
            self.next()
            return ("break", line)
        if k == "continue":
            self.next()
            return ("continue", line)
        e = self.expr()
        if self.match("="):
            self.check_target(e, line)
            return ("assign", line, e, self.expr())
        op = self.match("+=", "-=", "*=", "/=")
        if op:
            self.check_target(e, line)
            return ("assign", line, e, ("bin", op[0][0], e, self.expr()))
        return ("expr", line, e)

    def check_target(self, e, line):
        if e[0] not in ("var", "index"):
            raise QuillError("invalid assignment target", line)

    def if_stmt(self):
        line = self.next()[2]
        cond = self.expr()
        then = self.block()
        els = None
        if self.match("else"):
            els = [self.if_stmt()] if self.check("if") else self.block()
        return ("if", line, cond, then, els)

    # --- expressions (lowest to highest precedence) -----------------------------
    def expr(self):
        return self.or_()

    def or_(self):
        left = self.and_()
        while self.match("or"):
            left = ("or", left, self.and_())
        return left

    def and_(self):
        left = self.not_()
        while self.match("and"):
            left = ("and", left, self.not_())
        return left

    def not_(self):
        if self.match("not"):
            return ("not", self.not_())
        return self.cmp()

    def cmp(self):
        left = self.add()
        while self.peek()[0] in ("==", "!=", "<", ">", "<=", ">="):
            op = self.next()[0]
            left = ("bin", op, left, self.add())
        return left

    def add(self):
        left = self.mul()
        while self.peek()[0] in ("+", "-"):
            op = self.next()[0]
            left = ("bin", op, left, self.mul())
        return left

    def mul(self):
        left = self.unary()
        while self.peek()[0] in ("*", "/", "%"):
            op = self.next()[0]
            left = ("bin", op, left, self.unary())
        return left

    def unary(self):
        if self.match("-"):
            return ("neg", self.unary())
        return self.power()

    def power(self):
        base = self.postfix()
        if self.match("**"):
            return ("bin", "**", base, self.unary())  # right-associative
        return base

    def postfix(self):
        e = self.primary()
        while True:
            if self.check("("):
                self.next()
                args = []
                if not self.check(")"):
                    args.append(self.expr())
                    while self.match(","):
                        args.append(self.expr())
                self.expect(")")
                e = ("call", e, args)
            elif self.match("["):
                idx = self.expr()
                self.expect("]")
                e = ("index", e, idx)
            else:
                return e

    def primary(self):
        tok = self.next()
        k = tok[0]
        if k in ("num", "str"):
            return ("lit", tok[1])
        if k == "true":
            return ("lit", True)
        if k == "false":
            return ("lit", False)
        if k == "nil":
            return ("lit", None)
        if k == "id":
            return ("var", tok[1])
        if k == "(":
            e = self.expr()
            self.expect(")")
            return e
        if k == "[":
            items = []
            if not self.check("]"):
                items.append(self.expr())
                while self.match(","):
                    if self.check("]"):
                        break
                    items.append(self.expr())
            self.expect("]")
            return ("list", items)
        if k == "{":
            pairs = []
            if not self.check("}"):
                while True:
                    key = self.expr()
                    self.expect(":")
                    pairs.append((key, self.expr()))
                    if not self.match(","):
                        break
                    if self.check("}"):
                        break
            self.expect("}")
            return ("dict", pairs)
        if k == "fn":
            params = self.params()
            return ("fn", None, params, self.block())
        found = "end of input" if k == "eof" else repr(tok[1])
        raise QuillError(f"unexpected {found}", tok[2])


# ----------------------------------------------------------------------------
# Runtime values
# ----------------------------------------------------------------------------

def _sig(f):
    s = "%.12g" % f
    if "e" in s:
        mant, exp = s.split("e")
        s = mant + "e" + str(int(exp))
    return "0" if s == "-0" else s


def numfmt(v):
    """Calculator-style number text: 12 significant digits, no float noise."""
    if isinstance(v, bool) or not isinstance(v, (int, float)):
        return fmt(v, False)
    try:
        if isinstance(v, int):
            return str(v) if abs(v) < 10 ** 15 else _sig(float(v))
        if v != v:
            return "undefined"
        if v in (float("inf"), float("-inf")):
            return "overflow"
        if v.is_integer() and abs(v) < 1e15:
            return str(int(v))
        return _sig(v)
    except OverflowError:
        return "overflow"


class Function:
    def __init__(self, name, params, body, closure):
        self.name, self.params, self.body, self.closure = name, params, body, closure


class Env:
    def __init__(self, parent=None):
        self.vars, self.parent = {}, parent

    def get(self, name):
        e = self
        while e:
            if name in e.vars:
                return e.vars[name]
            e = e.parent
        raise QuillError(f"undefined variable '{name}'")

    def set(self, name, val):
        e = self
        while e:
            if name in e.vars:
                e.vars[name] = val
                return
            e = e.parent
        raise QuillError(f"cannot assign to undeclared variable '{name}' (declare it with let)")


def fmt(v, quote=True):
    if v is None:
        return "nil"
    if v is True:
        return "true"
    if v is False:
        return "false"
    if isinstance(v, str):
        return '"' + v.replace('"', '\\"') + '"' if quote else v
    if isinstance(v, float):
        return str(int(v)) if v.is_integer() and abs(v) < 1e15 else repr(v)
    if isinstance(v, list):
        return "[" + ", ".join(fmt(x) for x in v) + "]"
    if isinstance(v, dict):
        return "{" + ", ".join(f"{fmt(k)}: {fmt(x)}" for k, x in v.items()) + "}"
    if isinstance(v, Function):
        return f"<fn {v.name or 'anonymous'}>"
    if callable(v):
        return "<builtin>"
    return str(v)


def type_of(v):
    if v is None:
        return "nil"
    if isinstance(v, bool):
        return "bool"
    if isinstance(v, (int, float)):
        return "number"
    if isinstance(v, str):
        return "string"
    if isinstance(v, list):
        return "list"
    if isinstance(v, dict):
        return "dict"
    return "function"


# ----------------------------------------------------------------------------
# Interpreter
# ----------------------------------------------------------------------------

MAX_DEPTH = 2500


HEARTBEAT_EVERY = 2000      # statements between two heartbeat calls (cheap: one counter per statement)


class Interpreter:
    def __init__(self):
        self.globals = Env()
        self.line = None
        self.depth = 0
        self.interrupted = False   # set by the shell's Ctrl+C handler
        self.heartbeat = None      # optional callback, called every HEARTBEAT_EVERY statements (the kernel's "busy" tag)
        self.ticks = 0
        self.install_builtins()

    # --- builtins -----------------------------------------------------------
    def install_builtins(self):
        def _print(*a):
            print(" ".join(fmt(x, False) for x in a))

        def _range(a, b=None, step=1):
            if b is None:
                a, b = 0, a
            return list(range(int(a), int(b), int(step)))

        def _pop(lst, i=-1):
            return lst.pop(i)

        def _push(lst, v):
            lst.append(v)
            return lst

        def _num(v):
            try:
                if isinstance(v, str) and v.strip().isdigit():
                    return int(v)             # exact big integers
                f = float(v)
                return int(f) if f.is_integer() and "." not in str(v) else f
            except (ValueError, TypeError):
                raise QuillError(f"cannot convert {fmt(v)} to number")

        def _error(msg="error"):
            raise QuillError(fmt(msg, False))

        def _map(f, xs):
            return [self.call(f, [x]) for x in xs]

        def _filter(f, xs):
            return [x for x in xs if self.call(f, [x])]

        def _reduce(f, xs, init):
            acc = init
            for x in xs:
                acc = self.call(f, [acc, x])
            return acc

        def _sort(xs, key=None):
            if key is None:
                return sorted(xs)
            return sorted(xs, key=lambda x: self.call(key, [x]))

        def _input(prompt=""):
            return input(fmt(prompt, False))

        b = {
            "print": _print, "len": len, "range": _range, "push": _push, "pop": _pop,
            "str": lambda v: fmt(v, False), "num": _num, "type": type_of,
            "input": _input, "error": _error, "clock": time.time,
            "map": _map, "filter": _filter, "reduce": _reduce, "sort": _sort,
            "keys": lambda d: list(d.keys()), "has": lambda c, k: k in c,
            "join": lambda xs, sep="": sep.join(fmt(x, False) for x in xs),
            "split": lambda s, sep=" ": s.split(sep),
            "upper": lambda s: s.upper(), "lower": lambda s: s.lower(),
            "abs": abs, "floor": lambda x: math.floor(x), "ceil": lambda x: math.ceil(x),
            "sqrt": math.sqrt, "min": lambda *a: min(a[0] if len(a) == 1 else a),
            "max": lambda *a: max(a[0] if len(a) == 1 else a),
            "sum": lambda xs: sum(xs), "reverse": lambda xs: xs[::-1],
            "slice": lambda xs, a, b=None: xs[int(a):None if b is None else int(b)],
            "pi": math.pi,
            "round": lambda x, n=0: round(x, int(n)), "log": math.log, "log10": math.log10,
            "sleep": time.sleep, "numfmt": numfmt,
        }
        if quill_ui is not None:
            b.update(quill_ui.builtins(QuillError))
        else:
            def _no_ui(*a):
                raise QuillError("console UI support is missing: quill_ui.py must be next to quill.py "
                                 "(if you use quill.exe, rebuild it with build_exe.bat so it includes quill_ui.py)")
            for name in ("ui_begin", "ui_end", "ui_size", "ui_text", "ui_rect", "ui_flush", "ui_wait", "ui_title", "ui_window"):
                b[name] = _no_ui
        self.globals.vars.update(b)

    # --- core ----------------------------------------------------------------
    def block(self, stmts, env):
        for st in stmts:
            self.exec(st, env)

    def exec(self, n, env):
        self.line = n[1]
        self.check_interrupt()
        if self.heartbeat is not None:
            self.ticks += 1
            if self.ticks >= HEARTBEAT_EVERY:
                self.ticks = 0
                self.heartbeat()
        getattr(self, "x_" + n[0])(n, env)

    def check_interrupt(self):
        if self.interrupted:
            self.interrupted = False
            raise QuillError("interrupted")

    def ev(self, n, env):
        return getattr(self, "e_" + n[0])(n, env)

    def call(self, f, args):
        if isinstance(f, Function):
            if len(args) != len(f.params):
                raise QuillError(f"{f.name or 'function'} expects {len(f.params)} argument(s), got {len(args)}")
            if self.depth >= MAX_DEPTH:
                raise QuillError("stack overflow (recursion too deep)")
            env = Env(f.closure)
            for p, a in zip(f.params, args):
                env.vars[p] = a
            self.depth += 1
            try:
                self.block(f.body, env)
            except ReturnEx as r:
                return r.value
            finally:
                self.depth -= 1
            return None
        if callable(f):
            return f(*args)
        raise QuillError(f"{fmt(f)} is not callable")

    # --- statements ------------------------------------------------------------
    def x_let(self, n, env):
        env.vars[n[2]] = self.ev(n[3], env)

    def x_assign(self, n, env):
        target, val = n[2], self.ev(n[3], env)
        if target[0] == "var":
            env.set(target[1], val)
        else:
            obj, idx = self.ev(target[1], env), self.ev(target[2], env)
            obj[idx] = val

    def x_expr(self, n, env):
        self.ev(n[2], env)

    def x_if(self, n, env):
        if self.ev(n[2], env):
            self.block(n[3], Env(env))
        elif n[4] is not None:
            self.block(n[4], Env(env))

    def x_while(self, n, env):
        while self.ev(n[2], env):
            self.check_interrupt()
            try:
                self.block(n[3], Env(env))
            except BreakEx:
                break
            except ContinueEx:
                continue

    def x_for(self, n, env):
        it = self.ev(n[3], env)
        if not isinstance(it, (list, str, dict)):
            raise QuillError(f"cannot iterate over {type_of(it)}")
        for item in list(it):
            self.check_interrupt()
            scope = Env(env)
            scope.vars[n[2]] = item
            try:
                self.block(n[4], scope)
            except BreakEx:
                break
            except ContinueEx:
                continue

    def x_return(self, n, env):
        raise ReturnEx(None if n[2] is None else self.ev(n[2], env))

    def x_break(self, n, env):
        raise BreakEx()

    def x_continue(self, n, env):
        raise ContinueEx()

    # --- expressions -----------------------------------------------------------
    def e_lit(self, n, env):
        return n[1]

    def e_var(self, n, env):
        return env.get(n[1])

    def e_list(self, n, env):
        return [self.ev(x, env) for x in n[1]]

    def e_dict(self, n, env):
        return {self.ev(k, env): self.ev(v, env) for k, v in n[1]}

    def e_fn(self, n, env):
        return Function(n[1], n[2], n[3], env)

    def e_call(self, n, env):
        return self.call(self.ev(n[1], env), [self.ev(a, env) for a in n[2]])

    def e_index(self, n, env):
        return self.ev(n[1], env)[self.ev(n[2], env)]

    def e_neg(self, n, env):
        return -self.ev(n[1], env)

    def e_not(self, n, env):
        return not self.ev(n[1], env)

    def e_and(self, n, env):
        left = self.ev(n[1], env)
        return self.ev(n[2], env) if left else left

    def e_or(self, n, env):
        left = self.ev(n[1], env)
        return left if left else self.ev(n[2], env)

    def e_bin(self, n, env):
        op, a, b = n[1], self.ev(n[2], env), self.ev(n[3], env)
        if op == "+":
            if isinstance(a, str) or isinstance(b, str):
                return fmt(a, False) + fmt(b, False)
            return a + b
        if op == "-":
            return a - b
        if op == "*":
            return a * b
        if op == "/":
            if isinstance(a, int) and isinstance(b, int) and a % b == 0:
                return a // b
            return a / b
        if op == "%":
            return a % b
        if op == "**":
            return a ** b
        if op == "==":
            return a == b
        if op == "!=":
            return a != b
        if op == "<":
            return a < b
        if op == ">":
            return a > b
        if op == "<=":
            return a <= b
        if op == ">=":
            return a >= b
        raise QuillError(f"unknown operator {op}")


# ----------------------------------------------------------------------------
# Running: files and REPL
# ----------------------------------------------------------------------------

def guarded(interp, thunk):
    """Run thunk, report any Quill/runtime error. Returns 0 on success, 1 on error."""
    msg = None
    try:
        thunk()
    except QuillError as e:
        line = e.line or interp.line
        msg = f"Error{f' on line {line}' if line else ''}: {e.msg}"
    except ZeroDivisionError:
        msg = f"Error on line {interp.line}: division by zero"
    except IndexError:
        msg = f"Error on line {interp.line}: index out of range"
    except KeyError as e:
        msg = f"Error on line {interp.line}: key not found: {e}"
    except OverflowError:
        msg = f"Error on line {interp.line}: number too large"
    except MemoryError:
        msg = f"Error on line {interp.line}: out of memory"
    except (TypeError, ValueError, AttributeError) as e:
        msg = f"Error on line {interp.line}: type error: {e}"
    except RecursionError:
        msg = f"Error on line {interp.line}: stack overflow"
    except (ReturnEx, BreakEx, ContinueEx):
        msg = f"Error on line {interp.line}: return/break/continue outside of function or loop"
    except Exception as e:                    # anything unexpected must never crash the host program
        msg = f"Error on line {interp.line}: internal error: {type(e).__name__}: {e}"
    # always give the console back (a UI program may have crashed mid-screen) before printing
    ui = sys.modules.get("quill_ui")
    if ui is not None:
        ui.end()
    if msg:
        print(msg, file=sys.stderr)
        return 1
    return 0


def run_source(interp, src):
    def go():
        interp.block(Parser(lex(src)).program(), interp.globals)
    return guarded(interp, go)


def nesting(src):
    stripped = re.sub(r'"(?:\\.|[^"\\])*"|#[^\n]*', "", src)
    return sum(stripped.count(c) for c in "({[") - sum(stripped.count(c) for c in ")}]")


def repl(interp):
    print("Quill 1.0  (type 'exit' to quit)")
    buf = ""
    while True:
        try:
            line = input("... " if buf else ">>> ")
        except EOFError:
            print()
            break
        if not buf and line.strip() in ("exit", "quit"):
            break
        buf += line + "\n"
        if nesting(buf) > 0:
            continue
        src, buf = buf, ""

        def go():
            for st in Parser(lex(src)).program():
                if st[0] == "expr":
                    interp.line = st[1]
                    v = interp.ev(st[2], interp.globals)
                    if v is not None:
                        print(fmt(v))
                else:
                    interp.exec(st, interp.globals)
        guarded(interp, go)


def main():
    interp = Interpreter()
    if len(sys.argv) > 1:
        if quill_ui is not None:             # lets ui_window() find the icon and re-open this program
            import os
            quill_ui.SEARCH_DIRS.append(os.path.dirname(os.path.abspath(sys.argv[1])))
            quill_ui.RELAUNCH = [sys.executable] + sys.argv
        with open(sys.argv[1], encoding="utf-8") as f:
            return run_source(interp, f.read())
    repl(interp)
    return 0


if __name__ == "__main__":
    sys.setrecursionlimit(200000)
    threading.stack_size(512 * 1024 * 1024)
    result = []
    t = threading.Thread(target=lambda: result.append(main()))
    t.start()
    t.join()
    sys.exit(result[0] if result else 1)
