#!/usr/bin/env python3
"""Restore GDScript field initializers + multiline consts into Rust.

The mechanical conversion dropped every top-level `var x := ...`
initializer (all fields became V::nil()) and every multiline const
(shaders, catalogs became V::nil()), so at runtime e.g.
GROUND_SHADER().callm("replace", ...) panicked with
"Function call failed: call -- method not found" and the scene
never built (blue sky only).

This parses main.gd top-level declarations (incl. multiline
arrays/dicts/triple-quoted strings) and emits Rust V expressions.
"""
import re, pathlib, sys

GD = pathlib.Path('/tmp/main-latest.gd').read_text()
SRC = pathlib.Path.home() / 'workspace/coaster-simulator-work/rust-latest/rust/src'

# ---------- extract top-level declarations ----------
lines = GD.split('\n')

def decl_complete(text):
    # triple-quoted strings balanced?
    if text.count('"""') % 2 == 1:
        return False
    # bracket depth ignoring strings/comments
    depth = 0; i = 0
    while i < len(text):
        if text.startswith('"""', i):
            j = text.find('"""', i + 3)
            i = len(text) if j < 0 else j + 3
            continue
        c = text[i]
        if c in '"\'':
            j = i + 1
            while j < len(text):
                if text[j] == '\\': j += 2; continue
                if text[j] == c: break
                j += 1
            i = j + 1; continue
        if c == '#':
            j = text.find('\n', i)
            i = len(text) if j < 0 else j
            continue
        if c in '([{': depth += 1
        elif c in ')]}': depth -= 1
        i += 1
    return depth <= 0

decls = {}   # name -> (kind, expr or None)
enums = {}
i = 0
while i < len(lines):
    l = lines[i]
    m = re.match(r'^enum\s+(\w+)\s*\{(.*)\}\s*$', l)
    if m:
        vals = [x.strip().split('=')[0].strip() for x in m.group(2).split(',') if x.strip()]
        enums[m.group(1)] = {v: k for k, v in enumerate(vals)}
        i += 1; continue
    m = re.match(r'^(?:@\w+(?:\([^)]*\))?\s*)?(var|const)\s+(\w+)\s*(?::\s*[\w\[\], ]+)?\s*(?::?=\s*(.*))?$', l)
    if m:
        kind, name, expr = m.group(1), m.group(2), m.group(3)
        if expr is not None:
            text = expr
            while not decl_complete(text) and i + 1 < len(lines):
                i += 1
                text += '\n' + lines[i]
            decls[name] = (kind, text)
        else:
            decls[name] = (kind, None)
    i += 1

print(f'decls={len(decls)} enums={enums}', file=sys.stderr)

# ---------- GD expression -> Rust V ----------
def strip_comment(s):
    out = []; i = 0
    while i < len(s):
        if s.startswith('"""', i):
            j = s.find('"""', i + 3); j = len(s) if j < 0 else j + 3
            out.append(s[i:j]); i = j; continue
        c = s[i]
        if c in '"\'':
            j = i + 1
            while j < len(s):
                if s[j] == '\\': j += 2; continue
                if s[j] == c: break
                j += 1
            out.append(s[i:j+1]); i = j + 1; continue
        if c == '#':
            j = s.find('\n', i)
            i = len(s) if j < 0 else j
            continue
        out.append(c); i += 1
    return ''.join(out)

def split_top(s, sep=','):
    parts = []; depth = 0; cur = ''; i = 0
    while i < len(s):
        if s.startswith('"""', i):
            j = s.find('"""', i + 3); j = len(s) if j < 0 else j + 3
            cur += s[i:j]; i = j; continue
        c = s[i]
        if c in '"\'':
            j = i + 1
            while j < len(s):
                if s[j] == '\\': j += 2; continue
                if s[j] == c: break
                j += 1
            cur += s[i:j+1]; i = j + 1; continue
        if c in '([{': depth += 1
        elif c in ')]}': depth -= 1
        if c == sep and depth == 0:
            parts.append(cur); cur = ''
        else:
            cur += c
        i += 1
    if cur.strip():
        parts.append(cur)
    return parts

def find_top(s, needle):
    depth = 0; i = 0
    while i < len(s):
        if s.startswith('"""', i):
            j = s.find('"""', i + 3); i = len(s) if j < 0 else j + 3; continue
        c = s[i]
        if c in '"\'':
            j = i + 1
            while j < len(s):
                if s[j] == '\\': j += 2; continue
                if s[j] == c: break
                j += 1
            i = j + 1; continue
        if c in '([{': depth += 1
        elif c in ')]}': depth -= 1
        elif depth == 0 and s.startswith(needle, i):
            return i
        i += 1
    return -1

def rust_raw(s):
    # choose enough # so terminator cannot appear
    n = 2
    while ('"' + '#' * n) in s:
        n += 1
    return 'r' + '#' * n + '"' + s + '"' + '#' * n

CONSTS = {n for n, (k, e) in decls.items() if k == 'const'}

