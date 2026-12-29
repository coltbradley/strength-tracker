// MARK: styles, a prototype
//
// Four ways to draw the same scene, chosen by `style.x`: 1 ink and wash, 2
// tabletop model, 3 paper relief, 4 gouache. All use
// the ground, plants, streets, lifts and line of scene.wgsl; only the shading
// here and the last pass differ. None needs the passes for air and rays.
//
// `inks` 0 to 3 are the land: open, wood, rock, snow (paper: from the lowest
// sheet to the highest). 4 is the shade
// (paper and model: the table), 5 and 6 the sky (paper: the cut edge; model:
// the soil), 7 a second light.

const EDGE = 0.95;
const FLOOR = -0.42;

fn way(k: f32) -> bool { return abs(f.style.x - k) < 0.5; }
/// Painted on the things themselves: gouache, and 5, oil.
fn isPaint() -> bool { return f.style.x > 3.5; }
fn isOil() -> bool { return f.style.x > 4.5; }
fn isBlock() -> bool { return way(3.0) || way(2.0); }
fn luma(c: vec3f) -> f32 { return dot(c, vec3f(0.25, 0.6, 0.15)); }

/// The ground's height without the corners of its cells: four samples.
fn high(xz: vec2f) -> f32 {
    let n = f.steps.zw;
    let p = clamp((xz / f.ground.xy * 0.5 + 0.5) * (n - 1.0), vec2f(1.0), n - 2.0);
    let i = floor(p);
    let t = p - i;
    let w0 = (1.0 - t) * (1.0 - t) * (1.0 - t) / 6.0;
    let w1 = (4.0 - 6.0 * t * t + 3.0 * t * t * t) / 6.0;
    let w3 = t * t * t / 6.0;
    let g0 = w0 + w1;
    let g1 = 1.0 - g0;
    let a = (i - 0.5 + w1 / g0) / n;
    let b = (i + 1.5 + w3 / g1) / n;
    return mix(mix(textureSampleLevel(shadeT, held, vec2f(b.x, b.y), 0.0).y, textureSampleLevel(shadeT, held, vec2f(a.x, b.y), 0.0).y, g0.x),
               mix(textureSampleLevel(shadeT, held, vec2f(b.x, a.y), 0.0).y, textureSampleLevel(shadeT, held, a, 0.0).y, g0.x), g0.y);
}

/// Marks that run down the slope, as an engraver's do: noise smeared along the
/// fall of the ground. Made once, with the picture of the ground.
fn strokes(xz: vec2f, k: f32) -> f32 {
    var s = 0.0;
    for (var side = 0; side < 2; side++) {
        var p = xz;
        for (var i = 0; i < 9; i++) {
            let g = shade(p).zw;
            let long = length(g);
            p += select(vec2f(0.7, 0.7), g / max(long, 1e-4), long > 0.02) * (f32(side) * 2.0 - 1.0) * 0.016 / k;
            s += grain(p * 46.0 * k);
        }
    }
    return clamp((s / 18.0 - 0.5) * 2.6 + 0.5, 0.0, 1.0);
}

struct Kind { wood: f32, rock: f32, snow: f32, water: f32, town: f32, lawn: f32 }

/// What covers the ground, in shapes with an edge. `rag` is how uneven it is.
fn kind(xz: vec2f, up: f32, rag: f32) -> Kind {
    let uv = xz / f.ground.xy * 0.5 + 0.5;
    let j = (noise(vec3f(xz * 1.3, 0.37)).xy - 0.5) + (noise(vec3f(xz * 5.1, 0.11)).yx - 0.5) * 0.5;
    let m = textureSampleLevel(coverT, held, uv + j * rag * 0.02, 0.0);
    let more = textureSampleLevel(moreT, held, uv + j * rag * 0.02, 0.0);
    let water = smoothstep(0.42, 0.58, m.z);
    let town = smoothstep(0.25, 0.5, more.z) * (1.0 - water);
    let steep = smoothstep(0.70, 0.58, up + j.x * rag * 0.25);
    let rock = max(steep, smoothstep(0.4, 0.55, m.y)) * (1.0 - town) * (1.0 - water);
    let wood = smoothstep(0.42, 0.55, m.x) * (1.0 - water);
    let snow = max(f.clouds.w, smoothstep(0.4, 0.6, m.w)) * smoothstep(0.36, 0.48, up + j.x * rag * 0.2) * (1.0 - water) * (1.0 - wood * 0.92);
    return Kind(wood, rock * (1.0 - wood * 0.6), snow, water, town, smoothstep(0.4, 0.55, more.w) * (1.0 - water));
}

/// The four colours of land, a town, lawns and water.
fn coloured(k: Kind) -> vec3f {
    var c = mix(f.inks[0].rgb, f.inks[2].rgb, k.rock);
    c = mix(c, f.paving.rgb, k.town);
    c = mix(c, f.lawn.rgb, k.lawn);
    c = mix(c, f.inks[1].rgb, k.wood);
    c = mix(c, f.inks[3].rgb, k.snow);
    return mix(c, f.water.rgb, k.water);
}

fn fibre(p: vec2f) -> f32 { return noise(vec3f(p * 1.7, 0.4)).y * 0.5 + noise(vec3f(p.y * 6.3, 0.7, p.x * 6.3)).y * 0.5; }

// MARK: paper

/// One sheet: so many of them to the highest ground.
fn thick() -> f32 { return f.ground.z / f.style.y; }

/// How thick the sheets are drawn at a distance, and how far every other one of
/// them has sunk into the one below, 0 to 1: where a step would be lower than
/// this many pixels two of them become one, slowly, so that nothing flickers.
fn plies(distance_: f32) -> vec2f {
    let o = log2(max(1.0, 2.4 * distance_ * f.size.w / thick()));
    return vec2f(thick() * exp2(floor(o)), smoothstep(0.0, 1.0, fract(o)));
}

fn sheet(xz: vec2f, ply: vec2f) -> f32 {
    let h = high(xz) + 2.0 * f.ground.w;
    let i = floor(h / ply.x);
    let cut = (i - ply.y * abs(i % 2.0)) * ply.x;
    if (f.clouds.w < 0.5) { return cut; }
    // A groomed run is one smooth band of paper, however it lies on the slope.
    return mix(cut, h - 0.5 * ply.x, smoothstep(0.56, 0.44, textureSampleLevel(coverT, held, xz / f.ground.xy * 0.5 + 0.5, 0.0).x));
}

