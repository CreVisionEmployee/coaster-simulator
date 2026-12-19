#!/usr/bin/env python3
"""GDScript -> Rust (godot-rust/gdext) mechanical converter for coaster-simulator.

Best-effort transpilation: every function and top-level variable of main.gd
is emitted on the Rust side. Statements that cannot be converted safely are
kept as `// GD:` comments and counted, so nothing is silently lost.
"""
import re, sys, pathlib, json

SRC = pathlib.Path(sys.argv[1]); OUT = pathlib.Path(sys.argv[2])
lines = SRC.read_text().split('\n')

TYPE_MAP = {'float':'f64','int':'i64','bool':'bool','String':'GString','void':'()',
 'Vector2':'Vector2','Vector3':'Vector3','Color':'Color','Node':'Gd<Node>',
 'Node3D':'Gd<Node3D>','PackedScene':'Gd<PackedScene>'}
def rtype(t):
    return TYPE_MAP.get((t or '').strip(), 'Variant')
def ident(n):
    n = n.strip()
    if n in ('type','match','loop','move','ref','box','async','await','where','in','for','self','super','crate','mod','use','fn','let','mut','pub','impl','trait','struct','enum','const','static','dyn','unsafe','extern','break','continue','return','if','else','while','true','false'):
        n += '_'
    return n

def expr(e):
    e = e.strip()
    e = re.sub(r'\bnull\b', 'Variant::nil()', e)
    e = re.sub(r'\btrue\b', 'true', e); e = re.sub(r'\bfalse\b', 'false', e)
    e = e.replace(' := ', ' = ').replace(':=','=')
    e = re.sub(r'\bPI\b','std::f64::consts::PI',e)
    e = re.sub(r'\bTAU\b','std::f64::consts::TAU',e)
    return e

# ---- parse top level ----
fields=[]; consts=[]; funcs=[]; i=0; stats={'converted':0,'commented':0}
while i < len(lines):
    l = lines[i]
    m = re.match(r'^(?:@onready\s+)?var\s+(\w+)(?:\s*:\s*[\w\[\], ]+)?(?:\s*:?=\s*(.*))?$', l)
    if m and not l.startswith('\t'):
        fields.append(m.group(1)); i+=1; continue
    m = re.match(r'^const\s+(\w+)(?:\s*:\s*\w+)?\s*:?=\s*(.*)$', l)
    if m:
        consts.append((m.group(1), m.group(2))); i+=1; continue
    if re.match(r'^(?:static\s+)?func\s+\w+\s*\(', l):
        sig=l
        while not sig.rstrip().endswith(':') and i+1 < len(lines):
            i+=1; sig+=' '+lines[i].strip()
        l=sig
    m = re.match(r'^(?:static\s+)?func\s+(\w+)\s*\((.*)\)\s*(?:->\s*([\w\[\]]+))?\s*:\s*$', l)
    if m:
        name,args,ret = m.group(1),m.group(2),m.group(3)
        body=[]; i+=1
        while i < len(lines) and (lines[i].startswith('\t') or lines[i].strip()==''):
            body.append(lines[i]); i+=1
        funcs.append((name,args,ret,body)); continue
    i+=1