def conv(e):
    e = strip_comment(e).strip()
    # ternary: a if cond else b
    # (only simple forms appear in initializers, if any)
    if not e:
        return 'V::nil()'
    if e.startswith('"""') and e.endswith('"""') and len(e) >= 6:
        return f'V::from({rust_raw(e[3:-3])})'
    if e[0] in '"\'' and len(e) >= 2:
        # GD string literal -> decode escapes roughly, re-emit raw
        body = e[1:-1]
        body = body.replace('\\"', '"').replace("\\'", "'").replace('\\\\', '\\')
        return f'V::from({rust_raw(body)})'
    if e == 'null':
        return 'V::nil()'
    if e in ('true', 'false'):
        return f'V::from({e})'
    if re.fullmatch(r'-?\d+', e):
        return f'V::from({e}i64)'
    if re.fullmatch(r'-?(\d+\.\d*|\.\d+|\d+)([eE][+-]?\d+)?', e) and ('.' in e or 'e' in e.lower()):
        return f'V::from({e}f64)'
    if e.startswith('[') and e.endswith(']'):
        inner = e[1:-1].strip()
        if not inner:
            return 'V::array(vec![])'
        items = ', '.join(conv(x) for x in split_top(inner))
        return f'V::array(vec![{items}])'
    if e.startswith('{') and e.endswith('}'):
        inner = e[1:-1].strip()
        if not inner:
            return 'gd_dict(vec![])'
        pairs = []
        for part in split_top(inner):
            # key: value  or  "key": value ; find top-level ':'
            idx = find_top(part, ':')
            if idx < 0:
                # set-like / shorthand not expected
                pairs.append(f'({conv(part)}, V::from(true))')
                continue
            k, v = part[:idx].strip(), part[idx+1:]
            if re.fullmatch(r'[A-Za-z_]\w*', k):
                k_rs = f'V::from({rust_raw(k)})'
            else:
                k_rs = conv(k)
            pairs.append(f'({k_rs}, {conv(v)})')
        return 'gd_dict(vec![' + ', '.join(pairs) + '])'
    m = re.fullmatch(r'(Vector2|Vector3|Vector4|Color|Vector2i|Vector3i|Vector4i|Rect2|Quaternion)\((.*)\)', e, re.S)
    if m:
        typ, argstr = m.group(1), m.group(2)
        args = [a.strip() for a in split_top(argstr)] if argstr.strip() else []
        convf = 'gd_i32' if typ.endswith('i') else 'gd_f32'
        rs_args = ', '.join(f'{convf}({scalar(a)})' for a in args)
        return f'V::from({typ}::new({rs_args}))'
    m = re.fullmatch(r'(Vector2|Vector3|Vector4|Color)\.(ZERO|ONE|UP|DOWN|LEFT|RIGHT|FORWARD|BACK)', e)
    if m:
        return f'V::from({m.group(1)}::{m.group(2)})'
    m = re.fullmatch(r'([A-Z]\w*)\.new\(\)', e)
    if m:
        return f'V::new_class("{m.group(1)}")'
    m = re.fullmatch(r'(\w+)\.(\w+)', e)
    if m and m.group(1) in enums:
        return f'V::from({enums[m.group(1)][m.group(2)]}i64)'
    if re.fullmatch(r'[A-Z][A-Z0-9_]*', e) and e in CONSTS:
        return f'{e}()'
    if e == 'PI':
        return 'V::from(std::f64::consts::PI)'
    if e == 'TAU':
        return 'V::from(std::f64::consts::TAU)'
    # binary arithmetic over consts/numbers: split on top-level op
    for op in ('+', '-', '*', '/'):
        idx = find_top(e[1:], op)
        if idx >= 0:
            idx += 1
            return f'({conv(e[:idx])} {op} {conv(e[idx+1:])})'
    if e.startswith('-'):
        return f'(-{conv(e[1:])})'
    if e.startswith('(') and e.endswith(')'):
        return conv(e[1:-1])
    print(f'UNCONVERTED: {e[:120]!r}', file=sys.stderr)
    return 'V::nil() /* UNCONVERTED */'

def scalar(a):
    a = a.strip()
    if re.fullmatch(r'-?\d+', a):
        return a
    if re.fullmatch(r'-?[\d.]+([eE][+-]?\d+)?', a):
        return a
    if a in CONSTS:
        return f'{a}()'
    if a == 'PI':
        return 'std::f64::consts::PI'
    if a == 'TAU':
        return 'std::f64::consts::TAU'
    # expression like PLATFORM_Y + 1
    return conv(a)

# ---------- consts.rs ----------
consts_rs = (SRC / 'consts.rs').read_text()
out = []
for line in consts_rs.split('\n'):
    m = re.match(r'pub fn (\w+)\(\) -> V \{ V::nil\(\) \} // TODO.*', line)
    if m and m.group(1) in decls and decls[m.group(1)][1] is not None:
        name = m.group(1)
        out.append(f'pub fn {name}() -> V {{ {conv(decls[name][1])} }}')
    else:
        out.append(line)
(SRC / 'consts.rs').write_text('\n'.join(out))
print('consts.rs updated', file=sys.stderr)

# ---------- main_class.rs field inits ----------
mc = (SRC / 'main_class.rs').read_text()
count = 0
def repl_field(m):
    global count
    name = m.group(1)
    if name in decls and decls[name][0] == 'var' and decls[name][1] is not None:
        count += 1
        return f'\t\t\t{name}: {conv(decls[name][1])},'
    return m.group(0)
mc = re.sub(r'\t\t\t(\w+): V::nil\(\),', repl_field, mc)
(SRC / 'main_class.rs').write_text(mc)
print(f'field inits restored: {count}', file=sys.stderr)

# ---------- inline shader placeholders (in source order) ----------
inline = []
for m in re.finditer(r'\.code = """(.*?)"""', GD, re.S):
    inline.append(m.group(1))
print(f'inline shaders in GD: {len(inline)}', file=sys.stderr)
idx = 0
for f in range(6):
    p = SRC / f'methods_{f}.rs'
    text = p.read_text()
    while 'r##""##' in text and idx < len(inline):
        text = text.replace('r##""##', rust_raw(inline[idx]), 1)
        idx += 1
    p.write_text(text)
print(f'inline shaders restored: {idx}', file=sys.stderr)