/// The hill cut from sheets. The ground's own mesh is the shell over them:
/// from there the ray goes on until it is in one, so the steps are real, with
/// edges that hide what is behind them. `blur` is 1 where a slope seen from
/// its side has more steps than pixels: there is only their mean.
fn paper(p: vec3f, ply: vec2f, blur: f32) -> Solid {
    let step_ = ply.x;
    let d = normalize(p - f.eye.xyz);
    let most = step_ * (2.4 + 1.2 * ply.y) / max(-d.y, 0.22);
    var near = 0.0;
    // Over the edge of the last sheet there is only its rim.
    var far = 0.0;
    for (var k = 1; k <= 16; k++) {
        let t = most * f32(k) / 16.0;
        if (p.y + d.y * t < sheet(p.xz + d.xz * t, ply)) { far = t; break; }
        near = t;
    }
    near = min(near, far);
    for (var k = 0; k < 5; k++) {
        let t = (near + far) * 0.5;
        if (p.y + d.y * t < sheet(p.xz + d.xz * t, ply)) { far = t; } else { near = t; }
    }
    let q = p + d * far;
    let top = sheet(q.xz, ply);
    let s = shade(q.xz);
    // Met at once is on top: only further on can it be an edge.
    let cut = mix(smoothstep(0.05, 0.12, (top - q.y) / step_) * step(most / 200.0, far), 0.35, blur) * (1.0 - textureSampleLevel(coverT, held, q.xz / f.ground.xy * 0.5 + 0.5, 0.0).z);
    let k = kind(q.xz, 1.0, 0.0);
    // Water is one sheet.
    let dry_ = 1.0 - k.water;
    let share = clamp(top / max(f.ground.z, 0.01), 0.0, 1.0) * 3.0;
    var c = mix(mix(f.inks[0].rgb, f.inks[1].rgb, clamp(share, 0.0, 1.0)), f.inks[2].rgb, clamp(share - 1.0, 0.0, 1.0));
    c = mix(c, f.inks[3].rgb, clamp(share - 2.0, 0.0, 1.0));
    c = mix(c, f.lawn.rgb, k.lawn);
    c = mix(c, f.forestA.rgb, k.wood * 0.86);
    c = mix(c, f.water.rgb, k.water);
    c *= 1.0 + 0.06 * (step(0.5, fract(top / step_ * 0.5 + 0.1)) - 0.5) * (1.0 - k.water) * (1.0 - ply.y) * step(step_, thick() * 1.01) * (1.0 - blur);
    // Shade from the sheets above it: near and dark at their foot, soft further out.
    let sd = normalize(f.sun.xz);
    var dark = 0.0;
    var close = 0.0;
    for (var i = 0; i < 6; i++) {
        let t = step_ * (0.2 + 0.42 * f32(i));
        let rise = sheet(q.xz + sd * t, ply) - top;
        dark = max(dark, smoothstep(0.0, 0.5, rise / step_ - t / step_ * 0.42) * (1.0 - f32(i) / 7.5));
        let a = f32(i) * 1.0472 + 0.4;
        close += clamp((sheet(q.xz + vec2f(cos(a), sin(a)) * step_ * 0.55, ply) - top) / step_, 0.0, 1.0);
    }
    dark = mix(dark, 0.3, blur);
    close = mix(close, 1.5, blur);
    let reach = lit(vec3f(q.x, q.y + 0.02, q.z)) * under(q);
    var l = (1.0 - 0.48 * dark * dry_) * (1.0 - 0.30 * close / 6.0 * dry_) * mix(0.66, 1.0, reach);
    l *= mix(1.0, 0.62 + 0.75 * facing(vec3f(s.z, sqrt(max(0.0, 1.0 - s.z * s.z - s.w * s.w)), s.w)), 0.55);
    l = mix(l, max(l, 0.55 + 0.45 * l), k.snow * (1.0 - k.wood));
    let shaded = mix(f.inks[4].rgb, vec3f(1.0), clamp(l, 0.0, 1.0));
    c *= shaded * (0.97 + 0.06 * fibre(q.xz * 3.0));
    let fall = normalize(s.zw + vec2f(1e-4, 0.0));
    let edge = mix(c / max(shaded, vec3f(0.2)), f.inks[5].rgb, mix(0.55, 0.22, k.wood)) * mix(f.inks[4].rgb, vec3f(1.0), clamp(0.55 + 0.45 * dot(fall, sd), 0.0, 1.0) * mix(0.75, 1.0, reach));
    return solid(mix(c, edge, cut), 1.0, q);
}

// MARK: the block's sides

struct Side {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
    @location(1) @interpolate(flat) n: vec3f,
}

/// The four cut sides of the block, from the ground down to the table. Made
/// from their number alone: 256 pieces a side.
@vertex fn side_v(@builtin(vertex_index) i: u32) -> Side {
    let piece = i / 6u;
    let k = i % 6u;
    let face = piece / 256u;
    let along = (f32(piece % 256u) + select(0.0, 1.0, k == 1u || k == 3u || k == 4u)) / 256.0 * 2.0 - 1.0;
    let q = select(select(select(vec2f(-1.0, along), vec2f(1.0, along), face == 1u), vec2f(along, -1.0), face == 2u), vec2f(along, 1.0), face == 3u);
    let xz = q * f.ground.xy * EDGE;
    let y = select(FLOOR, shade(xz).y, k == 2u || k == 4u || k == 5u);
    let n = select(select(select(vec3f(-1.0, 0.0, 0.0), vec3f(1.0, 0.0, 0.0), face == 1u), vec3f(0.0, 0.0, -1.0), face == 2u), vec3f(0.0, 0.0, 1.0), face == 3u);
    let p = vec3f(xz.x, y, xz.y);
    return Side(select(vec4f(0.0, 0.0, -2.0, 1.0), f.clip * vec4f(p, 1.0), isBlock()), p, n);
}

@fragment fn side_f(v: Side) -> Solid {
    let l = 0.62 + 0.38 * max(0.0, dot(normalize(v.n.xz), normalize(f.sun.xz)));
    if (way(3.0)) {
        let ply = plies(distance(v.p, f.eye.xyz));
        let wide = fwidth(v.p.y / ply.x);
        if (v.p.y > sheet(v.p.xz, ply)) { discard; }
        let step_ = ply.x;
        let q = abs(fract(v.p.y / step_) - 0.5) * 2.0;
        let line = smoothstep(1.0 - min(0.9, wide * 3.0), 1.0, q) * smoothstep(0.55, 0.3, wide);
        return solid(f.inks[5].rgb * l * (1.0 - 0.35 * line), 1.0, v.p);
    }
    let under_ = shade(v.p.xz).y - v.p.y;
    let wave = noise(vec3f(v.p.x * 0.6, 0.2, v.p.z * 0.6)).x - 0.5;
    let k = kind(v.p.xz * 0.998, 1.0, 0.0);
    var c = mix(f.inks[5].rgb, f.inks[6].rgb, step(0.16 + wave * 0.16, under_));
    c = mix(mix(coloured(k) * 0.85, f.water.rgb * 0.75, k.water), c, step(0.035, under_) * (1.0 - k.water * (1.0 - step(0.10, under_))));
    return solid(c * l, 1.0, v.p);
}

// MARK: what is behind

fn backdrop(d: vec3f, uv: vec2f) -> vec3f {
    if (isBlock()) {
        // A table that turns into the wall behind it, and the block's shade on it.
        var c = mix(select(f.inks[4].rgb, f.inks[6].rgb, way(3.0)), f.inks[7].rgb, smoothstep(-0.75, 0.25, d.y));
        if (d.y < -0.02) {
            let q = f.eye.xyz + d * ((FLOOR - f.eye.y) / d.y);
            let away = max(abs(q.xz + normalize(f.sun.xz) * 0.35) - f.ground.xy * EDGE, vec2f(0.0));
            c *= 1.0 - 0.45 * exp(-length(away) * 1.9);
        }
        return c;
    }
    // The rest are pictures on a sheet: their sky belongs to the sheet and stays
    // where it is while the ground turns.
    let up = 1.0 - uv.y / 0.46;
    let wobble = (noise(vec3f(uv.x * 1.1, 0.3, uv.y * 0.7)).x - 0.5) * 0.07 + (noise(vec3f(uv.x * 6.0, 0.8, uv.y * 3.0)).y - 0.5) * 0.03;
    if (isPaint()) { return heaven(d); }
    return f.inks[0].rgb * mix(vec3f(1.0), f.inks[6].rgb, 0.75 * smoothstep(0.25, 0.8, up + wobble * 1.6) * (0.5 + 0.5 * noise(vec3f(uv * 2.0, 0.2)).x));
}

