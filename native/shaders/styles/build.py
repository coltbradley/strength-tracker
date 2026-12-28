# Writes styles/scene-styles.wgsl (not checked in) from scene.wgsl and
# styles.wgsl. Prototype: the app loads neither. scene.wgsl is read as it was
# before ink and wash and the tabletop model became looks of the app.
import os,subprocess
D=os.path.dirname(os.path.dirname(os.path.abspath(__file__)))+'/'
s=subprocess.check_output(['git','-C',D,'show','520c655c:native/shaders/scene.wgsl'],text=True)
def r(a,b,n=1):
    global s
    assert s.count(a)>=1,a
    s=s.replace(a,b,n)
r('    names: array<vec4f, 32>, // how strongly each name on the ground shows, four to each\n','''    names: array<vec4f, 32>, // how strongly each name on the ground shows, four to each
    style: vec4f,      // which style, 0 none; metres in a sheet of paper; cloud shadows on the ground; blur at the far edges, points
    inks: array<vec4f, 8>, // its colours; what each is for is said at its style
    lineC: vec4f,      // the run
''')
r('return Solid(vec4f(c, a), vec4f(1.0 / distance(p, f.eye.xyz), 0.0, 0.0, a)); }','''return Solid(vec4f(c, a), vec4f(1.0 / distance(p, f.eye.xyz), 0.0, 0.0, a)); }

/// The same, and no later pass may paint or blur over it: the run and words.
fn crisp(c: vec3f, a: f32, p: vec3f) -> Solid { return Solid(vec4f(c, a), vec4f(1.0 / distance(p, f.eye.xyz), 1.0, 0.0, a)); }''')
r('- (1.0 - f.clouds.y * 0.80) + 0.04);','- (1.0 - select(f.clouds.y, f.style.z * (1.0 - step(3.5, f.style.x)), f.style.x > 0.5) * 0.80) + 0.04);')
r('''    @location(1) light: vec4f,
}

/// Everything about''','''    @location(1) light: vec4f,
}

/// Everything about''')
r('vec4f(sun, n.y * 0.5 + 0.5, 0.0, 1.0));','vec4f(sun, n.y * 0.5 + 0.5, strokes(xz, 1.0), strokes(xz, 2.3)));')
r('    let d = ray(v.uv);\n    var c = f.back0.rgb;','    let d = ray(v.uv);\n    if (f.style.x > 0.5) { return Solid(vec4f(backdrop(d, v.uv), 1.0), vec4f(0.0)); }\n    var c = f.back0.rgb;')
r('@fragment fn ground_f(v: Ground) -> Solid {\n','@fragment fn ground_f(v: Ground) -> Solid {\n    if (f.style.x > 0.5) { return land(v.p); }\n')
r('@fragment fn tree_f(v: Tree) -> Solid { return','@fragment fn tree_f(v: Tree) -> Solid {\n    if (f.style.x > 0.5) { return stood(v.colour, v.light, clamp((v.open - 0.4) / 0.86, 0.0, 1.0), v.p); }\n    return'); r('* v.open, 1.0, v.p); }','* v.open, 1.0, v.p);\n}')
r('    let l = light(normalize(v.n), mix(0.5, 1.0, lit(v.p + vec3f(0.0, 0.02, 0.0))) * under(v.p));\n    return solid(tone(v.colour','    if (f.style.x > 0.5) { return thing(v.colour, normalize(v.n), 1.0, 0.0, v.p); }\n    let l = light(normalize(v.n), mix(0.5, 1.0, lit(v.p + vec3f(0.0, 0.02, 0.0))) * under(v.p));\n    return solid(tone(v.colour')
r('    let soft = 1.0 - smoothstep(1.0 - fwidth(v.across) * 1.2, 1.0, abs(v.across));\n','    let soft = 1.0 - smoothstep(1.0 - fwidth(v.across) * 1.2, 1.0, abs(v.across));\n    if (f.style.x > 0.5) { return solid(path(c.rgb, v.p), c.a * v.faint * soft * dry(v.p) * (1.0 - step(0.945, max(e.x, e.y))), v.p); }\n')
r('    let roof = step(0.5, v.n.y);\n','    let roof = step(0.5, v.n.y);\n    if (f.style.x > 0.5) { return house(v, roof); }\n')
r('    return solid(vec3f(0.03, 0.02, 0.03), 0.60 * a, v.p);','    if (f.style.x > 0.5) { return solid(contact(), 0.5 * a * a, v.p); }\n    return solid(vec3f(0.03, 0.02, 0.03), 0.60 * a, v.p);')
r('    let a = max(w.x, w.y * f.nameEdge.w);\n','    let a = max(w.x, w.y * f.nameEdge.w);\n    if (f.style.x > 0.5) { return crisp(mix(f.nameEdge.rgb, f.nameInk.rgb, w.x), a * v.strength, v.p); }\n')
r('    let n = normalize(v.n);\n    let l = light(n, mix(0.55','    let n = normalize(v.n);\n    if (f.style.x > 0.5) { return stroke(v, n); }\n    let l = light(n, mix(0.55')
r('    return solid(v.colour, 0.96, v.p);','    if (isPaint()) { return beside(v); }\n    return crisp(v.colour, 0.96, v.p);')
r('    @location(4) seen: f32,\n}','    @location(4) seen: f32,\n    @location(5) across: f32,\n}')
r('a.w, seen(middle));','a.w, seen(middle), cos(up.w));')
r('    if (v.uv.x < 0.0) { return solid(v.ink.rgb, v.ink.a * 0.75, v.p); }\n','    if (f.style.x > 0.5) {\n        if (v.uv.x < 0.0) { return crisp(f.nameInk.rgb, v.ink.a * 0.75, v.p); }\n        return crisp(mix(f.nameEdge.rgb, f.nameInk.rgb, w.x), max(w.x * v.ink.a, w.y * v.edge.a), v.p);\n    }\n    if (v.uv.x < 0.0) { return solid(v.ink.rgb, v.ink.a * 0.75, v.p); }\n')
r('@fragment fn last_f(v: Whole) -> @location(0) vec4f {\n','@fragment fn last_f(v: Whole) -> @location(0) vec4f {\n    if (f.style.x > 0.5) { return vec4f(printed(v.uv, v.at.xy), 1.0); }\n')
r('    return Block(f.clip * vec4f(a.xyz, 1.0), a.xyz, up, n, tone);','''    var p = a.xyz;
    // Painted houses have no straight walls.
    if (isPaint()) { p += (vec3f(noise(p * 3.1).x, noise(p * 3.1 + 0.3).x, noise(p * 3.1 + 0.6).x) - 0.5) * vec3f(0.05, 0.06 * up, 0.05); }
    return Block(f.clip * vec4f(p, 1.0), p, up, n, tone);''')
r('    let xz = (v.uv * 2.0 - 1.0) * f.ground.xy;\n    let s = shade(xz);\n','    let xz = (v.uv * 2.0 - 1.0) * f.ground.xy;\n    if (isPaint()) { return Baked(vec4f(painting(xz), 1.0), sorts(xz)); }\n    let s = shade(xz);\n')
r('return band(a, side, up, c, 1.0, 0.25);','return band(a, side, up, c, select(1.0, 1.35, isPaint()), 0.25);')
s+='\n'+open(D+'styles/styles.wgsl').read()
open(D+'styles/scene-styles.wgsl','w').write(s)
