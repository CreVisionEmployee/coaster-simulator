#!/usr/bin/env python3
"""Re-convert generated methods_*.rs, eliminating `// GD:` leftovers.

The generated files came from a newer main.gd than is fetchable via the
GitHub API, so instead of regenerating from source we reconstruct
pseudo-GDScript lines from the generated Rust (indent + braces + the
`// GD:` comments, which hold the original lines verbatim) and run them
through the v2 converter in gd2rust.py.
"""
import re, sys, pathlib, json
sys.path.insert(0, str(pathlib.Path(__file__).parent))
from gd2rust import convert_body

def reconstruct(lines):
    """Generated Rust body lines -> [(indent, gdscript_text)]"""
    body=[]
    for raw in lines:
        if not raw.strip():
            continue
        indent=len(raw)-len(raw.lstrip('\t'))
        s=raw.strip()
        if s=='}':
            continue
        if s=='} else {':
            body.append((indent,'else:')); continue
        m=re.match(r'^\} else if (.+) \{$',s)
        if m:
            body.append((indent,f'elif {m.group(1)}:')); continue
        m=re.match(r'^if true \{ // GD: (.+)$',s)
        if m:
            body.append((indent,m.group(1))); continue
        if s.startswith('// GD: '):
            body.append((indent,s[len('// GD: '):])); continue
        if s.startswith('//'):
            body.append((indent,'#'+s[2:])); continue
        m=re.match(r'^(if|for|while) (.+) \{$',s)
        if m and not s.startswith('if let'):
            body.append((indent,f'{m.group(1)} {m.group(2)}:')); continue
        if s=='else {':
            body.append((indent,'else:')); continue
        m=re.match(r'^let mut (\w+) = (.+);$',s)
        if m:
            body.append((indent,f'var {m.group(1)} = {m.group(2)}')); continue
        if s.endswith(';'):
            s=s[:-1]
        body.append((indent,s))
    return body


def postprocess(text):
    """Repair known converter breakage in generated Rust (syntax only).

    Patterns fixed (CI compile errors, 2026-12-19):
    - is_type insertion inside index/call: MATS[is_type(&fk], "T") and
      MATS["key"is_type(&], "T") and p.get("k"is_type(&), "T")
    - unconverted `x in [..]` / `!x in [..]` membership tests
    - match arms left as `"a", "b":;` / `"a":;` / `_:;`
    - numeric default-arg fragments in fn signatures
    Returns (text, count).
    """
    n = 0
    def sub(pat, rep, s):
        nonlocal n
        s2, k = re.subn(pat, rep, s)
        n += k
        return s2
    # is_type: IDENT[is_type(&EXPR], "T") -> is_type(&IDENT[EXPR], "T")
    text = sub(r'([A-Za-z_]\w*)\[is_type\(&([^\]]+)\], ("\w+")\)',
               r'is_type(&\1[\2], \3)', text)
    # is_type: IDENT["key"is_type(&], "T") -> is_type(&IDENT["key"], "T")
    text = sub(r'([A-Za-z_]\w*)\[("[^"]*")is_type\(&\], ("\w+")\)',
               r'is_type(&\1[\2], \3)', text)
    # is_type: EXPR.get("key"is_type(&), "T") -> is_type(&EXPR.get("key"), "T")
    text = sub(r'([A-Za-z_]\w*(?:\.[A-Za-z_]\w*)*\("[^"]*")is_type\(&\), ("\w+")\)',
               r'is_type(&\1), \2)', text)
    # membership: !EXPR in [..] / EXPR in [..]
    text = sub(r'!([A-Za-z_]\w*(?:\[[^\]]*\])?) in (\[[^\]]*\])',
               r'!(\2.contains(&\1))', text)
    text = sub(r'(?<!for )(?<![\w."])([A-Za-z_]\w*(?:\[[^\]]*\]|\([^()]*\))?) in (\[[^\]]*\])',
               r'(\2.contains(&\1))', text)
    text = sub(r'(str\(.+?\)) in (\[[^\]]*\])',
               r'(\2.contains(&\1))', text)
    # fn signature numeric default fragments
    text = sub(r', [0-9.]+: Variant, [0-9.]+\)(?:: Variant)?,',
               ', _def_a: Variant, _def_b: Variant,', text)
    # match arms: "a", "b":; / "a":; / _:;  ->  pat => { ... }
    lines = text.split('\n'); out = []; arm_indent = None
    for line in lines:
        m = re.match(r'^(\t*)((?:"[^"]*"(?:, "[^"]*")*)|_):;$', line)
        if m:
            if arm_indent is not None and len(m.group(1)) <= arm_indent:
                out.append('\t' * arm_indent + '}')
            pat = m.group(2).replace(', ', ' | ')
            out.append(f"{m.group(1)}{pat} => {{")
            arm_indent = len(m.group(1)); n += 1
            continue
        m2 = re.match(r'^(\t*)"[^"]*" => \{$', line)
        if m2 and arm_indent is not None and len(m2.group(1)) <= arm_indent:
            out.append('\t' * arm_indent + '}')
            arm_indent = None
        out.append(line)
    # orphan else-if: `} else if c {` / `}` / body / `} else if ...`
    # (converter closed the branch before its single-statement body)
    lines = out; out = []; i = 0
    while i < len(lines):
        if (re.search(r'else if .+ \{$', lines[i]) and i + 3 < len(lines)
                and lines[i+1].strip() == '}'
                and re.match(r'^\t*\} else\b', lines[i+3])):
            out.append(lines[i]); i += 2; n += 1; continue
        out.append(lines[i]); i += 1
    return '\n'.join(out), n