// MARK: the ground

fn land(p: vec3f) -> Solid {
    let ply = plies(distance(p, f.eye.xyz));
    let blur = smoothstep(0.30, 0.55, fwidth(p.y / ply.x));
    let e = abs(p.xz) / f.ground.xy;
    let far = max(e.x, e.y);
    if (isBlock() && far > EDGE) { discard; }
    if (way(3.0)) { return paper(p, ply, blur); }
    let ragged = 1.0 - smoothstep(0.925, 0.935, far + (noise(vec3f(p.xz * 1.4, 0.8)).x - 0.5) * 0.045);
    let s = shade(p.xz);
    let n = vec3f(s.z, sqrt(max(0.0, 1.0 - s.z * s.z - s.w * s.w)), s.w);
    let uv = p.xz / f.ground.xy * 0.5 + 0.5;
    let reach = lit(vec3f(p.x, s.y + 0.012, p.z)) * under(p);
    let pixel = distance(p, f.eye.xyz) * f.size.w;
    let marks = textureSample(lightT, held, uv).ba;
    let hatch = mix(marks.y, marks.x, smoothstep(0.0035, 0.008, pixel));

    if (way(2.0)) {
        let k = kind(p.xz, n.y, 0.35);
        let l = mix(f.inks[7].rgb * 0.42, vec3f(1.04, 1.0, 0.94), clamp(facing(n) * 1.25, 0.0, 1.0) * mix(0.12, 1.0, reach));
        let bright = mix(l, max(l, mix(vec3f(0.60, 0.70, 0.86), vec3f(1.0), 0.6 * reach)), k.snow);
        // A thin glaze on the water.
        let shine = pow(max(0.0, dot(reflect(normalize(p - f.eye.xyz), vec3f(0.0, 1.0, 0.0)), normalize(f.disc.xyz + vec3f(0.0, 0.3, 0.0)))), 6.0) * k.water;
        return solid(coloured(k) * bright + shine * 0.25, 1.0, p);
    }
    if (isPaint()) {
        // What shows between the dabs: the same paint, thinner and darker.
        let c = airy(textureSample(colourT, held, uv).rgb * footed(uv) * select(0.88, 0.98, isOil()), p);
        return solid(c, ragged, p);
    }
    let k = kind(p.xz, n.y, 1.2);
    let wet = noise(vec3f(p.xz * 0.8, 0.45)).x * 0.6 + noise(vec3f(p.xz * 3.1, 0.15)).y * 0.4;
    let pool = 0.45 + 1.1 * wet;
    var c = mix(vec3f(1.0), f.inks[3].rgb, (0.35 + 0.65 * wet) * (1.0 - k.snow) * (1.0 - k.water));
    c = mix(c, f.paving.rgb, k.town);
    c *= mix(vec3f(1.0), f.inks[2].rgb, max(k.wood, k.lawn * 0.6) * pool * 0.85);
    c *= mix(vec3f(1.0), f.water.rgb, k.water * (0.55 + 0.45 * wet));
    // Colour gathers where a wash dries.
    let rim = 4.0 * k.wood * (1.0 - k.wood) + 4.0 * k.water * (1.0 - k.water);
    c *= 1.0 - 0.22 * clamp(rim, 0.0, 1.0);
    c = c * f.inks[0].rgb * mix(f.inks[5].rgb, vec3f(1.0), mix(0.45 * k.snow, 1.0, reach));
    let steep = smoothstep(0.985, 0.80, n.y);
    let dark = clamp((1.0 - facing(n) * 1.25) * 0.62 + steep * 0.22 - 0.10, 0.0, 0.78) * steep * (1.0 - k.water) * mix(1.0, 0.45, k.wood);
    let ink = smoothstep(-0.10, 0.10, hatch - (1.0 - dark));
    return solid(mix(c, f.inks[1].rgb, ink * 0.88), ragged, p);
}

// MARK: what stands on it

/// Trees and stones: two tones, the lit side and the other.
fn stood(own: vec3f, l: vec3f, y: f32, p: vec3f) -> Solid {
    let t = clamp(dot(l, vec3f(0.34)) / max(f.sun.w * 0.62, 0.1), 0.0, 1.0);
    if (way(1.0)) {
        let c = f.inks[0].rgb * mix(f.inks[2].rgb, vec3f(1.0), f.clouds.w * 0.8);
        return solid(mix(mix(c, f.inks[1].rgb, 0.80), c, smoothstep(0.38, 0.5, t)), 1.0, p);
    }
    if (isPaint()) { return solid(airy(cooled(own, t * 0.8, 0.35, f.clouds.w * 0.2) * mix(0.55, 0.85, y), p), 1.0, p); }
    let part = select(smoothstep(0.40, 0.46, t), t, isBlock());
    let shaded = select(f.inks[4].rgb, vec3f(0.42, 0.44, 0.52), isBlock());
    return solid(select(own * mix(shaded, vec3f(1.08), part), mix(mix(own, f.inks[4].rgb, 0.45) * 0.8, own * 1.08, part), isPaint()) * mix(0.78, 1.08, y), 1.0, p);
}

/// Lifts, landmarks and walls. `up` is how high on it, 0 to 1; `glass` a window.
fn thing(own: vec3f, n: vec3f, up: f32, glass: f32, p: vec3f) -> Solid {
    let e = abs(p.xz) / f.ground.xy;
    if (max(e.x, e.y) > EDGE - 0.003) { discard; }
    let t = facing(n) * mix(0.35, 1.0, lit(p + vec3f(0.0, 0.03, 0.0))) * under(p);
    if (way(1.0)) {
        let c = f.inks[0].rgb * mix(vec3f(1.0), own, 0.55);
        return solid(mix(c * mix(f.inks[5].rgb, vec3f(1.0), smoothstep(0.15, 0.5, t)), f.inks[1].rgb, 0.5 * glass), 1.0, p);
    }
    if (isPaint()) {
        // Walls and roofs in dabs of their own, that stay on them.
        let on = select(vec2f(dot(p.xz, vec2f(-n.z, n.x)), p.y * 1.25), p.xz, abs(n.y) > 0.6);
        let away = distance(p, f.eye.xyz);
        let k = log2(1.0 / (away * f.size.w * f.paint.w * 14.0 * f.style.y));
        let s = mix(strewn(on * exp2(floor(k))), strewn(on * exp2(floor(k) + 1.0)), smoothstep(0.3, 0.7, fract(k)));
        var c = cooled(own, t * mix(1.0, 1.25, step(0.6, abs(n.y))) + (s.x - 0.5) * select(0.30, 0.06, isOil()), 0.34, 0.0);
        // Hairs down the walls, and a worn, light edge along their top.
        let hair = grain(vec2f(on.x * 260.0, on.y * 40.0)) * 0.6 + grain(vec2f(on.x * 90.0, on.y * 16.0)) * 0.4;
        c *= 1.0 + (hair - 0.5) * 0.30 * smoothstep(0.012, 0.004, away * f.size.w * f.paint.w);
        let worn_ = (1.0 - step(0.6, abs(n.y))) * smoothstep(0.86, 0.95, up + (hair - 0.5) * 0.16) * step(up, 0.9999);
        c = mix(c, min(c * 1.3 + 0.22 * f.inks[7].rgb, vec3f(1.0)), worn_ * 0.7);
        // A town in a few large washes, warm and cool, not in single houses.
        let wash = strewn(p.xz * 1.5);
        c = varied(c, vec3f(wash.xy, 0.0), select(0.45, 0.80, isOil()));
        c = varied(c, s, f.style.z) * mix(0.62, 1.0, smoothstep(0.0, 0.45, up)) * (1.0 - glass * 0.22);
        return solid(airy(c, p), 1.0, p);
    }
    let part = select(smoothstep(0.30, 0.36, t), clamp(t * 1.3, 0.0, 1.0), isBlock());
    let shaded = select(f.inks[4].rgb, vec3f(0.50, 0.51, 0.60), isBlock());
    let c = select(own * mix(shaded, vec3f(1.03), part), mix(mix(own, f.inks[4].rgb, 0.60), own, part), isPaint()) * mix(0.80, 1.0, smoothstep(0.0, 0.5, up)) * (1.0 - glass * 0.22);
    // A brush as wide as a house would leave none.
    return Solid(vec4f(c, 1.0), vec4f(1.0 / distance(p, f.eye.xyz), select(0.0, 0.5, isPaint()), 0.0, 1.0));
}

