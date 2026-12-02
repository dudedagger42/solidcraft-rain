// Rain on a frosted window over a city at night.
//
// The all-in-one build simulated the drops on the CPU (vendor/egui-glass/src/rain.rs) and drew
// them with vendor/egui-glass/src/sky.rs. Here the simulation is a grid of cells kept in the
// shader "state": one drop at most per cell, stepped once a frame.
//
// Lengths are in window heights: x across from the left (0 to the aspect), y down from the top.
//
// The state grid (512 x 320 texels):
//   rows 0..63   the drop cells, CELL wide and tall; cell (cx, cy) is texel (cx, cy).
//                x, y = where the drop is in its cell (0..1), z = its radius (0: no drop),
//                w = its speed down (0: at rest).
//   rows 64..319 the wiped map, 512 x 256 over the whole view: r = how clear the fog is there.

const CELL: f32 = 0.02;
const CELL_ROWS: i32 = 52;      // down to y = 1.04, so a drop runs off before it is taken away
const CELL_COLS: i32 = 256;
const WIPED_TOP: i32 = 64;
const WIPED_SIZE: vec2<f32> = vec2<f32>(512.0, 256.0);

const R_STICK: f32 = 0.0075;    // drops this size and up slide
const R_STOP: f32 = 0.0055;
const R_MAX: f32 = 0.017;
const DRIZZLE: f32 = 3.0;       // new drops a second over a square window, at the least amount
const DOWNPOUR: f32 = 400.0;    // and at the most
const SLIDE: f32 = 1.3;
const REFOG: f32 = 7.0;         // seconds a wiped trail takes to fog over
const DT: f32 = 0.0333333;      // one step; the host steps about 30 times a second

fn hash2(p: vec2<f32>) -> f32 {
    var q = fract(p * vec2<f32>(123.34, 456.21));
    q += dot(q, q + 45.32);
    return fract(q.x * q.y);
}

// A random number for cell c this frame; salt picks one of several.
fn rnd(c: vec2<i32>, salt: f32) -> f32 {
    let f = vec2<f32>(fract(sc.frame * 0.618034) * 311.7, fract(sc.frame * 0.754878) * 173.3);
    return hash2(vec2<f32>(c) + f + vec2<f32>(salt * 17.13, salt * 3.71));
}

fn aspect() -> f32 {
    return clamp(sc.size.x / max(sc.size.y, 1.0), 0.25, 4.0);
}

fn cube(r: f32) -> f32 {
    return r * r * r;
}

// A drop one step on: a heavy one speeds up towards its weight's speed and moves down its cell.
fn moved(d: vec4<f32>) -> vec4<f32> {
    if d.z <= 0.0 || (d.z < R_STICK && d.w <= 0.0) {
        return d;
    }
    let target_speed = (0.13 + 32.0 * max(d.z - R_STOP, 0.0)) * SLIDE;
    let speed = d.w + (target_speed - d.w) * min(DT * 3.0, 1.0);
    // Less than a cell a step, so the cell below always catches it.
    let step_cells = min(speed * DT / CELL, 0.95);
    return vec4<f32>(d.x, d.y + step_cells, d.z, speed);
}

fn cell_at(c: vec2<i32>, cols: i32) -> vec4<f32> {
    if c.x < 0 || c.y < 0 || c.x >= cols || c.y >= CELL_ROWS {
        return vec4<f32>(0.0);
    }
    return textureLoad(sc_state_prev, c, 0);
}