def fix_file(path):
    lines=path.read_text().split('\n')
    out=[]; i=0; stats={'converted':0,'fallback':0}; funcs=0
    while i < len(lines):
        l=lines[i]
        m=re.match(r'^\tpub fn (\w+)\((.*)\) -> (.+) \{$',l)
        if not m:
            out.append(l); i+=1; continue
        funcs+=1
        sig=l; ret=m.group(3); i+=1; body_lines=[]
        # body ends at next #[func] or the impl-closing brace; inner
        # blocks also close with a single tab, so brace matching is
        # unreliable in the generated code
        while i < len(lines) and lines[i]!='\t#[func]' and lines[i]!='}':
            body_lines.append(lines[i]); i+=1
        # drop the function's own closing brace (last \t} line)
        for k in range(len(body_lines)-1,-1,-1):
            if body_lines[k]=='\t}':
                del body_lines[k]; break
        # drop trailing generated Variant::nil() (re-added below)
        body=reconstruct(body_lines)
        while body and body[-1][1]=='Variant::nil()':
            body.pop()
        # normalize indent: function body starts at 1
        if body:
            base=min(ind for ind,_ in body)
            body=[(ind-base+1,t) for ind,t in body]
        out.append(sig)
        out.extend(convert_body(body,stats))
        if ret=='Variant':
            out.append('\t\tVariant::nil()')
        out.append('\t}')
    text='\n'.join(out)
    text,_=postprocess(text)
    # ensure helper imports
    if 'use crate::{gd_dict' not in text:
        text=text.replace('use crate::main_class::Main;',
            'use crate::main_class::Main;\nuse crate::{gd_dict, gd_pow, gd_slice, is_type};',1)
    path.write_text(text)
    return funcs,stats

if __name__=='__main__':
    total={'converted':0,'fallback':0}; funcs=0
    for p in sorted(pathlib.Path(sys.argv[1]).glob('methods_*.rs')):
        f,s=fix_file(p); funcs+=f
        for k in total: total[k]+=s[k]
        print(p.name,f,s)
    print(json.dumps({'funcs':funcs,**total}))