fn house(v: Block, roof: f32) -> Solid {
    let pixel = distance(v.p, f.eye.xyz) * f.size.w;
    let far = smoothstep(0.004, 0.016, pixel);
    let which = mix(v.tone / 7.0, 0.4, far * 0.6);
    let grid = vec2f(dot(v.p.xz, vec2f(-v.n.z, v.n.x)) / f.ground.w / 6.5, v.p.y / f.ground.w / 6.0);
    let q = abs(fract(grid) - 0.5);
    let glass = (1.0 - roof) * smoothstep(0.32, 0.26, q.x) * smoothstep(0.28, 0.22, q.y) * smoothstep(0.5, 0.2, max(fwidth(grid.x), fwidth(grid.y)));
    var c = mix(mix(f.wallA.rgb, f.wallB.rgb, which), f.roof.rgb, roof);
    c = mix(c, f.inks[3].rgb, f.clouds.w * roof);
    // Card and wood have no windows.
    return thing(c, v.n, v.up, select(glass, 0.0, isBlock()), v.p);
}

/// A trail or a street, in the light of the ground it lies on.
fn path(c: vec3f, p: vec3f) -> vec3f {
    return c * mix(select(vec3f(0.78, 0.80, 0.90), vec3f(0.86), way(1.0)), vec3f(1.0), lit(p + vec3f(0.0, 0.015, 0.0)));
}

/// A trail in paint is a dry stroke with gaps.
fn dry(p: vec3f) -> f32 {
    if (!isPaint()) { return 1.0; }
    return mix(0.25, 1.0, smoothstep(0.34, 0.56, grain(p.xz * 24.0) * 0.6 + grain(p.xz * 65.0) * 0.4));
}

fn contact() -> vec3f { return select(f.inks[4].rgb * 0.35, vec3f(0.10, 0.09, 0.12), isBlock()); }

/// Something uneven whose lumps are about as large as the line is wide, at any
/// distance: two sizes of it, one fading into the other.
fn lumps(p: vec3f, times: f32) -> f32 {
    let k = log2(times / f.size.z);
    let a = exp2(floor(k));
    let q = p.xz + p.y * vec2f(0.3, 0.7);
    return mix(grain(q * a), grain(q * a * 2.0 + 7.0), smoothstep(0.0, 1.0, fract(k)));
}

/// The run as one pull of a loaded brush, thick and wet: hairs, an uneven rim, a
/// colour that is not quite the same all the way, light on its raised side. It
/// lies on the ground, and what stands before it is painted over it later.
fn stroke(v: Line, n: vec3f) -> Solid {
    if (!isPaint()) { return crisp(run(n), 1.0, v.p); }
    let w = abs(v.across);
    // Hairs run along it; each new pull of the brush starts them afresh.
    let pull = floor(lumps(v.p, 0.16) * 7.0);
    let hair = grain(vec2f(v.across * 7.5 + 9.0 + pull * 3.7, lumps(v.p, 0.30) * 5.0));
    let fine = grain(vec2f(v.across * 19.0 + pull * 5.1, lumps(v.p, 0.45) * 6.0));
    let hairs = hair * 0.6 + fine * 0.4;
    let rim = max(0.56, 0.60 + 0.70 * (lumps(v.p, 0.8) - 0.32) + 0.34 * (lumps(v.p + 3.0, 2.6) - 0.5) + 0.30 * (hairs - 0.5));
    let a = 1.0 - smoothstep(rim - 0.07, rim, w);
    if (a < 0.02) { discard; }
    let load_ = fract(pull * 0.38);
    let reach = lit(v.p + vec3f(0.0, 0.03, 0.0)) * under(v.p);
    let own = f.lineC.rgb;
    var c = mix(own * vec3f(0.58, 0.42, 0.62), min(own * vec3f(1.12, 2.4, 1.9) + vec3f(0.03, 0.015, 0.0), vec3f(1.0)), clamp(hairs * 1.25 + load_ * 0.35 - 0.36, 0.0, 1.0));
    // Raised paint: light on the side to the sun, a dark crease on the other.
    let side = dot(normalize(n.xz + vec2f(1e-4, 0.0)), normalize(f.sun.xz)) * smoothstep(0.25, 0.85, w);
    c = c * (1.0 + 0.30 * side) + 0.05 * max(side, 0.0);
    if (isOil()) { c = mix(c, vec3f(1.0, 0.86, 0.55), 0.55 * smoothstep(0.35, 0.75, side) * smoothstep(0.35, 0.6, hairs)); }
    c = mix(mix(c, f.inks[4].rgb, 0.20), c, reach);
    return Solid(vec4f(c, a), vec4f(1.0 / distance(v.p, f.eye.xyz), 1.0, 0.0, a));
}

/// The run once more over the houses that hide it, dry and thin.
@fragment fn ghost_f(v: Line) -> Solid {
    if (v.along > f.head.w || v.seen < 0.5) { discard; }
    let hairs = lumps(v.p, 1.3);
    let a = 0.84 * smoothstep(0.26, 0.50, hairs + 0.25 * (1.0 - abs(v.across))) * (1.0 - smoothstep(0.55, 0.82, abs(v.across)));
    return Solid(vec4f(f.lineC.rgb, a), vec4f(1.0 / distance(v.p, f.eye.xyz), 0.0, 0.0, 0.0));
}

/// Where the brush was wiped out beside it: the ground paler, and dry.
fn beside(v: Line) -> Solid {
    if (distance(v.colour, f.lineEdge.rgb) > 0.01) { discard; }
    let w = abs(v.across);
    let a = f.lineEdge.w * smoothstep(1.0, 0.45, w + 0.9 * (lumps(v.p, 0.8) - 0.35));
    if (a < 0.02) { discard; }
    return solid(f.lineEdge.rgb, a, v.p);
}

fn run(n: vec3f) -> vec3f {
    let t = facing(n);
    if (isBlock()) { return f.lineC.rgb * (0.80 + 0.32 * t) + 0.10 * smoothstep(0.80, 0.98, t); }
    return f.lineC.rgb * mix(0.86, 1.04, smoothstep(0.35, 0.45, t));
}

// MARK: the last pass

fn drawn(uv: vec2f) -> vec3f { return textureSampleLevel(solidT, held, uv, 0.0).rgb; }
fn nearer(uv: vec2f) -> vec2f { return textureSampleLevel(nearT, held, uv, 0.0).xy; }

