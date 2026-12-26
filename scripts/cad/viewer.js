// Only the model viewport lives in WebKit. Swift owns selection, status and controls.
// The host passes bytes as arguments, never evaluates file contents as code.
import * as THREE from 'three';
import { softwareViewport } from './software.js';
import { freeRotation } from './freeRotation.js';
import { stepLayers, annotationViewport } from './overlays.js';
import { readStepCurves, readStepDocument } from './stepCurves.js';
import { stepOpacities } from './stepAppearance.js';
import { OBJLoader } from 'three/addons/loaders/OBJLoader.js';
import { STLLoader } from 'three/addons/loaders/STLLoader.js';

const canvas = document.getElementById('model');
const scene = new THREE.Scene();
const camera = new THREE.OrthographicCamera(-1, 1, 1, -1, 0.01, 100);
const models = [];
let renderer, controls, software, selected = -1, style = 0, total = 0, span, frame;
let layers = stepLayers({groups:[], skipped:0}), annotations, missingSurfaces = false;
let transparent = true, groups = [], hidden = new Set();
const report = message => window.webkit.messageHandlers.cad.postMessage(message);
const V = THREE.Vector3;
const tooLarge = '模型过于复杂，请从设计软件单独导出零件再试。';
const invalid = '没有可显示的三角面。请确认模型完整且含有曲面或实体。';
const buffers = new Map();
function chunk(key, length, offset, base64) {
    if (length > 24 * 1024 * 1024) throw Error(tooLarge);
    if (!offset) buffers.set(key, new Uint8Array(length));
    const copy = buffers.get(key), str = atob(base64);
    for (let i = 0; i < str.length; i++) copy[offset + i] = str.charCodeAt(i);
}

function part(name, geometry, color, opacity) {
    const vertices = geometry.getAttribute('position');
    const indices = geometry.index;
    const triangles = (indices || vertices)?.count / 3;
    if (!vertices || !triangles) return;
    if (!Number.isInteger(triangles) || indices?.array.some(i => i >= vertices.count)) throw Error(invalid);
    total += triangles;
    if (total > 1000000 || models.length >= 1000) throw Error(tooLarge);
    geometry.computeBoundingBox();
    const box = geometry.boundingBox;
    const extent = box.getSize(new V()).length();
    if (!Number.isFinite(extent) || extent < 1e-10) throw Error(invalid);
    if (!geometry.hasAttribute('normal')) geometry.computeVertexNormals();
    const material = new THREE.MeshPhongMaterial({
        color: color || 0x6dbbb2, side: THREE.DoubleSide, shininess: 26, specular: 0x353c40,
        polygonOffset: true, polygonOffsetFactor: 1, polygonOffsetUnits: 1
    });
    const mesh = new THREE.Mesh(geometry, material);
    mesh.name = (name || '').trim().slice(0, 120) || ('零件 ' + (models.length + 1));
    mesh.userData.triangles = triangles;
    mesh.userData.opacity = opacity ?? 1;
    scene.add(mesh);
    models.push(mesh);
}

