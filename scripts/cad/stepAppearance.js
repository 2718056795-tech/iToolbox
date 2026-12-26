// ISO 10303-46 surface rendering properties are attached to representation items.
// occt-import-js exposes the meshes' labels and RGB, but does not expose alpha.
import { readStepDocument, readStepName, readStepRecord } from './stepCurves.js';

const MAX_VISITS = 200000;
const ref = value => value?.ref;
const solidKinds = ['MANIFOLD_SOLID_BREP', 'BREP_WITH_VOIDS', 'FACETED_BREP', 'SHELL_BASED_SURFACE_MODEL'];
const shellKinds = ['CLOSED_SHELL', 'OPEN_SHELL', 'CONNECTED_FACE_SET'];
const statement = /^(?:\(|(?:PRODUCT|SHAPE_DEFINITION_REPRESENTATION|SHAPE_REPRESENTATION_RELATIONSHIP|NEXT_ASSEMBLY_USAGE_OCCURRENCE|(?:CONTEXT_DEPENDENT_|OVER_RIDING_)*STYLED_ITEM)\s*\()/i;
const solidStatement = /^(?:\(|(?:MANIFOLD_SOLID_BREP|BREP_WITH_VOIDS|FACETED_BREP|SHELL_BASED_SURFACE_MODEL)\s*\()/i;

function collect(map, id, value) {
    if (id === undefined) return;
    const items = map.get(id);
    if (items) items.push(value);
    else map.set(id, [value]);
}

export function stepOpacities(bytes, meshes, document) {
    const unknown = meshes.map(() => null);
    if (!meshes.length) return unknown;
    try {
        const index = document === undefined ? readStepDocument(bytes) : document;
        return index?.records ? matchOpacities(index.records, meshes) : unknown;
    } catch {
        return unknown;
    }
}

function matchOpacities(records, meshes) {
    const decoded = new Map();
    function entity(id) {
        const record = records.get(id);
        if (!record) return undefined;
        if (!decoded.has(id)) {
            let item;
            try { item = readStepRecord(record); } catch { /* Leave this record unresolved. */ }
            decoded.set(id, item);
        }
        return decoded.get(id);
    }
    const args = (id, kind) => entity(id)?.get(kind);
    const typed = (id, kinds) => kinds.map(kind => args(id, kind)).find(Boolean);
    const references = values => Array.isArray(values) ? values.map(ref).filter(id => id !== undefined) : [];

    const modelReps = new Map();
    const occurrences = new Map();
    const styles = new Map();
    const aliases = new Map();

    for (const [id, record] of records) {
        if (!statement.test(record)) continue;
        if (record[0] === '(' && !/\b(?:REPRESENTATION_RELATIONSHIP|OVER_RIDING_STYLED_ITEM|STYLED_ITEM)\s*\(/i.test(record)) continue;
        const item = entity(id);
        if (!item) continue;
        const binding = item.get('SHAPE_DEFINITION_REPRESENTATION');
        if (binding) {
            const definition = ref(args(ref(binding[0]), 'PRODUCT_DEFINITION_SHAPE')?.[2]);
            if (args(definition, 'PRODUCT_DEFINITION')) collect(modelReps, definition, ref(binding[1]));
        }
        const occurrence = item.get('NEXT_ASSEMBLY_USAGE_OCCURRENCE');
        if (occurrence) collect(occurrences, ref(occurrence[4]), readStepName(occurrence[1]));
        // Plain untransformed representation relationships bind auxiliary shape
        // representations to the same product. Placement relationships bind instances.
        const relation = item.get('REPRESENTATION_RELATIONSHIP') ?? item.get('SHAPE_REPRESENTATION_RELATIONSHIP');
        if (relation && !item.has('REPRESENTATION_RELATIONSHIP_WITH_TRANSFORMATION')) {
            const left = ref(relation[2]), right = ref(relation[3]);
            if (left !== undefined && right !== undefined) {
                collect(aliases, left, right);
                collect(aliases, right, left);
            }
        }
        const base = item.get('STYLED_ITEM') ?? item.get('OVER_RIDING_STYLED_ITEM');
        const context = item.get('CONTEXT_DEPENDENT_OVER_RIDING_STYLED_ITEM');
        if (base || context) {
            const style = base ?? context;
            collect(styles, ref(style[2]), { ids: references(style[1]), contextual: Boolean(context) });
        }
    }
    if (!styles.size) return meshes.map(() => null);

    let visits = 0;
    function bodiesFor(reps) {
        const pending = reps.filter(id => id !== undefined);
        const seen = new Set(), bodies = new Set();
        while (pending.length) {
            const id = pending.pop();
            if (seen.has(id)) continue;
            seen.add(id);
            if (++visits > MAX_VISITS) throw Error('STEP appearance limit');
            pending.push(...(aliases.get(id) ?? []));
            for (const [kind, values] of entity(id) ?? []) {
                if (!kind.endsWith('SHAPE_REPRESENTATION')) continue;
                for (const item of references(values[1])) {
                    if (solidStatement.test(records.get(item) ?? '') && typed(item, solidKinds)) bodies.add(item);
                }
            }
        }
        return bodies.size === 1 ? bodies.values().next().value : null;
    }

    // Mesh labels are used only as a lookup key into the STEP ownership graph.
    // Repeated labels or products with ambiguous solid ownership are unresolved.
    const matches = new Map();
    function match(name, body) {
        if (name) matches.set(name, matches.has(name) ? null : body);
    }
    for (const [definition, reps] of modelReps) {
        const productDefinition = args(definition, 'PRODUCT_DEFINITION');
        const formation = typed(ref(productDefinition?.[2]),
            ['PRODUCT_DEFINITION_FORMATION', 'PRODUCT_DEFINITION_FORMATION_WITH_SPECIFIED_SOURCE']);
        const product = args(ref(formation?.[2]), 'PRODUCT');
        if (!product) continue;
        const productName = readStepName(product[1]) || readStepName(product[0]);
        const body = bodiesFor(reps);
        const usages = occurrences.get(definition) ?? [];
        match(productName, usages.length > 1 ? null : body);
        for (const name of usages) if (name !== productName) match(name, body);
    }

    function surfaceOpacity(target) {
        let surface = false;
        const positive = new Set(), negative = new Set();
        for (const { ids, contextual } of styles.get(target) ?? []) {
            for (const style of ids) {
                const context = args(style, 'PRESENTATION_STYLE_BY_CONTEXT');
                const assignment = args(style, 'PRESENTATION_STYLE_ASSIGNMENT') ?? context;
                for (const item of references(assignment?.[0])) {
                    const use = args(item, 'SURFACE_STYLE_USAGE');
                    if (!use) continue;
                    surface = true;
                    const side = args(ref(use[1]), 'SURFACE_SIDE_STYLE');
                    const transparency = new Set();
                    for (const render of references(side?.[1])) {
                        const properties = args(render, 'SURFACE_STYLE_RENDERING_WITH_PROPERTIES');
                        for (const property of references(properties?.[2])) {
                            const value = args(property, 'SURFACE_STYLE_TRANSPARENT')?.[0];
                            if (value === undefined) continue;
                            transparency.add(Number.isFinite(value) && value >= 0 && value <= 1 ? 1 - value : null);
                        }
                    }
                    const opacity = !contextual && !context && transparency.size === 1
                        ? transparency.values().next().value : null;
                    if (use[0] !== '.NEGATIVE.') positive.add(opacity);
                    if (use[0] !== '.POSITIVE.') negative.add(opacity);
                }
            }
        }
        const opacity = positive.values().next().value;
        return { surface, opacity: positive.size === 1 && negative.size === 1 && negative.has(opacity) ? opacity : null };
    }

    function bodyOpacity(body) {
        if (body == null) return null;
        const base = surfaceOpacity(body);
        const definition = typed(body, solidKinds);
        const shells = Array.isArray(definition?.[1]) ? references(definition[1]) : references([definition?.[1]]);
        const voids = args(body, 'BREP_WITH_VOIDS');
        if (voids) shells.push(...references(voids[2] ?? voids[0]));
        const faces = new Set();
        for (const shell of shells) {
            if (++visits > MAX_VISITS) throw Error('STEP appearance limit');
            const oriented = args(shell, 'ORIENTED_CLOSED_SHELL');
            const items = typed(ref(oriented?.[2] ?? oriented?.[0]) ?? shell, shellKinds);
            if (!Array.isArray(items?.[1])) return null;
            for (const face of references(items[1])) faces.add(face);
        }
        if (!faces.size) return base.opacity;
        const opacities = new Set();
        for (const face of faces) {
            if (++visits > MAX_VISITS) throw Error('STEP appearance limit');
            const override = surfaceOpacity(face);
            if (override.surface && base.opacity !== null && override.opacity !== base.opacity) return null;
            opacities.add(override.surface ? override.opacity : base.opacity);
        }
        return opacities.size === 1 ? opacities.values().next().value : null;
    }

    const names = meshes.map(mesh => typeof mesh?.name === 'string' ? mesh.name.trim() : '');
    const counts = new Map();
    for (const name of names) counts.set(name, (counts.get(name) ?? 0) + 1);
    return names.map(name => counts.get(name) === 1 ? bodyOpacity(matches.get(name)) : null);
}