/// How much of a ridge or a corner is here. One over the distance is a plane on
/// the screen wherever the ground is one, so only a real bend or gap shows.
fn outline(uv: vec2f, wide: f32) -> f32 {
    let px = wide * f.paint.w / f.size.xy;
    let c = nearer(uv);
    let l = nearer(uv - vec2f(px.x, 0.0));
    let r = nearer(uv + vec2f(px.x, 0.0));
    let u = nearer(uv - vec2f(0.0, px.y));
    let d = nearer(uv + vec2f(0.0, px.y));
    let most = max(c, max(max(l, r), max(u, d)));
    // Words and the run have edges of their own.
    let free = 1.0 - smoothstep(0.0, 0.03, most.y);
    return free * (abs(l.x + r.x - 2.0 * c.x) + abs(u.x + d.x - 2.0 * c.x)) / max(most.x, 0.5 / f.look.w);
}

/// Light that comes round an edge from behind: a warm stroke along ridges, tree
/// tops and corners where what lies past them, up and towards the sun, is far.
fn rimmed(uv: vec2f, point: vec2f, c: vec3f) -> vec3f {
    let px = f.paint.w / f.size.xy;
    let here = nearer(uv).x;
    let to = normalize(vec2f(dot(f.sun.xyz, normalize(f.right.xyz)), -1.1)) * 2.2;
    let past = min(nearer(uv + to * px).x, nearer(uv + to * 0.5 * px).x);
    let other = nearer(uv - vec2f(to.x, -to.y) * px).x;
    if (here <= 0.0) { return c; }
    // Not round the cut edge of the ground.
    let at = f.eye.xyz + ray(uv) / here;
    if (max(abs(at.x) / f.ground.x, abs(at.z) / f.ground.y) > 0.86) { return c; }
    let broken = smoothstep(0.30, 0.55, grain(point * 0.045));
    let warm = smoothstep(0.03, 0.10, (here - past) / here) * broken;
    let cool = smoothstep(0.03, 0.10, (here - other) / here) * broken;
    let much = mix(0.35, 1.0, smoothstep(0.5, 1.1, 1.0 / (here * f.look.w)));
    return mix(mix(c, f.inks[5].rgb * 1.25, cool * 0.30), min(c * 1.25 + 0.42 * f.inks[7].rgb, vec3f(1.0)), warm * 0.62 * much);
}

/// A light brush over the whole picture (Kuwahara): of four squares around it a
/// place takes the calmest one's colour. 36 samples. Only to compare.
fn dabs(uv: vec2f, wide: f32) -> vec3f {
    let px = wide * f.paint.w / f.size.xy;
    var best = drawn(uv);
    var least = 1e9;
    for (var k = 0; k < 4; k++) {
        let s = vec2f(f32(k & 1), f32(k >> 1u)) * 2.0 - 1.0;
        var sum = vec3f(0.0);
        var two = 0.0;
        var one = 0.0;
        for (var j = 0; j < 9; j++) {
            let c = drawn(uv + (vec2f(f32(j % 3), f32(j / 3)) + 0.25) * s * px);
            let l = luma(c);
            sum += c;
            one += l;
            two += l * l;
        }
        let v = two / 9.0 - one * one / 81.0;
        if (v < least) { least = v; best = sum / 9.0; }
    }
    return best;
}

/// A little blur at the top and bottom of a close view, and none within reach
/// of the run or a word. `style.w` is 0, so it is off: in the samples it only took
/// detail from the towers it blurred. To try it: only once zoomed in.
fn tilted(uv: vec2f) -> vec3f {
    let own = drawn(uv);
    let band = max(smoothstep(0.24, 0.0, uv.y), smoothstep(0.86, 1.0, uv.y));
    if (f.style.w * band < 0.02) { return own; }
    var keep = 0.0;
    let reach = f.paint.w / f.size.xy;
    for (var k = 0; k < 12; k++) {
        let a = f32(k) * 2.399963;
        keep = max(keep, nearer(uv + vec2f(cos(a), sin(a)) * sqrt((f32(k) + 0.5) / 12.0) * 30.0 * reach).y);
    }
    let r = f.style.w * band * (1.0 - smoothstep(0.0, 0.5, keep));
    var sum = own;
    var w = 1.0;
    for (var k = 0; k < 20; k++) {
        let a = f32(k) * 2.399963;
        let at = uv + vec2f(cos(a), sin(a)) * sqrt((f32(k) + 0.5) / 20.0) * r * reach;
        let g = 1.0 - nearer(at).y;
        sum += drawn(at) * g;
        w += g;
    }
    return sum / w;
}

fn printed(uv: vec2f, at: vec2f) -> vec3f {
    let px = f.paint.w / f.size.xy;
    let q = uv - 0.5;
    let point = at / f.paint.w;
    if (isBlock()) {
        var c = tilted(uv);
        if (way(3.0)) { c *= 1.0 - 0.25 * smoothstep(0.05, 0.5, outline(uv, 0.6)) * (1.0 - nearer(uv).y); }
        return c * (1.0 - dot(q, q) * 0.25);
    }
    let calm = 1.0 - clamp(nearer(uv).y, 0.0, 1.0);
    if (isPaint()) {
        var c = drawn(uv);
        if (isOil()) { c = rimmed(uv, point, c) * (1.0 - dot(q, q) * 0.30); }
        if (f.style.w > 0.0) { c = dabs(uv, f.style.w); }
        return c * (1.0 + (grain(point * 0.9) - 0.5) * 0.05);
    }
    let shake = (vec2f(grain(point * 0.09), grain(point * 0.09 + 50.0)) - 0.5) * 2.2 * px;
    let o = outline(uv + shake, 0.65);
    let press = 0.55 + 0.6 * grain(point * 0.05 + 7.0);
    let c = drawn(uv) * (0.955 + 0.07 * grain(point * 1.1));
    return mix(c, f.inks[1].rgb, 0.9 * smoothstep(0.045, 0.16, o * press) * calm);
}

// MARK: gouache, painted on the things themselves
//
// Every dab lies on the ground, on a tree or on a wall, at a place of the land:
// it turns with it, is hidden by what stands before it, and keeps its colour.
// `style.y` is how large dabs are, `style.z` how much their colours vary.

/// Four numbers, 0 to 1, for a cell of the ground.
fn die(c: vec2i, k: i32) -> vec4f {
    var v = vec4u(bitcast<u32>(c.x), bitcast<u32>(c.y), bitcast<u32>(k), 77u) * 1664525u + 1013904223u;
    v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
    v = v ^ (v >> vec4u(16u));
    v.x += v.y * v.w; v.y += v.z * v.x; v.z += v.x * v.y; v.w += v.y * v.z;
    return vec4f(v >> vec4u(8u)) / 16777216.0;
}

/// A paint in this light: warm in the sun, and in the shade cool, not black.
fn cooled(own: vec3f, t: f32, deep: f32, snow: f32) -> vec3f {
    if (isOil()) { return oiled(own, t, 0.55, snow, 0.6, 0.0); }
    let cool = mix(own * vec3f(0.42, 0.47, 0.66), f.inks[4].rgb, mix(deep, 0.42, snow));
    let warm = min(own * vec3f(1.12, 1.03, 0.86) + 0.035 * f.inks[7].rgb, vec3f(1.0));
    let c = mix(cool, warm, smoothstep(0.16, 0.52, t));
    return mix(c, min(c * 1.16 + 0.05 * f.inks[7].rgb, vec3f(1.0)), smoothstep(0.66, 0.92, t));
}