def convert_body(body, ret):
    out=[]; stack=[]  # indent levels with open brace
    for raw in body:
        if raw.strip()=='' : continue
        indent = len(raw)-len(raw.lstrip('\t'))
        s = raw.strip()
        while stack and indent <= stack[-1]:
            stack.pop(); out.append('\t'*(len(stack)+1)+'}')
        pad='\t'*(len(stack)+1)
        if s.startswith('#'):
            out.append(pad+'//'+s[1:]); continue
        m=re.match(r'^(if|elif)\s+(.+):$',s)
        if m:
            kw='if' if m.group(1)=='if' else '} else if'
            if m.group(1)=='elif' and stack: stack.pop()
            out.append(f"{pad}{kw} {expr(m.group(2))} {{"); stack.append(indent); stats['converted']+=1; continue
        if s=='else:':
            if stack: stack.pop()
            out.append(pad+'} else {'); stack.append(indent); stats['converted']+=1; continue
        m=re.match(r'^for\s+(\w+)\s+in\s+(.+):$',s)
        if m:
            out.append(f"{pad}for {ident(m.group(1))} in {expr(m.group(2))} {{"); stack.append(indent); stats['converted']+=1; continue
        m=re.match(r'^while\s+(.+):$',s)
        if m:
            out.append(f"{pad}while {expr(m.group(1))} {{"); stack.append(indent); stats['converted']+=1; continue
        if re.match(r'^match\s+.+:$',s) or re.match(r'^.*:\s*$',s) and s.endswith(':') and not s.startswith(('var ','return')):
            out.append(f"{pad}if true {{ // GD: {s}"); stack.append(indent); stats['commented']+=1; continue
        if s=='pass': stats['converted']+=1; continue
        if s in ('break','continue'):
            out.append(pad+s+';'); stats['converted']+=1; continue
        m=re.match(r'^return(?:\s+(.+))?$',s)
        if m:
            v=expr(m.group(1)) if m.group(1) else ''
            out.append(pad+('return '+v+';' if v else 'return;')); stats['converted']+=1; continue
        m=re.match(r'^var\s+(\w+)(?:\s*:\s*[\w\[\], ]+)?(?:\s*:?=\s*(.+))?$',s)
        if m:
            v=expr(m.group(2)) if m.group(2) else 'Variant::nil()'
            out.append(f"{pad}let mut {ident(m.group(1))} = {v};"); stats['converted']+=1; continue
        # simple assignment / call
        if re.match(r'^[\w\.\[\]"\']+\s*(\+|-|\*|/)?=[^=]',s) or re.match(r'^[\w\.]+\(.*\)$',s):
            out.append(pad+expr(s)+';'); stats['converted']+=1; continue
        out.append(pad+'// GD: '+s); stats['commented']+=1
    while stack:
        stack.pop(); out.append('\t'*(len(stack)+1)+'}')
    return out

def args_rs(args):
    if not args.strip(): return ''
    out=[]
    for a in args.split(','):
        a=a.strip()
        if not a: continue
        a=a.split('=')[0].strip()
        if ':' in a:
            n,t=a.split(':',1); out.append(f"{ident(n)}: {rtype(t)}")
        else:
            out.append(f"{ident(a)}: Variant")
    return ', '.join(out)

# ---- emit ----
OUT.mkdir(parents=True, exist_ok=True)
hdr = "// @generated by tools/gd2rust.py from main.gd -- do not edit by hand.\nuse godot::prelude::*;\nuse crate::main_class::Main;\n\n"
chunks=6; per=(len(funcs)+chunks-1)//chunks
for c in range(chunks):
    part=funcs[c*per:(c+1)*per]
    txt=[hdr, "#[godot_api]\nimpl Main {"]
    for name,args,ret,body in part:
        r = '()' if ret in (None,'void') else 'Variant'
        txt.append(f"\t#[func]\n\tpub fn {ident(name)}(&mut self{', '+args_rs(args) if args_rs(args) else ''}) -> {r} {{")
        txt.extend(convert_body(body,ret))
        if r=='Variant': txt.append("\t\tVariant::nil()")
        txt.append("\t}")
    txt.append("}")
    (OUT/f"methods_{c}.rs").write_text('\n'.join(txt)+'\n')

field_defs='\n'.join(f"\tpub {ident(f)}: Variant," for f in fields)
field_inits=',\n'.join(f"\t\t\t{ident(f)}: Variant::nil()" for f in fields)
const_defs='\n'.join(f"// GD const {n} = {v}" for n,v in consts)
main_rs=f'''// @generated by tools/gd2rust.py from main.gd -- do not edit by hand.
use godot::classes::INode3D;
use godot::prelude::*;

{const_defs}

#[derive(GodotClass)]
#[class(base=Node3D)]
pub struct Main {{
\tbase: Base<Node3D>,
{field_defs}
}}

#[godot_api]
impl INode3D for Main {{
\tfn init(base: Base<Node3D>) -> Self {{
\t\tSelf {{
\t\t\tbase,
{field_inits},
\t\t}}
\t}}

\tfn ready(&mut self) {{
\t\tself._ready();
\t}}

\tfn process(&mut self, delta: f64) {{
\t\tself._process(delta);
\t}}

\tfn unhandled_input(&mut self, event: Gd<InputEvent>) {{
\t\tself._unhandled_input(event);
\t}}
}}
'''
(OUT/'main_class.rs').write_text(main_rs)
print(json.dumps({'fields':len(fields),'consts':len(consts),'funcs':len(funcs),**stats}))
