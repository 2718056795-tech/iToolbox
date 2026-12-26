// ISO 10303-21 instance syntax and ISO 10303-42 bounded wireframe geometry.
// occt-import-js supplies the tessellated solid model. These independent
// presentation curves are emitted only from geometric sets or wireframe reps.
const MAX_BYTES = 24 * 1024 * 1024;
const MAX_RECORDS = 200000;
const MAX_SEGMENTS = 100000;
const MAX_GROUPS = 256;
const MAX_VISITS = 200000;
const MAX_DEPTH = 48;
const DEFAULT_COLOR = 0x6dbbb2;
const TAU = 2 * Math.PI;
class StepIndexLimit extends Error {}
const ref = value => value?.ref;
const type = value => value?.type;
const isSet = kind => kind === 'GEOMETRIC_CURVE_SET' || kind === 'GEOMETRIC_SET';
const xyz = (x, y, z) => [x, y, z];
const zero = xyz(0, 0, 0);
const axes = [xyz(1, 0, 0), xyz(0, 1, 0), xyz(0, 0, 1)];
const identity = { origin: zero, axes };
const add = (a, b) => a.map((value, index) => value + b[index]);
const sub = (a, b) => a.map((value, index) => value - b[index]);
const mul = (a, scale) => a.map(value => value * scale);
const dot = (a, b) => a.reduce((sum, value, index) => sum + value * b[index], 0);
const cross = (a, b) => xyz(a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]);
const applyAxes = (basis, v) => basis[0].map((value, index) => value * v[0] + basis[1][index] * v[1] + basis[2][index] * v[2]);
const place = (frame, v) => add(frame.origin, applyAxes(frame.axes, v));
const compose = (a, b) => ({ origin: place(a, b.origin), axes: b.axes.map(axis => applyAxes(a.axes, axis)) });
const inversePlacement = frame => ({
    origin: frame.axes.map(axis => -dot(axis, frame.origin)),
    axes: axes.map((_, column) => frame.axes.map(row => row[column]))
});
function normalize(vector) {
    if (!vector) return undefined;
    const norm = Math.hypot(...vector);
    return Number.isFinite(norm) && norm > 0 ? vector.map(value => value / norm) : undefined;
}