/// The same for oil: two planes with a hard edge and a burning colour along it,
/// the shade lit by the sky from the other side. `up` is how far it faces that.
fn oiled(own: vec3f, t: f32, up: f32, snow: f32, wood: f32, burn: f32) -> vec3f {
    let sky = mix(f.inks[4].rgb, f.inks[5].rgb, smoothstep(0.25, 0.8, up));
    let cool = mix(own * vec3f(0.30, 0.44, 0.62), sky, mix(mix(0.46, 0.20, wood), 0.66, snow)) * mix(0.72, 1.20, up);
    let warm = min(own * vec3f(1.22, 1.03, 0.78) + 0.05 * f.inks[7].rgb, vec3f(1.0));
    var c = mix(cool, mix(warm * vec3f(0.80, 0.72, 0.74), warm, smoothstep(0.50, 0.58, t)), smoothstep(0.27, 0.32, t));
    c = mix(c, f.trailEdge.rgb * (0.5 + luma(own)), 0.50 * burn * smoothstep(0.24, 0.29, t) * smoothstep(0.40, 0.33, t));
    return mix(c, min(c * 1.12 + 0.12 * f.inks[7].rgb, vec3f(1.0)), smoothstep(0.80, 0.88, t));
}

/// The same paint mixed a little differently: lighter or darker, warmer or
/// cooler, and now and then a fleck of another colour.
fn varied(c: vec3f, d: vec3f, much: f32) -> vec3f {
    let warm = (d.y - 0.5) * much;
    var o = c * (1.0 + (d.x - 0.5) * 0.75 * much) * vec3f(1.0 + 0.34 * warm, 1.0 + 0.06 * warm, 1.0 - 0.46 * warm);
    o = mix(o, mix(f.inks[7].rgb, f.inks[4].rgb, step(0.5, d.x)), 0.34 * much * smoothstep(0.90, 0.94, d.z));
    return min(o, vec3f(1.0));
}

/// Paler and bluer with distance, past what the camera looks at. In oil the
/// haze glows between the ridges, thicker low down, and what is near is dark.
fn airy(c: vec3f, p: vec3f) -> vec3f {
    let away = distance(p, f.eye.xyz) / f.look.w;
    if (isOil()) {
        let low = 1.0 - clamp(p.y / max(f.ground.z, 0.3), 0.0, 1.0);
        let a = 0.62 * smoothstep(-0.5, 9.0, (away - 1.0) * f.look.w + 1.6 * low);
        let side = dot(normalize(p.xz - f.eye.xz), normalize(f.look.xz - f.eye.xz));
        return mix(c * mix(vec3f(0.72, 0.78, 0.92), vec3f(1.0), smoothstep(-5.0, -0.6, (away - 1.0) * f.look.w)), mix(f.inks[5].rgb * 1.1, f.inks[6].rgb, smoothstep(0.90, 0.995, side)), a);
    }
    return mix(c, f.inks[6].rgb * vec3f(0.92, 0.97, 1.04), 0.46 * smoothstep(1.0, 1.9, away));
}

/// The middle of the plane a place lies in: the ground seen as a few flat faces.
fn plane(xz: vec2f, size: f32) -> vec2f {
    let q = xz / size;
    let i = vec2i(floor(q));
    var best = xz;
    var least = 9.0;
    for (var y = -1; y <= 1; y++) {
        for (var x = -1; x <= 1; x++) {
            let id = i + vec2i(x, y);
            let at = vec2f(id) + die(id, 9).xy;
            let l = distance(at, q);
            if (l < least) { least = l; best = at * size; }
        }
    }
    return best;
}

/// Less light at the foot of what stands here.
fn footed(uv: vec2f) -> vec3f { return pow(vec3f(mix(0.42, 1.0, textureSampleLevel(feetT, held, uv, 0.0).r)), vec3f(1.1, 1.0, 0.75)); }

/// The ground's paint at a place: what grows there, in its light, darker and
/// cooler in hollows. Drawn once, into the picture of the ground.
fn pigment(xz: vec2f) -> vec3f {
    let s = shade(xz);
    var n = vec3f(s.z, sqrt(max(0.0, 1.0 - s.z * s.z - s.w * s.w)), s.w);
    let k = kind(xz, n.y, 0.8);
    var own = coloured(k);
    let bare = (1.0 - k.wood) * (1.0 - k.snow) * (1.0 - k.water) * (1.0 - k.town);
    // Grass is never one green, nor rock one grey.
    let wide = noise(vec3f(xz * 0.55, 0.63)).x;
    own = mix(own, mix(f.inks[2].rgb, f.lawn.rgb, step(0.5, wide)), 1.5 * abs(wide - 0.5) * bare);
    let bend = (noise(vec3f(xz * 2.7, 0.21)).xy - 0.5) * 0.05;
    let p = vec3f(xz.x, s.y + 0.012, xz.y);
    var c: vec3f;
    let left = depth(textureSampleLevel(openT, held, corner(xz), 0.0).r, 1.0, own);
    if (isOil()) {
        let a = shade(plane(xz + bend, mix(0.62, 0.42, k.rock)));
        let b = shade(plane(xz - bend, 0.20));
        let flat_ = a.zw * 0.50 + b.zw * 0.50;
        let m = mix(s.zw, flat_, mix(0.80, 0.35, k.snow)) * mix(1.25, 1.0, k.snow);
        n = vec3f(m.x, sqrt(max(0.05, 1.0 - dot(m, m))), m.y);
        let reach = smoothstep(0.42, 0.58, lit(vec3f(p.x + bend.x, p.y, p.z + bend.y)));
        let t = facing(n) * 1.30 * mix(0.10, 1.0, reach);
        c = oiled(own * (0.88 + 0.24 * wide), mix(t, 0.62, k.water), clamp(0.5 - 0.9 * dot(n.xz, normalize(f.sun.xz)), 0.0, 1.0), k.snow, k.wood, 1.0 - 0.6 * k.snow);
        // Crests catch the light, and the valleys sink.
        let crest = smoothstep(0.79, 0.90, textureSampleLevel(openT, held, corner(xz), 0.0).r);
        c = mix(c, min(c * 1.35 + 0.16 * f.inks[7].rgb, vec3f(1.0)), crest * mix(0.35, 0.9, reach) * (1.0 - 0.5 * k.wood));
        // The hairs of the brush that laid each plane in.
        c *= 0.86 + 0.28 * mix(strokes(xz, 1.0), strokes(xz, 0.45), 0.5) * (1.0 - 0.5 * k.snow);
        c *= pow(vec3f(min(left, 1.0)), mix(vec3f(1.25, 1.0, 0.72), vec3f(0.7, 0.5, 0.3), k.snow));
        // The glow of the sky lies on the water in the distance.
        return mix(c, mix(f.water.rgb, f.inks[6].rgb, 0.5 * smoothstep(0.55, 0.75, noise(vec3f(xz.x * 0.35, 0.4, xz.y * 1.9)).x)), k.water);
    }
    c = cooled(own, mix(facing(n) * 1.3 * lit(p), 0.7, k.water * 0.8), mix(0.40, 0.30, k.wood), k.snow);
    c *= mix(vec3f(1.0), pow(vec3f(left), vec3f(1.15, 1.0, 0.78)), mix(0.85, 0.45, k.snow));
    return mix(c, f.water.rgb, k.water * 0.8);
}

fn painting(xz: vec2f) -> vec3f { return pigment(xz); }

/// What a dab must know of the ground under it: wood, rock, water, snow.
fn sorts(xz: vec2f) -> vec4f {
    let s = shade(xz);
    let k = kind(xz, sqrt(max(0.0, 1.0 - s.z * s.z - s.w * s.w)), 0.8);
    return vec4f(k.wood, k.rock, k.water, k.snow);
}

struct Dab {
    @builtin(position) at: vec4f,
    @location(0) p: vec3f,
    /// Along it and across it, -1 to 1.
    @location(1) q: vec2f,
    @location(2) @interpolate(flat) c: vec3f,
    @location(3) @interpolate(flat) seed: f32,
}