fn step_cell(c: vec2<i32>) -> vec4<f32> {
    let cols = min(i32(ceil(aspect() / CELL)), CELL_COLS);
    if c.x >= cols || c.y >= CELL_ROWS {
        return vec4<f32>(0.0);
    }
    // The first frame: the glass has been rained on for a while already.
    if sc.frame < 0.5 {
        if rnd(c, 1.0) < 0.5 * clamp(sc.settings.x / 60.0, 0.0, 1.6) {
            let s = rnd(c, 2.0);
            return vec4<f32>(rnd(c, 3.0), rnd(c, 4.0), 0.0014 + 0.0048 * s * s, 0.0);
        }
        return vec4<f32>(0.0);
    }
    let was = cell_at(c, cols);
    let mine = moved(was);
    let leaving = mine.z > 0.0 && mine.y >= 1.0;
    var d = vec4<f32>(0.0);
    if mine.z > 0.0 && !leaving {
        d = mine;
        if d.w > 0.0 {
            // A sliding drop wanders a little.
            d.x = clamp(d.x + (rnd(c, 5.0) - 0.5) * 0.12, 0.08, 0.92);
        }
    } else if leaving && rnd(c, 6.0) < 0.6 {
        // More often than not a bead stays behind, the size of fine spray.
        d = vec4<f32>(clamp(mine.x + (rnd(c, 7.0) - 0.5) * 0.3, 0.05, 0.95), rnd(c, 8.0) * 0.6, 0.0016 + 0.0014 * rnd(c, 9.0), 0.0);
    }
    // The drop above slides in: it takes this cell's drop with it, and goes a little faster.
    let above = moved(cell_at(c - vec2<i32>(0, 1), cols));
    if above.z > 0.0 && above.y >= 1.0 {
        var r = above.z;
        var speed = above.w;
        if d.z > 0.0 {
            r = min(pow(cube(r) + cube(d.z), 1.0 / 3.0), R_MAX);
            speed = max(speed, d.w) + 0.06;
        }
        d = vec4<f32>(above.x, above.y - 1.0, r, speed);
    } else if d.z > 0.0 && was.z > 0.0 {
        // Drops that touch become one, where the heavier one was. A sliding drop always wins.
        let here = (vec2<f32>(c) + was.xy) * CELL;
        let i_slide = was.w > 0.0 || was.z >= R_STICK;
        var water = cube(d.z);
        var taken = false;
        for (var dy = -1; dy <= 1; dy++) {
            for (var dx = -1; dx <= 1; dx++) {
                if dx == 0 && dy == 0 {
                    continue;
                }
                let n = cell_at(c + vec2<i32>(dx, dy), cols);
                if n.z <= 0.0 {
                    continue;
                }
                let there = (vec2<f32>(c + vec2<i32>(dx, dy)) + n.xy) * CELL;
                if distance(here, there) >= (was.z + n.z) * 0.85 {
                    continue;
                }
                let n_slides = n.w > 0.0 || n.z >= R_STICK;
                let n_first = dy < 0 || (dy == 0 && dx < 0);
                let n_wins = (n_slides && !i_slide) || (n_slides == i_slide && (n.z > was.z || (n.z == was.z && n_first)));
                if n_wins {
                    taken = true;
                } else {
                    water += cube(n.z);
                }
            }
        }
        if taken {
            d = vec4<f32>(0.0);
        } else {
            d.z = min(pow(water, 1.0 / 3.0), R_MAX);
        }
    }
    // New rain: mostly fine spray, now and then a fat drop. It joins a drop already in the cell.
    let amount = clamp(sc.settings.x / 100.0, 0.0, 1.0);
    if amount > 0.0 {
        let rate = DRIZZLE * pow(DOWNPOUR / DRIZZLE, amount);
        if rnd(c, 10.0) < rate * CELL * CELL * DT {
            let size = rnd(c, 11.0);
            var r = 0.0014 + 0.0048 * size * size;
            if rnd(c, 12.0) < 0.035 {
                r = 0.0065 + 0.004 * size;
            }
            if d.z > 0.0 {
                d.z = min(pow(cube(d.z) + cube(r), 1.0 / 3.0), R_MAX);
            } else {
                d = vec4<f32>(rnd(c, 13.0), rnd(c, 14.0), r, 0.0);
            }
        }
    }
    return d;
}