async function parse(ext) {
    const bytes = buffers.get('model');
    if (ext === 'stl') {
        const view = new DataView(bytes.buffer);
        const count = bytes.length >= 84 ? view.getUint32(80, true) : 0;
        const ascii = /^\s*solid/i.test(new TextDecoder().decode(bytes.subarray(0, 24)));
        if (!ascii && (count < 1 || bytes.length !== 84 + count * 50)) throw Error(invalid);
        part('', new STLLoader().parse(bytes.buffer));
    } else if (ext === 'obj') {
        const source = new TextDecoder().decode(bytes);
        if (!/^\s*f\s+/m.test(source)) throw Error(invalid);
        const obj = new OBJLoader().parse(source);
        obj.traverse(child => { if (child.isMesh) part(child.name, child.geometry); });
    } else {
        const step = ext === 'stp' || ext === 'step';
        if (step && !new TextDecoder().decode(bytes.subarray(0, 1024)).includes('ISO-10303-21')) {
            throw Error('请使用未压缩的 STEP Part 21 文件。');
        }
        const document = step ? readStepDocument(bytes) : null;
        if (step) {
            try { layers = stepLayers(readStepCurves(bytes,document)); }
            catch { layers.skipped++; }
        }
        let meshes;
        try {
            const api = await window.occtimportjs({ wasmBinary: buffers.get('wasm'), print: () => {}, printErr: () => {} });
            const method = step ? 'ReadStepFile' : 'ReadIgesFile';
            const data = api[method](bytes, {
                linearUnit: 'millimeter', linearDeflectionType: 'bounding_box_ratio',
                linearDeflection: 0.001, angularDeflection: 0.35
            });
            if (!data.success) throw Error(invalid);
            meshes = data.meshes;
        } catch (error) {
            if (layers.box.isEmpty()) throw error;
            missingSurfaces = true;
            meshes = [];
        }
        const opacities = step ? stepOpacities(bytes, meshes, document) : [];
        for (const [i,src] of meshes.entries()) {
            const g = new THREE.BufferGeometry();
            g.setAttribute('position', new THREE.Float32BufferAttribute(src.attributes.position.array, 3));
            if (src.attributes.normal) g.setAttribute('normal', new THREE.Float32BufferAttribute(src.attributes.normal.array, 3));
            g.setIndex(src.index.array);
            part(src.name, g, src.color && new THREE.Color(...src.color), opacities[i]);
        }
    }
    if (!models.length && layers.box.isEmpty()) throw Error(invalid);
    // Don't open a file of fully hidden surfaces on an empty screen.
    if (models.length && models.every(item => item.userData.opacity === 0)) transparent = false;
    groups = [...layers.rays, ...layers.curves];
    applyVisibility();
    appearance();
}

function applyVisibility() {
    // Isolating a part temporarily supersedes the visibility selections.
    // Returning to the assembly restores the user's exact combination.
    models.forEach((item,i) => { item.visible = selected < 0 ? !hidden.has(i) : i === selected; });
    groups.forEach((group,i) => { group.visible = selected < 0 && !hidden.has(models.length+i); });
}

function appearance() {
    for (const {material, userData} of models) {
        const opacity = style === 0 && transparent && selected < 0 ? userData.opacity : 1;
        material.wireframe = style === 1;
        material.opacity = opacity;
        material.transparent = opacity < 1;
        material.depthWrite = !material.transparent;
        material.needsUpdate = true;
    }
}

function draw() {
    if (frame || !controls) return;
    frame = requestAnimationFrame(() => {
        frame = null;
        if (renderer) renderer.render(scene, camera);
        else software.render(scene, camera);
        annotations.render(selected < 0);
    });
}
function resize() {
    const w = Math.max(1, canvas.clientWidth), h = Math.max(1, canvas.clientHeight);
    if (renderer) renderer.setSize(w, h, false);
    else software.setSize(w, h);
    annotations.setSize(w,h);
    camera.top = Math.max(1, h / w) * span;
    camera.right = Math.max(1, w / h) * span;
    camera.bottom = -camera.top;
    camera.left = -camera.right;
    camera.updateProjectionMatrix();
    draw();
}
function fit(view) {
    const box = new THREE.Box3(), dimensions = new THREE.Box3();
    for (const [i,item] of models.entries()) {
        if (item.visible) box.union(item.geometry.boundingBox);
        if (selected < 0 || selected === i) dimensions.union(item.geometry.boundingBox);
    }
    // Fit all recorded geometry without inflating the solid dimensions.
    const size = (models.length ? dimensions : layers.box).getSize(new V()).toArray();
    for (const group of groups) if (group.visible) box.union(group.bounds);
    const center = box.getCenter(new V());
    const diagonal = box.getSize(new V()).length();
    if (!Number.isFinite(diagonal) || diagonal < 1e-10) throw Error(invalid);
    span = diagonal * 0.54;
    const optical = layers.raySegments > 0 && selected < 0;
    const initial = optical ? new V(0.62,-1,0.25) : new V(1.1,-1.75,1.05);
    const dir = [initial,new V(0,-1,0),new V(0,0,1),new V(1,0,0),
                 new V(-1,0,0),new V(0,1,0),new V(0,0,-1)][view] || initial;
    camera.position.copy(dir.normalize().multiplyScalar(diagonal * 2)).add(center);
    if (view === 2 || view === 6) camera.up.set(0,view === 2 ? 1 : -1,0);
    else camera.up.set(view === 0 && optical ? 0.18 : 0,0,1);
    camera.near = diagonal / 1000;
    camera.far = diagonal * 5;
    camera.zoom = 1;
    camera.lookAt(center);
    controls.target.copy(center);
    controls.update();
    resize();
    const count = selected === -1 ? total : models[selected].userData.triangles;
    return {index: selected, triangles: count, size};
}