export function readStepInstances(source) {
    const records = new Map();
    let inData = false;
    let foundData = false;
    let start = 0;
    let statement = '';
    for (let cursor = 0; cursor < source.length; cursor++) {
        const char = source[cursor];
        if (char === "'") {
            while (++cursor < source.length) {
                if (source[cursor] !== "'") continue;
                if (source[cursor + 1] !== "'") break;
                cursor++;
            }
        } else if (char === '/' && source[cursor + 1] === '*') {
            const end = source.indexOf('*/', cursor + 2);
            if (end < 0) throw Error('STEP comment');
            statement += source.slice(start, cursor) + ' ';
            cursor = end + 1;
            start = cursor + 1;
        } else if (char === ';') {
            const row = (statement + source.slice(start, cursor)).trim();
            statement = '';
            start = cursor + 1;
            if (/^DATA\s*(?:\(|$)/i.test(row)) {
                foundData = inData = true;
                continue;
            }
            if (/^ENDSEC$/i.test(row)) {
                inData = false;
                continue;
            }
            if (!inData || row[0] !== '#') continue;
            const entity = /^#(\d{1,9})\s*=\s*/.exec(row);
            if (!entity) continue;
            const id = Number(entity[1]);
            if (!id || records.has(id)) throw Error('STEP instance identifier');
            if (records.size >= MAX_RECORDS) throw new StepIndexLimit('STEP instance limit');
            records.set(id, row.slice(entity[0].length));
        }
    }
    if (!foundData || inData) throw Error('STEP data section');
    return records;
}

export function readStepRecord(source) {
    // Sticky tokens keep this independent of file formatting and preserve A/B
    // select alternatives in TRIMMED_CURVE. STEP text is data throughout.
    const tokens = /\s*(?:([(),$*])|#(\d{1,9})|('(?:[^']|'')*')|(\.[A-Z_][A-Z_0-9]*\.)|([+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[ED][+-]?\d+)?)|([A-Z_][A-Z_0-9]*))/iy;
    let next;
    let offset = 0;
    let budget = 150000;
    function advance() {
        if (--budget <= 0) throw Error('STEP token limit');
        next = tokens.exec(source);
        if (next) offset = tokens.lastIndex;
    }
    function readList(depth, complex = false) {
        if (depth > MAX_DEPTH || next?.[1] !== '(') throw Error('STEP list');
        const values = [];
        advance();
        while (next && next[1] !== ')') {
            values.push(readValue(depth + 1));
            if (next?.[1] === ',') advance();
            else if (next?.[1] !== ')' && !complex) throw Error('STEP delimiter');
        }
        if (!next) throw Error('STEP list termination');
        advance();
        return values;
    }
    function readValue(depth) {
        const token = next;
        if (!token) throw Error('STEP value');
        if (token[1] === '(') return readList(depth);
        advance();
        if (token[1]) {
            if (token[1] === '$' || token[1] === '*') return null;
            throw Error('STEP value delimiter');
        }
        if (token[2]) return { ref: Number(token[2]) };
        if (token[3]) return token[3].slice(1, -1).replace(/''/g, "'");
        if (token[4]) return token[4].toUpperCase();
        if (token[5]) return Number(token[5].replace(/D/i, 'E'));
        return { type: token[6].toUpperCase(), args: readList(depth) };
    }
    advance();
    const entities = next?.[1] === '(' ? readList(0, true) : [readValue(0)];
    if (next || source.slice(offset).trim() || entities.some(entity => !type(entity))) throw Error('STEP entity');
    return new Map(entities.map(entity => [entity.type, entity.args]));
}

export function readStepName(value) {
    if (typeof value !== 'string') return '';
    return value.replace(/\\X([24])\\([A-F0-9]+)\\X0\\/gi, (full, size, hex) => {
        const stride = Number(size) * 2;
        if (hex.length % stride) return full;
        let result = '';
        for (let i = 0; i < hex.length; i += stride) {
            const code = Number.parseInt(hex.slice(i, i + stride), 16);
            if (code > 0x10ffff) return full;
            result += String.fromCodePoint(code);
        }
        return result;
    }).replace(/\\X\\([A-F0-9]{2})/gi, (_, hex) => String.fromCharCode(Number.parseInt(hex, 16)))
        .replace(/[\u0000-\u001f\u007f]/g, '').trim();
}

const prefixes = {
    '.ATTO.': 1e-18, '.FEMTO.': 1e-15, '.PICO.': 1e-12, '.NANO.': 1e-9, '.MICRO.': 1e-6, '.MILLI.': 1e-3,
    '.CENTI.': 1e-2, '.DECI.': 1e-1, '.DECA.': 1e1, '.HECTO.': 1e2, '.KILO.': 1e3, '.MEGA.': 1e6,
    '.GIGA.': 1e9, '.TERA.': 1e12, '.PETA.': 1e15, '.EXA.': 1e18
};
const namedColors = { black: 0, red: 0xff0000, green: 0x00ff00, blue: 0x0000ff, yellow: 0xffff00,
    magenta: 0xff00ff, cyan: 0x00ffff, white: 0xffffff };
const parameter = value => type(value) === 'PARAMETER_VALUE' ? value.args[0] : value;
const kindOf = row => /^[A-Z_][A-Z_0-9]*/i.exec(row ?? '')?.[0]?.toUpperCase();
const curveKind = kind => kind !== 'EDGE_CURVE' && (kind?.endsWith('_CURVE') ||
    ['LINE', 'POLYLINE', 'CIRCLE', 'ELLIPSE', 'HYPERBOLA', 'PARABOLA', 'B_SPLINE_CURVE_WITH_KNOTS'].includes(kind));

// Parse this index once when both wireframe geometry and mesh appearance are needed.
export function readStepDocument(bytes) {
    if (!(bytes instanceof Uint8Array) || bytes.byteLength > MAX_BYTES) return null;
    const source = new TextDecoder('utf-8').decode(bytes);
    if (!/^\s*ISO-10303-21\s*;/i.test(source.slice(0, 1024))) return null;
    try {
        return { records: readStepInstances(source) };
    } catch (error) {
        return error instanceof StepIndexLimit ? { limited: true } : null;
    }
}

export function readStepCurves(bytes, document = readStepDocument(bytes)) {
    const empty = { groups: [], count: 0, skipped: 0 };
    if (!document) return { ...empty, skipped: 1 };
    if (document.limited) return { ...empty, limited: true };
    const { records } = document;
    const decoded = new Map();
    function entity(id) {
        if (decoded.has(id)) return decoded.get(id);
        const record = records.get(id);
        let value;
        if (record) {
            try { value = readStepRecord(record); } catch { /* Leave a malformed reference unresolved. */ }
        }
        decoded.set(id, value);
        return value;
    }
    const args = (id, kind) => entity(id)?.get(kind);

    function unitFactor(id, dimension, depth = 0) {
        if (depth > 8) return undefined;
        const si = args(id, 'SI_UNIT');
        if (si) {
            const base = dimension === 'LENGTH_UNIT' ? '.METRE.' : '.RADIAN.';
            const prefix = si[0] === null ? 1 : prefixes[si[0]];
            return si[1] === base && prefix ? prefix * (dimension === 'LENGTH_UNIT' ? 1000 : 1) : undefined;
        }
        const conversion = args(id, 'CONVERSION_BASED_UNIT');
        const measureID = ref(conversion?.[1]);
        const measure = args(measureID, 'MEASURE_WITH_UNIT') ??
            args(measureID, dimension === 'LENGTH_UNIT' ? 'LENGTH_MEASURE_WITH_UNIT' : 'PLANE_ANGLE_MEASURE_WITH_UNIT');
        if (!measure) return undefined;
        const factor = measure[0]?.args?.[0] ?? measure[0];
        return Number.isFinite(factor) && factor > 0 ? factor * unitFactor(ref(measure[1]), dimension, depth + 1) : undefined;
    }
    const unitsCache = new Map();
    function units(id) {
        if (unitsCache.has(id)) return unitsCache.get(id);
        const assigned = args(id, 'GLOBAL_UNIT_ASSIGNED_CONTEXT')?.[0];
        const result = ['LENGTH_UNIT', 'PLANE_ANGLE_UNIT'].map(dimension => {
            const unit = Array.isArray(assigned) ? assigned.find(item => entity(ref(item))?.has(dimension)) : undefined;
            return unit ? unitFactor(ref(unit), dimension) : 1;
        });
        const checked = result.every(factor => Number.isFinite(factor) && factor > 0) ? result : undefined;
        unitsCache.set(id, checked);
        return checked;
    }

    function tuple(id, kind) {
        const value = args(id, kind)?.[1];
        return Array.isArray(value) && (value.length === 2 || value.length === 3) && value.every(Number.isFinite)
            ? xyz(value[0], value[1], value[2] ?? 0) : undefined;
    }
    const point = id => tuple(id, 'CARTESIAN_POINT');
    const direction = id => normalize(tuple(id, 'DIRECTION'));
    function placement(id, scale) {
        const three = args(id, 'AXIS2_PLACEMENT_3D');
        const two = args(id, 'AXIS2_PLACEMENT_2D');
        if (!three && !two) return undefined;
        const origin = point(ref((three ?? two)[1]));
        const z = three?.[2] == null ? axes[2] : direction(ref(three[2]));
        if (!origin || !z) return undefined;
        const first = three ? three[3] : two[2];
        const fallback = Math.abs(z[0]) < 0.9 ? axes[0] : axes[1];
        const guide = first == null ? fallback : direction(ref(first));
        const x = guide && normalize(sub(guide, mul(z, dot(guide, z))));
        return x ? { origin: mul(origin, scale), axes: [x, cross(z, x), z] } : undefined;
    }

    function mappingTarget(id, scale) {
        const flat = args(id, 'CARTESIAN_TRANSFORMATION_OPERATOR_3D_NON_UNIFORM') ??
            args(id, 'CARTESIAN_TRANSFORMATION_OPERATOR_3D');
        const base = args(id, 'CARTESIAN_TRANSFORMATION_OPERATOR');
        if (!(flat?.length >= 5) && !base) return placement(id, scale);
        const [axis1, axis2, originRef, factor] = base ?? flat.slice(1);
        const axis3 = base ? args(id, 'CARTESIAN_TRANSFORMATION_OPERATOR_3D')?.[0] : flat[5];
        const other = base ? args(id, 'CARTESIAN_TRANSFORMATION_OPERATOR_3D_NON_UNIFORM') : flat.slice(6);
        const origin = point(ref(originRef));
        const z = axis3 == null ? axes[2] : direction(ref(axis3));
        const guide = axis1 == null ? axes[0] : direction(ref(axis1));
        const x = guide && z && normalize(sub(guide, mul(z, dot(guide, z))));
        const guideY = axis2 == null ? undefined : direction(ref(axis2));
        if (!origin || !x || !z || (axis2 != null && !guideY)) return undefined;
        const y = cross(z, x);
        const handed = guideY && dot(y, guideY) < 0 ? -1 : 1;
        const steps = [factor ?? 1, other?.[0] ?? factor ?? 1, other?.[1] ?? factor ?? 1];
        if (!steps.every(value => Number.isFinite(value) && value > 0)) return undefined;
        return { origin: mul(origin, scale), axes: [mul(x, steps[0]), mul(y, steps[1] * handed), mul(z, steps[2])] };
    }

    function curveColor(id) {
        const rgb = args(id, 'COLOUR_RGB')?.slice(1, 4);
        if (rgb?.length === 3 && rgb.every(value => Number.isFinite(value) && value >= 0 && value <= 1)) {
            return rgb.reduce((packed, value) => packed * 256 + Math.round(value * 255), 0);
        }
        const name = args(id, 'DRAUGHTING_PRE_DEFINED_COLOUR')?.[0];
        return typeof name === 'string' && Object.hasOwn(namedColors, name.toLowerCase()) ? namedColors[name.toLowerCase()] : undefined;
    }

    const reps = new Map();
    const sets = new Set();
    const colors = new Map();
    const relations = [];
    const plainRelations = [];
    const names = new Map();
    for (const [id, row] of records) {
        const kind = kindOf(row);
        if (kind === 'CONTEXT_DEPENDENT_SHAPE_REPRESENTATION') {
            const relation = ref(args(id, kind)?.[0]);
            if (relation) relations.push(relation);
        } else if (kind === 'SHAPE_REPRESENTATION_RELATIONSHIP' ||
                   (!kind && /\bSHAPE_REPRESENTATION_RELATIONSHIP\s*\(/i.test(row))) {
            const relation = entity(id);
            if (!relation?.has('REPRESENTATION_RELATIONSHIP_WITH_TRANSFORMATION')) {
                const items = relation?.get('REPRESENTATION_RELATIONSHIP') ?? relation?.get('SHAPE_REPRESENTATION_RELATIONSHIP');
                if (ref(items?.[2]) && ref(items?.[3])) plainRelations.push([ref(items[2]), ref(items[3])]);
            }
        } else if (kind === 'SHAPE_REPRESENTATION' || kind?.endsWith('_SHAPE_REPRESENTATION')) {
            const rep = args(id, kind);
            if (Array.isArray(rep?.[1])) reps.set(id, { name: readStepName(rep[0]), items: rep[1], units: units(ref(rep[2])),
                wireframe: kind.includes('WIREFRAME'), generic: kind === 'SHAPE_REPRESENTATION' });
        } else if (isSet(kind)) {
            sets.add(id);
        } else if (kind === 'STYLED_ITEM' || kind === 'OVER_RIDING_STYLED_ITEM') {
            const style = args(id, kind);
            if (!Array.isArray(style?.[1])) continue;
            for (const entry of style[1]) {
                const assignment = args(ref(entry), 'PRESENTATION_STYLE_ASSIGNMENT') ??
                    args(ref(entry), 'PRESENTATION_STYLE_BY_CONTEXT');
                if (!Array.isArray(assignment?.[0])) continue;
                for (const candidate of assignment[0]) {
                    const color = curveColor(ref(args(ref(candidate), 'CURVE_STYLE')?.[3]));
                    if (color !== undefined && ref(style[2])) colors.set(ref(style[2]), color);
                }
            }
        } else if (kind === 'SHAPE_DEFINITION_REPRESENTATION') {
            const definition = args(id, kind);
            const product = args(ref(definition?.[0]), 'PRODUCT_DEFINITION_SHAPE');
            const pd = args(ref(product?.[2]), 'PRODUCT_DEFINITION');
            const form = entity(ref(pd?.[2]));
            const formation = form?.get('PRODUCT_DEFINITION_FORMATION') ?? form?.get('PRODUCT_DEFINITION_FORMATION_WITH_SPECIFIED_SOURCE');
            const name = readStepName(args(ref(formation?.[2]), 'PRODUCT')?.[1]);
            if (name && ref(definition?.[1])) names.set(ref(definition[1]), name);
        }
    }

    // An untransformed shape relationship gives another representation of the
    // same shape coordinate system. Traverse its component once per occurrence.
    const aliases = new Map();
    for (const [left, right] of plainRelations) {
        if (left === right || !reps.has(left) || !reps.has(right)) continue;
        if (!aliases.has(left)) aliases.set(left, []);
        if (!aliases.has(right)) aliases.set(right, []);
        aliases.get(left).push(right);
        aliases.get(right).push(left);
    }
    const componentOwner = new Map();
    const componentMembers = new Map();
    for (const id of aliases.keys()) {
        if (componentOwner.has(id)) continue;
        const members = [id];
        componentOwner.set(id, id);
        for (let i = 0; i < members.length; i++) {
            for (const alias of aliases.get(members[i])) {
                if (componentOwner.has(alias)) continue;
                componentOwner.set(alias, id);
                members.push(alias);
            }
        }
        componentMembers.set(id, members);
    }
    const componentOf = id => componentOwner.get(id) ?? id;

    const children = new Map();
    const owned = new Set();
    for (const id of new Set(relations)) {
        const relation = args(id, 'REPRESENTATION_RELATIONSHIP') ?? args(id, 'SHAPE_REPRESENTATION_RELATIONSHIP');
        const child = ref(relation?.[2]);
        const parent = ref(relation?.[3]);
        if (!reps.has(child) || !reps.has(parent)) continue;
        const transform = ref(args(id, 'REPRESENTATION_RELATIONSHIP_WITH_TRANSFORMATION')?.[0]);
        if (!children.has(parent)) children.set(parent, []);
        children.get(parent).push({ child, transform });
        owned.add(componentOf(child));
    }
    const representedSets = new Set();
    function mappedItem(id) {
        const row = records.get(id);
        if (kindOf(row) === 'MAPPED_ITEM' || (row?.startsWith('(') && /\bMAPPED_ITEM\s*\(/i.test(row))) {
            return args(id, 'MAPPED_ITEM');
        }
        return undefined;
    }
    for (const rep of reps.values()) {
        for (const item of rep.items) {
            const id = ref(item);
            if (sets.has(id)) representedSets.add(id);
            const mapping = ref(mappedItem(id)?.[1]);
            const target = ref(args(mapping, 'REPRESENTATION_MAP')?.[1]);
            if (reps.has(target)) owned.add(componentOf(target));
        }
    }
    for (const id of sets) {
        const nested = args(id, 'GEOMETRIC_CURVE_SET') ?? args(id, 'GEOMETRIC_SET');
        if (!Array.isArray(nested?.[1])) continue;
        for (const member of nested[1]) if (sets.has(ref(member))) representedSets.add(ref(member));
    }

    const output = new Map();
    let count = 0;
    let skipped = 0;
    let visits = 0;
    let limited = false;
    function claim() {
        if (count < MAX_SEGMENTS && ++visits <= MAX_VISITS) return true;
        if (!limited) skipped++;
        limited = true;
        return false;
    }
    function segment(a, b, frame, scale, name, color, firstOfCurve) {
        if (!claim()) return false;
        const start = place(frame, mul(a, scale)).map(Math.fround);
        const end = place(frame, mul(b, scale)).map(Math.fround);
        if (![...start, ...end].every(Number.isFinite) || start.every((value, index) => value === end[index])) {
            skipped++;
            return true;
        }
        const key = name + '\u0000' + color;
        if (!output.has(key) && output.size >= MAX_GROUPS) { skipped++; return false; }
        if (!output.has(key)) output.set(key, { name, color, positions: [], curves: 0 });
        const group = output.get(key);
        group.positions.push(...start, ...end);
        if (firstOfCurve) group.curves++;
        count++;
        return true;
    }

    function trim(values, prefer, fromPoint, fromParameter) {
        if (!Array.isArray(values)) return undefined;
        const p = values.map(ref).find(id => id && point(id));
        const v = values.map(parameter).find(Number.isFinite);
        const physical = () => p === undefined ? undefined : fromPoint(point(p));
        const numeric = () => v === undefined ? undefined : fromParameter(v);
        return prefer === '.CARTESIAN.' ? physical() ?? numeric() : numeric() ?? physical();
    }
    function conic(id) {
        const circle = args(id, 'CIRCLE');
        const ellipse = args(id, 'ELLIPSE');
        const value = circle ?? ellipse;
        if (!value) return undefined;
        const frame = placement(ref(value[1]), 1);
        const radii = [value[2], circle ? value[2] : value[3]];
        return frame && radii.every(r => Number.isFinite(r) && r > 0) ? { frame, radii } : undefined;
    }
    function arc(conic, start, end, sense, emit) {
        let sweep = end - start;
        if (!Number.isFinite(sweep) || Math.abs(sweep) > TAU + 1e-8) return false;
        if (Math.abs(sweep) <= 1e-12) return false;
        if (sense && sweep < 0) sweep += TAU;
        if (!sense && sweep > 0) sweep -= TAU;
        if (Math.abs(sweep) <= 1e-12) sweep = sense ? TAU : -TAU;
        const pieces = Math.max(1, Math.ceil(Math.abs(sweep) / (Math.PI / 36) - 1e-10));
        const position = angle => place(conic.frame, xyz(conic.radii[0] * Math.cos(angle), conic.radii[1] * Math.sin(angle), 0));
        let last = position(start);
        for (let i = 1; i <= pieces; i++) {
            const next = position(start + sweep * i / pieces);
            if (!emit(last, next)) break;
            last = next;
        }
        return true;
    }

    function curve(id, frame, unit, name, inheritedColor, path) {
        if (!claim()) return;
        if (path.has(id) || path.size >= MAX_DEPTH) { skipped++; return; }
        const item = entity(id);
        const color = colors.get(id) ?? inheritedColor;
        const set = item?.get('GEOMETRIC_CURVE_SET') ?? item?.get('GEOMETRIC_SET');
        if (Array.isArray(set?.[1])) {
            const group = name || readStepName(set[0]).slice(0, 120);
            path.add(id);
            for (const entry of set[1]) {
                if (limited) break;
                if (!args(ref(entry), 'CARTESIAN_POINT')) curve(ref(entry), frame, unit, group, color, path);
            }
            path.delete(id);
            return;
        }
        let first = true;
        const emit = (a, b) => {
            const previous = count;
            const proceed = segment(a, b, frame, unit[0], name || 'STEP 曲线', color, first);
            if (count > previous) first = false;
            return proceed;
        };
        const polyline = item?.get('POLYLINE');
        if (Array.isArray(polyline?.[1]) && polyline[1].length > 1) {
            let previous;
            for (const entry of polyline[1]) {
                const next = point(ref(entry));
                if (previous && next && !emit(previous, next)) break;
                if (!next) skipped++;
                previous = next;
            }
            return;
        }
        const composite = item?.get('COMPOSITE_CURVE');
        if (Array.isArray(composite?.[1]) && composite[1].length) {
            path.add(id);
            for (const entry of composite[1]) {
                if (limited) break;
                curve(ref(args(ref(entry), 'COMPOSITE_CURVE_SEGMENT')?.[2]), frame, unit, name, color, path);
            }
            path.delete(id);
            return;
        }
        const bounds = item?.get('TRIMMED_CURVE');
        if (!bounds) {
            const shape = conic(id);
            if (shape && arc(shape, 0, TAU, true, emit)) return;
            skipped++;
            return;
        }
        const basis = ref(bounds[1]);
        const line = args(basis, 'LINE');
        if (line) {
            const origin = point(ref(line[1]));
            const vector = args(ref(line[2]), 'VECTOR');
            const direct = direction(ref(vector?.[1]));
            if (origin && direct && Number.isFinite(vector[2]) && vector[2] > 0) {
                const fromParameter = value => add(origin, mul(direct, value * vector[2]));
                const fromPoint = value => add(origin, mul(direct, dot(sub(value, origin), direct)));
                const begin = trim(bounds[2], bounds[5], fromPoint, fromParameter);
                const end = trim(bounds[3], bounds[5], fromPoint, fromParameter);
                if (begin && end) { emit(begin, end); return; }
            }
        } else {
            const shape = conic(basis);
            if (shape) {
                const local = inversePlacement(shape.frame);
                const fromPoint = p => {
                    const q = place(local, p);
                    return Math.atan2(q[1] / shape.radii[1], q[0] / shape.radii[0]);
                };
                const fromParameter = value => value * unit[1];
                const start = trim(bounds[2], bounds[5], fromPoint, fromParameter);
                const end = trim(bounds[3], bounds[5], fromPoint, fromParameter);
                if (arc(shape, start, end, bounds[4] !== '.F.', emit)) return;
            }
        }
        skipped++;
    }

    const active = new Set();
    const visited = new Set();
    function walk(id, frame, style) {
        if (!claim()) return;
        const root = componentOf(id);
        if (active.size >= MAX_DEPTH || active.has(root)) { skipped++; return; }
        const members = componentMembers.get(root) ?? [id];
        const componentName = names.get(id) || members.map(member => names.get(member)).find(Boolean);
        const seenItems = new Set();
        active.add(root);
        for (const member of members) {
            if (limited) break;
            walkRepresentation(member, frame, style, componentName, seenItems);
        }
        active.delete(root);
    }

    function walkRepresentation(id, frame, style, componentName, seenItems) {
        if (!claim()) return;
        visited.add(id);
        const rep = reps.get(id);
        if (!rep?.units) { skipped++; return; }
        const name = names.get(id) || componentName || rep.name.slice(0, 120);
        for (const item of rep.items) {
            if (limited) break;
            const refID = ref(item);
            const mapping = mappedItem(refID);
            const kind = kindOf(records.get(refID));
            const explicitCurve = (rep.generic && kind === 'POLYLINE') || (rep.wireframe && (curveKind(kind) ||
                (!kind && Array.from(entity(refID)?.keys() ?? []).some(curveKind))));
            if (!mapping && !isSet(kind) && !explicitCurve) continue;
            const key = refID + ':' + rep.units.join(':');
            if (seenItems.has(key)) continue;
            seenItems.add(key);
            if (mapping) {
                const map = args(ref(mapping[1]), 'REPRESENTATION_MAP');
                const child = ref(map?.[1]);
                const from = reps.get(child)?.units && placement(ref(map[0]), reps.get(child).units[0]);
                const to = mappingTarget(ref(mapping[2]), rep.units[0]);
                if (!from || !to) { skipped++; continue; }
                walk(child, compose(frame, compose(to, inversePlacement(from))), colors.get(refID) ?? style);
            } else {
                curve(refID, frame, rep.units, name, style, new Set());
            }
        }
        for (const { child, transform } of children.get(id) ?? []) {
            if (limited) break;
            if (!transform) { walk(child, frame, style); continue; }
            const links = args(transform, 'ITEM_DEFINED_TRANSFORMATION');
            const sourceUnits = reps.get(child).units;
            const from = links && sourceUnits && placement(ref(links[2]), sourceUnits[0]);
            const to = links && placement(ref(links[3]), rep.units[0]);
            if (from && to) walk(child, compose(frame, compose(to, inversePlacement(from))), style);
            else skipped++;
        }
    }

    const roots = new Set(Array.from(reps.keys(), componentOf));
    for (const id of roots) if (!owned.has(id) && !limited) walk(id, identity, DEFAULT_COLOR);
    if (!limited) {
        for (const [id, rep] of reps) {
            if (!visited.has(id) && (rep.wireframe || rep.items.some(item => sets.has(ref(item))))) skipped++;
        }
    }
    for (const id of sets) {
        if (limited) break;
        if (!representedSets.has(id)) curve(id, identity, [1, 1], '', DEFAULT_COLOR, new Set());
    }
    const groups = Array.from(output.values(), group => ({ ...group, positions: Float32Array.from(group.positions) }));
    return { groups, count, skipped };
}