fn step_wiped(t: vec2<i32>) -> vec4<f32> {
    if sc.frame < 0.5 {
        return vec4<f32>(0.0);
    }
    let cols = min(i32(ceil(aspect() / CELL)), CELL_COLS);
    let window = (vec2<f32>(t - vec2<i32>(0, WIPED_TOP)) + 0.5) / WIPED_SIZE;
    let q = window * vec2<f32>(aspect(), 1.0);
    var w = max(textureLoad(sc_state_prev, t, 0).r - DT / REFOG, 0.0);
    let texel = vec2<f32>(aspect(), 1.0) / WIPED_SIZE;
    let cell = vec2<i32>(floor(q / CELL));
    for (var dy = -1; dy <= 1; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
            let c = cell + vec2<i32>(dx, dy);
            let d = cell_at(c, cols);
            if d.z <= 0.0 || d.w <= 0.0 {
                continue;
            }
            // The drop wipes the glass along its way this step, 0.7 of its radius each side.
            let at = (vec2<f32>(c) + d.xy) * CELL;
            let half = max(d.z * 0.7, texel.x * 0.5);
            let down = q.y - at.y;
            if down >= -texel.y && down <= d.w * DT + texel.y {
                let edge = 1.0 - min(abs(q.x - at.x) / half, 1.0);
                w = max(w, min(edge * 1.6, 1.0));
            }
        }
    }
    return vec4<f32>(w, 0.0, 0.0, 1.0);
}

fn state(px: ScStatePixel) -> vec4<f32> {
    let t = vec2<i32>(px.texel);
    if t.y >= WIPED_TOP {
        return step_wiped(t);
    }
    return step_cell(t);
}

// ---- drawing: vendor/egui-glass/src/sky.rs, fn rain ----

struct Wet {
    bend: vec2<f32>,
    drop: f32,
}

// The drops near q: each is a lens; a sliding one is a head with a tail above it.
fn drops_at(q: vec2<f32>) -> Wet {
    var out: Wet;
    out.bend = vec2<f32>(0.0);
    out.drop = 0.0;
    let cols = min(i32(ceil(aspect() / CELL)), CELL_COLS);
    let cell = vec2<i32>(floor(q / CELL));
    for (var dy = -1; dy <= 2; dy++) {
        for (var dx = -1; dx <= 1; dx++) {
            let c = cell + vec2<i32>(dx, dy);
            if c.x < 0 || c.y < 0 || c.x >= cols || c.y >= CELL_ROWS {
                continue;
            }
            let d = textureLoad(sc_state, c, 0);
            let r = d.z;
            if r <= 0.0 {
                continue;
            }
            let stretch = select(0.0, min(d.w * 2.2, 0.9), d.w > 0.0);
            var v = q - (vec2<f32>(c) + d.xy) * CELL;
            if v.y < 0.0 {
                v.y = v.y / (1.0 + stretch * 1.4);
                v.x *= 1.0 + clamp(-v.y / r, 0.0, 1.0) * 0.3;
            }
            let len = length(v);
            if len >= r {
                continue;
            }
            let inside = 1.0 - smoothstep(r * 0.72, r, len);
            if inside > out.drop {
                out.drop = inside;
                out.bend = v / r * inside;
            }
        }
    }
    return out;
}