const SIDE = 84;

fn nowhere() -> Dab { return Dab(vec4f(0.0, 0.0, -2.0, 1.0), vec3f(0.0), vec2f(0.0), vec3f(0.0), 0.0); }

/// Dabs on the ground, made from their number alone: three sizes, each twice the
/// next, in three coats, on cells of the land around the place looked at. Which
/// sizes there are follows the camera's distance; the smallest grows in and the
/// largest goes as it moves, so none ever appears at once.
@vertex fn dab_v(@builtin(vertex_index) i: u32, @builtin(instance_index) which: u32) -> Dab {
    let n = SIDE * SIDE;
    let level = i32(which) / (n * 3);
    let coat = (i32(which) / n) % 3;
    let cell = i32(which) % n;
    let want = log2(f.style.y * select(27.0, 36.0, isOil()) * f.paint.w * f.size.w * f.look.w);
    let e = floor(want) + 1.0 - f32(level);
    let long = exp2(e);
    let share = fract(want);
    var there = 1.0;
    if (level == 0) { there = smoothstep(0.0, 0.3, share); }
    if (level == 2) { there = smoothstep(1.0, 0.7, share) * select(1.0, 0.0, isOil()); }
    let gap = long * 0.60;
    let ahead = normalize(f.look.xz - f.eye.xz) * gap * f32(SIDE) * 0.12;
    let id = vec2i(floor((f.look.xz + ahead) / gap)) + vec2i(cell % SIDE, cell / SIDE) - SIDE / 2;
    let d = die(id, i32(e) * 4 + coat);
    let more = die(id, i32(e) * 4 + coat + 1000);
    let xz = (vec2f(id) + d.xy) * gap;
    let edge = max(abs(xz.x) / f.ground.x, abs(xz.y) / f.ground.y);
    if (edge > 0.925 || there <= 0.0) { return nowhere(); }
    let s = shade(xz);
    let middle = vec3f(xz.x, s.y, xz.y);
    let pixel = distance(middle, f.eye.xyz) * f.size.w * f.paint.w;
    // Far away only the large ones are left.
    there *= smoothstep(4.0, 7.5, long / pixel);
    if (there <= 0.0) { return nowhere(); }
    let uv = xz / f.ground.xy * 0.5 + 0.5;
    let sort_ = textureSampleLevel(lightT, held, uv, 0.0);
    let k = Kind(sort_.x, sort_.y, sort_.w, sort_.z, 0.0, 0.0);
    // Down a slope; on level ground whichever way the hand went there.
    let hand = noise(vec3f(xz * 0.35, 0.9)).x * 12.0;
    // Snow is dragged across the slope.
    let fall = mix(s.zw, vec2f(-s.w, s.z), smoothstep(0.5, 0.8, k.snow) * 0.8);
    var way_ = normalize(mix(vec2f(cos(hand), sin(hand)), fall / max(length(s.zw), 1e-3), smoothstep(0.12, 0.35, length(s.zw))) + vec2f(1e-3, 0.0));
    way_ = mix(way_, vec2f(1.0, 0.12), k.water);
    let turn = (d.z - 0.5) * mix(1.5, 0.3, k.water);
    way_ = normalize(vec2f(way_.x * cos(turn) - way_.y * sin(turn), way_.x * sin(turn) + way_.y * cos(turn)));
    let half_ = long * 0.5 * (0.70 + 0.75 * d.w) * there;
    let thin = mix(mix(mix(mix(0.44, 0.72, k.wood), 0.36, k.rock), 0.30, k.snow), select(0.22, 0.13, isOil()), k.water) * (0.8 + 0.5 * more.w);
    let q = array<vec2f, 6>(vec2f(-1.0, -1.0), vec2f(-1.0, 1.0), vec2f(1.0, -1.0), vec2f(1.0, -1.0), vec2f(-1.0, 1.0), vec2f(1.0, 1.0))[i % 6u];
    let at = xz + (way_ * q.x + vec2f(-way_.y, way_.x) * q.y * thin) * half_;
    let p = vec3f(at.x, max(shade(at).y, s.y - half_ * 0.6) + 0.002, at.y);
    // Its one colour is the picture's at a place close by, so the edges of light
    // and wood are broken as a hand breaks them.
    let near = uv + (more.yz - 0.5) * long * select(0.45, 0.14, isOil()) / f.ground.xy;
    let size_ = vec2f(textureDimensions(colourT));
    var own = textureSampleLevel(colourT, held, near, clamp(log2(long * 0.22 / (2.0 * f.ground.x) * size_.x), 0.0, 4.0)).rgb * footed(uv);
    // Light sky here and there in the water.
    own = mix(own, f.inks[6].rgb, select(0.28, 0.18, isOil()) * step(0.80, more.y) * k.water);
    let c = airy(varied(own, more.xyz, f.style.z * (1.0 - 0.45 * k.snow) * (1.0 - 0.4 * k.water)), p);
    return Dab(closer(p, 0.02 + half_ * 0.25), p, q, c, d.z * 61.0 + d.w * 17.0);
}

/// The shape a loaded brush leaves: hairs that run out at its end, a full start.
fn brush(q: vec2f, seed: f32) -> vec2f {
    let hair = grain(vec2f(q.y * 4.5 + seed, q.x * 0.9 + seed * 1.7));
    let rim = abs(q.y) + 0.30 * (grain(vec2f(q.x * 1.8 + seed, seed)) - 0.4);
    let end = abs(q.x) + (hair - 0.42) * select(0.30, 0.95, q.x > 0.0);
    return vec2f((1.0 - smoothstep(0.80, 0.98, rim)) * (1.0 - smoothstep(0.78, 0.98, end)), hair);
}

/// Paint that lies thick: its hairs and its rim catch the light.
fn raised(c: vec3f, q: vec2f, hair: f32) -> vec3f {
    let rim = smoothstep(0.35, 0.8, abs(q.y)) * sign(q.y);
    return min(c * (1.0 + (hair - 0.5) * select(0.26, 0.44, isOil()) + rim * 0.09), vec3f(1.0));
}

@fragment fn dab_f(v: Dab) -> Solid {
    let b = brush(v.q, v.seed);
    if (b.x < 0.02) { discard; }
    return solid(raised(v.c, v.q, b.y), b.x * 0.97, v.p);
}

