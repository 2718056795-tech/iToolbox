import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { delimiter } from 'node:path';
import test from 'node:test';
import { readStepCurves, readStepDocument } from './stepCurves.js';
import { stepOpacities } from './stepAppearance.js';

const require = createRequire(import.meta.url);
const { outputFiles: [bundle] } = await require('esbuild').build({
    entryPoints:['scripts/cad/overlays.js'], platform:'browser', format:'esm',
    target:'safari17', nodePaths:process.env.NODE_PATH.split(delimiter), bundle:true, write:false
});
const { stepLayers } = await import('data:text/javascript;base64,' + Buffer.from(bundle.contents).toString('base64'));
const load = require('../../build/CADKit/occt-import-js.js');
const api = await load({
    wasmBinary:readFileSync('build/CADKit/occt-import-js.wasm'), print:()=>{}, printErr:()=>{}
});
function open(name) {
    const bytes = readFileSync('UITests/CAD/' + name + '.step');
    const {success,meshes} = api.ReadStepFile(bytes, {
        linearUnit:'millimeter',linearDeflectionType:'bounding_box_ratio',
        linearDeflection:0.001,angularDeflection:0.35
    });
    assert.ok(success);
    const doc = readStepDocument(bytes);
    const layers = stepLayers(readStepCurves(bytes,doc));
    assert.equal(layers.skipped,0);
    assert.equal(layers.limited,false);
    return {layers,meshes,opacities:stepOpacities(bytes,meshes,doc)};
}

test('independent ray fan, target and translucent parts survive the real OCCT import', () => {
    const {layers,meshes,opacities} = open('Beam');
    assert.deepEqual(meshes.map(m=>m.name),['Amber Ramp','Cyan Prism']);
    assert.equal(meshes.reduce((sum,m)=>sum+m.index.array.length/3,0),32);
    assert.ok(Math.abs(opacities[1]-0.45)<1e-5);
    assert.equal(layers.raySegments,12);
    assert.equal(layers.curveCount,1);
    assert.equal(layers.rays[0].name,'Rays');
    assert.equal(layers.curves[0].name,'Target Ring');
    assert.ok(!layers.box.isEmpty());
});

test('solid edges are not auxiliary curves and never create extra rays', () => {
    const {layers,meshes} = open('Mount');
    assert.deepEqual(meshes.map(m=>m.name),['Base','Support','Lens ring']);
    assert.equal(layers.raySegments,0);
    assert.equal(layers.curveCount,0);
    assert.ok(layers.box.isEmpty());
});

test('only explicitly labelled optical groups are classified as rays', () => {
    const names = ['Tray','Array','LightRays','光线 2','Ring','Ray_01','Station','破损曲线'];
    const result = stepLayers({groups:names.map((name,i)=>({
        name, curves:1, positions:new Float32Array([0,0,0,0,0,i===7?NaN:1])
    })),skipped:0});
    assert.deepEqual(result.rays.map(g=>g.name),['LightRays','光线 2','Ray_01']);
    assert.deepEqual(result.curves.map(g=>g.name),['Tray','Array','Ring','Station']);
    assert.equal(result.skipped,1);
});