// The wiped map at window (0..1 across the view), blended between its texels.
fn wiped_at(window: vec2<f32>) -> f32 {
    let p = clamp(window, vec2<f32>(0.0), vec2<f32>(1.0)) * WIPED_SIZE - 0.5;
    let i = vec2<i32>(floor(p));
    let f = p - floor(p);
    let lo = vec2<i32>(0, 0);
    let hi = vec2<i32>(WIPED_SIZE) - vec2<i32>(1, 1);
    let top = vec2<i32>(0, WIPED_TOP);
    let a = textureLoad(sc_state, clamp(i, lo, hi) + top, 0).r;
    let b = textureLoad(sc_state, clamp(i + vec2<i32>(1, 0), lo, hi) + top, 0).r;
    let c = textureLoad(sc_state, clamp(i + vec2<i32>(0, 1), lo, hi) + top, 0).r;
    let d = textureLoad(sc_state, clamp(i + vec2<i32>(1, 1), lo, hi) + top, 0).r;
    return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// The picture as screen values (the all-in-one did its sums on those), frosted: a few taps turned
// by a per-pixel angle.
fn frosted(uv: vec2<f32>, lod: f32, spread: f32, grain: f32) -> vec3<f32> {
    var sum = vec3<f32>(0.0);
    for (var i = 0; i < 7; i++) {
        let a = f32(i) * 2.399963 + grain * 6.2831853;
        let at = sqrt((f32(i) + 0.5) / 7.0) * spread;
        let tap = textureSampleLevel(city, sc_clamp, uv + vec2<f32>(cos(a), sin(a) * aspect()) * at, lod).rgb;
        sum += pow(tap, vec3<f32>(1.0 / 2.2));
    }
    return sum / 7.0;
}

fn background(px: ScPixel) -> vec4<f32> {
    let window = px.uv;
    // The picture covers the view from its centre.
    let picture = vec2<f32>(textureDimensions(city, 0));
    let scale = max(sc.size.x / picture.x, sc.size.y / picture.y);
    let half = sc.size / scale / picture * 0.5;
    let uv = vec2<f32>(0.5) + (window - vec2<f32>(0.5)) * 2.0 * half;

    let q = window * vec2<f32>(aspect(), 1.0);
    let wet = drops_at(q);
    let drop = clamp(wet.drop, 0.0, 1.0);
    let trail = wiped_at(window);
    let bend = wet.bend;
    // Each drop is a lens: it shows the city upside down and small, and nearly sharp.
    let see = uv - bend * vec2<f32>(0.2 / aspect(), 0.2);
    let clear = max(trail * 0.72, drop);
    // The Fog slider: 1 is the 4.0 look, 0 is clear glass with only the drops on it.
    let fogginess = clamp(sc.settings.z / 100.0, 0.0, 1.0);
    let lod = mix(mix(0.6, 5.6, fogginess), 0.6, clear);
    let spread = mix(mix(0.0008, 0.024, fogginess), 0.0008, clear);
    let grain = hash2(floor(px.position));
    var c3 = frosted(see, lod, spread, grain);
    // The fog on the glass, gone where the water has wiped it.
    let fog = vec3<f32>(0.2, 0.22, 0.28) + c3 * 0.3;
    let wiped = c3 * 1.04 + vec3<f32>(0.05, 0.055, 0.07);
    c3 = mix(mix(wiped, c3 * 0.85 + fog * 0.62, fogginess), wiped, clear);
    let len = length(bend);
    c3 += c3 * 0.35 * drop + vec3<f32>(0.035, 0.04, 0.05) * drop;
    let rim = smoothstep(0.55, 1.0, len) * drop;
    c3 *= 1.0 - rim * clamp(-bend.y / max(len, 1e-3), 0.0, 1.0) * 0.45;
    let crescent = smoothstep(0.45, 0.95, len) * clamp(bend.y / max(len, 1e-3), 0.0, 1.0);
    c3 += vec3<f32>(0.5, 0.48, 0.44) * crescent * crescent * drop * 0.5;
    let shine = 1.0 - smoothstep(0.0, 0.25, length(bend + vec2<f32>(0.25, 0.4)));
    c3 += vec3<f32>(0.5, 0.52, 0.58) * shine * drop;
    let brightness = clamp(sc.settings.y / 100.0, 0.0, 1.0);
    let gain = 0.12 + 0.88 * brightness * brightness;
    c3 = clamp(c3 * gain, vec3<f32>(0.0), vec3<f32>(1.0));
    return vec4<f32>(pow(c3, vec3<f32>(2.2)), 1.0);
}