/// The leaves of a plant, in a few dabs that hang on its body at places of their
/// own and face the eye, so its outline is always the brush's.
@vertex fn leaf_v(@builtin(vertex_index) i: u32, @location(0) place: vec4f, @location(1) kind_: vec4f) -> Dab {
    let shape = u32(kind_.w + 0.5);
    let k = i / 6u;
    let away = distance(place.xyz, f.eye.xyz);
    let form = f.shapes[max(shape, 1u) - 1u];
    let isCone = shape == 0u;
    let high_ = select(form.w, (f.plantB.x + f.plantA.w) * f.plantB.z, isCone) * place.w;
    let wide = select(max(form.x, form.y), f.plantA.x * f.plantB.y, isCone) * place.w;
    // Small on the screen: fewer and larger.
    let few = high_ / (away * f.size.w * f.paint.w) < 7.0;
    let most = select(select(5u, 8u, isCone), 4u, few);
    if (k >= most || place.w <= 0.0) { return nowhere(); }
    let d = die(vec2i(vec2f(place.xz) * 4096.0), i32(k));
    let t = (f32(k) + 0.35 + 0.3 * d.x) / f32(most);
    let a = kind_.x + f32(k) * 2.4 + d.y;
    let r = wide * select(sqrt(max(0.05, 1.0 - (2.0 * t - 1.0) * (2.0 * t - 1.0))) * 0.75, 0.86 * (1.0 - t), isCone);
    let out = vec3f(cos(a), 0.0, sin(a));
    let middle = place.xyz + out * r + vec3f(0.0, high_ * mix(0.12, 1.0, t), 0.0);
    let right = normalize(f.right.xyz);
    let up = normalize(f.up.xyz);
    let hang = out + vec3f(0.0, select(0.25, -0.75, isCone), 0.0);
    let on = vec2f(dot(hang, right), dot(hang, up)) + vec2f(1e-3, 0.0);
    let way_ = normalize(on);
    let big = select(1.0, 1.45, few) * (0.85 + 0.4 * d.z);
    let half_ = big * select(wide * 0.72, wide * mix(0.95, 0.42, t), isCone);
    let thin = select(0.80, 0.52, isCone);
    let q = array<vec2f, 6>(vec2f(-1.0, -1.0), vec2f(-1.0, 1.0), vec2f(1.0, -1.0), vec2f(1.0, -1.0), vec2f(-1.0, 1.0), vec2f(1.0, 1.0))[i % 6u];
    let o = (way_ * q.x + vec2f(-way_.y, way_.x) * q.y * thin) * half_;
    let p = middle + right * o.x + up * o.y;
    let n = normalize(out + vec3f(0.0, 0.45 + 0.8 * t, 0.0));
    let sun = facing(n) * 1.15 * mix(0.25, 1.0, lit(place.xyz + vec3f(0.0, t * high_ + 0.02, 0.0))) * under(place.xyz);
    var c = cooled(f.plants[u32(kind_.y + 0.5)].rgb, sun + (d.x - 0.5) * select(0.25, 0.10, isOil()) + select(0.0, 0.30 * (t - 0.5), isOil()), 0.30, f.clouds.w * 0.15);
    c = varied(c, vec3f(d.xy, d.z * select(1.0, 0.8, isOil())), f.style.z * 1.25) * mix(0.66, 1.10, t);
    // Snow lies on some of its boughs.
    c = mix(c, cooled(f.inks[3].rgb, sun, 0.4, 1.0), f.clouds.w * select(0.8, 0.30, few) * step(select(0.70, 0.78, isOil()), d.w * 0.6 + t * 0.45) * step(0.3, kind_.z));
    // The last light on the tops.
    if (isOil()) { c = mix(c, min(c + 0.40 * f.inks[7].rgb, vec3f(1.0)), step(0.74, t) * smoothstep(0.35, 0.6, sun) * 0.45); }
    return Dab(closer(p, half_ * 0.5), p, q, airy(c, p), d.z * 61.0 + d.w * 17.0);
}

/// Its edge goes to the four samples of a pixel (alpha to coverage), so the
/// dabs of many trees need no order.
@fragment fn leaf_f(v: Dab) -> Solid {
    let b = brush(v.q, v.seed);
    if (b.x < 0.10) { discard; }
    return Solid(vec4f(raised(v.c, v.q, b.y), b.x), vec4f(1.0 / distance(v.p, f.eye.xyz), 0.0, 0.0, 1.0));
}

/// Dabs in one plane: of those that lie over a place the topmost one's numbers.
fn splotch(q: vec2f) -> vec3f {
    let i = vec2i(floor(q));
    var best = vec3f(0.5);
    var top = -1.0;
    for (var y = -1; y <= 1; y++) {
        for (var x = -1; x <= 1; x++) {
            let id = i + vec2i(x, y);
            let d = die(id, 5);
            let o = q - vec2f(id) - d.xy;
            let turn = (d.z - 0.5) * 1.4;
            let u = vec2f(o.x * cos(turn) + o.y * sin(turn), (o.y * cos(turn) - o.x * sin(turn)) * 1.7);
            if (d.w > top && dot(u, u) < 0.85) { top = d.w; best = die(id, 6).xyz; }
        }
    }
    return best;
}

/// A sky in broad strokes that belong to the land and turn with it; its light
/// stands behind what is looked at. Around the ground there is the same paint.
fn heaven(d: vec3f) -> vec3f {
    let round_ = atan2(d.x, d.z);
    let to = normalize(f.look.xyz - f.eye.xyz);
    let s = strewn(vec2f(round_ * 4.0, d.y * 9.0));
    let t = strewn(vec2f(round_ * 9.0 + 40.0, d.y * 19.0));
    // How far over the middle of the view, and beside it.
    let up = d.y - to.y + (s.x - 0.5) * 0.10 + (t.x - 0.5) * 0.05;
    let level = normalize(d.xz);
    let beside_ = (level.x * to.z - level.y * to.x) / length(to.xz) + (s.y - 0.5) * 0.10;
    var c = mix(f.paving.rgb, f.inks[6].rgb, smoothstep(-0.30, 0.02, up));
    c = mix(c, mix(f.inks[6].rgb, f.inks[5].rgb, 0.60), smoothstep(0.12, 0.26, up));
    c = mix(c, f.inks[5].rgb, smoothstep(0.26, 0.46, up));
    if (isOil()) {
        c = mix(mix(f.inks[4].rgb, f.inks[5].rgb, 0.45) * 0.9, f.paving.rgb, 0.25);
        c = mix(c, mix(f.inks[5].rgb, f.inks[6].rgb, 0.55), smoothstep(-0.34, -0.06, up));
        c = mix(c, mix(f.inks[5].rgb, f.inks[6].rgb, 0.30), smoothstep(0.08, 0.22, up));
        c = mix(c, f.inks[5].rgb * 0.85, smoothstep(0.20, 0.46, up));
        c = mix(c, mix(f.inks[4].rgb, f.inks[5].rgb, 0.6), smoothstep(0.14, 0.50, abs(beside_)) * 0.6);
        let glow = exp(-(beside_ * beside_ * 9.0 + (up - 0.08) * (up - 0.08) * 30.0));
        c = mix(mix(c, f.inks[6].rgb, smoothstep(0.05, 0.5, glow)), f.inks[7].rgb, smoothstep(0.35, 0.95, glow));
    }
    let cloud = smoothstep(0.54, 0.60, noise(vec3f(round_ * 0.5, 0.3, d.y * 2.4)).x + (s.z - 0.5) * 0.10) * smoothstep(0.02, 0.10, up);
    c = mix(c, f.inks[7].rgb, cloud * select(0.75, 0.35, isOil()));
    return varied(c, t, f.style.z * 0.45) * (0.94 + 0.12 * t.y);
}

/// `splotch` with a brush's own edge: strokes along the first direction.
fn strewn(q: vec2f) -> vec3f {
    let i = vec2i(floor(q));
    var best = vec3f(0.5);
    var top = -1.0;
    for (var y = -1; y <= 1; y++) {
        for (var x = -1; x <= 1; x++) {
            let id = i + vec2i(x, y);
            let d = die(id, 11);
            let o = q - vec2f(id) - d.xy;
            let turn = (d.z - 0.5) * 0.9;
            let u = vec2f(o.x * cos(turn) + o.y * sin(turn), (o.y * cos(turn) - o.x * sin(turn)) * 2.6) / 0.95;
            if (d.w > top && max(abs(u.x), abs(u.y)) < 1.1) {
                let b = brush(u, d.z * 47.0);
                if (b.x > 0.5) { top = d.w; best = die(id, 12).xyz * 0.8 + 0.2 * b.y; }
            }
        }
    }
    return best;
}