function tap(event) {
    if (selected !== -1 || models.length < 2) return;
    const r = canvas.getBoundingClientRect();
    camera.updateMatrixWorld();
    const ray = new THREE.Raycaster();
    ray.setFromCamera(new THREE.Vector2((event.clientX-r.left)/r.width*2-1,1-(event.clientY-r.top)/r.height*2),camera);
    const hit = ray.intersectObjects(models.filter(item => item.visible && item.material.opacity > 0), false)[0];
    if (hit) command('part',models.indexOf(hit.object));
}
function command(action, value) {
    if (!controls) return;
    if (action === 'view') fit(value);
    if (action === 'part' && (value === -1 || models[value])) {
        selected = value;
        applyVisibility();
        appearance();
        report({event:'selection', ...fit(0)});
    }
    if (action === 'style') {
        style = value;
        appearance();
    }
    if (action === 'visibility' && Array.isArray(value)) {
        const count = models.length + groups.length;
        const next = new Set(value.filter(i => Number.isInteger(i) && i >= 0 && i < count));
        if (next.size >= count) return;
        hidden = next;
        applyVisibility();
    }
    if (action === 'transparent') {
        transparent = !!value;
        appearance();
    }
    if (action === 'zoom') {
        camera.zoom = THREE.MathUtils.clamp(camera.zoom * (value > 0 ? 1.4 : 1 / 1.4), 0.2, 40);
        camera.updateProjectionMatrix();
        controls.update();
    }
    draw();
}

async function start(ext) {
    try {
        await parse(ext);
        const context = canvas.getContext('webgl2', {alpha: true, antialias: true});
        if (context) {
            renderer = new THREE.WebGLRenderer({canvas, context, antialias:true, alpha:true});
            renderer.setPixelRatio(Math.min(2, window.devicePixelRatio));
            scene.add(new THREE.HemisphereLight(0xffffff, 0xcddbeb, 1.88));
            const key = new THREE.DirectionalLight(0xfff9f2, 2.2);
            key.position.set(-2,-4,5);
            scene.add(key);
            const fill = new THREE.DirectionalLight(0xc4ddff, 1.45);
            fill.position.set(3,2,1);
            scene.add(fill);
            canvas.addEventListener('webglcontextlost', () =>
                report({event:'error', message:'图形资源已被系统回收，请重新打开模型。'}));
        } else {
            // Software fallback on iOS simulators and devices without WebGL 2.
            if (total > 25000) throw Error('当前环境无法使用图形加速。请单独导出较小的零件或在真机上打开。');
            software = softwareViewport(canvas, models);
        }
        annotations = annotationViewport(document.getElementById('annotations'),camera,layers,draw);
        controls = freeRotation(camera,canvas,draw,tap);
        new ResizeObserver(resize).observe(canvas);
        const details = fit(0);
        report({event:'loaded', names:models.map(m => m.name), fallback:!!software, ...details,
            raySegments:layers.raySegments, curveCount:layers.curveCount, skipped:layers.skipped,
            limited:layers.limited, missingSurfaces,
            groups:groups.map((g,i)=>({name:(g.name || '').slice(0,120),ray:i<layers.rays.length,
                count:i<layers.rays.length ? g.positions.length/6 : g.curves})),
            transparentParts:models.filter(m => m.userData.opacity < 1).length, transparent});
    } catch (error) {
        const message = /^[\u4e00-\u9fa5]/.test(error.message) ? error.message : '模型无法解析。请检查格式、文件完整性和可用内存。';
        report({event:'error',message});
    } finally {
        buffers.clear();
    }
}
window.cad = {chunk, start, command};
