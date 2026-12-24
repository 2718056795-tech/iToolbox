// Only the model viewport lives in WebKit. Swift owns selection, status and controls.
// The host passes bytes as arguments, never evaluates file contents as code.
import * as THREE from 'three';
import { softwareViewport } from './software.js';
import { OrbitControls } from 'three/addons/controls/OrbitControls.js';
import { OBJLoader } from 'three/addons/loaders/OBJLoader.js';
import { STLLoader } from 'three/addons/loaders/STLLoader.js';

const canvas = document.querySelector('canvas');
const scene = new THREE.Scene();
const camera = new THREE.OrthographicCamera(-1, 1, 1, -1, 0.01, 100);
const models = [];
let renderer, controls, software, selected = -1, style = 0, total = 0, span, frame;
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

function part(name, geometry, color) {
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
        const api = await window.occtimportjs({ wasmBinary: buffers.get('wasm'), print: () => {}, printErr: () => {} });
        const method = step ? 'ReadStepFile' : 'ReadIgesFile';
        const data = api[method](bytes, {
            linearUnit: 'millimeter', linearDeflectionType: 'bounding_box_ratio',
            linearDeflection: 0.001, angularDeflection: 0.35
        });
        if (!data.success) throw Error(invalid);
        for (const src of data.meshes) {
            const g = new THREE.BufferGeometry();
            g.setAttribute('position', new THREE.Float32BufferAttribute(src.attributes.position.array, 3));
            if (src.attributes.normal) g.setAttribute('normal', new THREE.Float32BufferAttribute(src.attributes.normal.array, 3));
            g.setIndex(src.index.array);
            part(src.name, g, src.color && new THREE.Color(...src.color));
        }
    }
    if (!models.length) throw Error(invalid);
}

function draw() {
    if (frame || !controls) return;
    frame = requestAnimationFrame(() => {
        frame = null;
        if (renderer) renderer.render(scene, camera);
        else software.render(scene, camera);
    });
}
function resize() {
    const w = Math.max(1, canvas.clientWidth), h = Math.max(1, canvas.clientHeight);
    if (renderer) renderer.setSize(w, h, false);
    camera.top = Math.max(1, h / w) * span;
    camera.right = Math.max(1, w / h) * span;
    camera.bottom = -camera.top;
    camera.left = -camera.right;
    camera.updateProjectionMatrix();
    draw();
}
function fit(view) {
    const box = new THREE.Box3();
    for (const item of models) if (item.visible) box.union(item.geometry.boundingBox);
    const center = box.getCenter(new V());
    const diagonal = box.getSize(new V()).length();
    span = diagonal * 0.54;
    const dir = [new V(1.1,-1.75,1.05),new V(0,-1,0),new V(0,0,1),new V(1,0,0)][view];
    camera.position.copy(dir.normalize().multiplyScalar(diagonal * 2)).add(center);
    camera.up.set(0, 0, 1);
    camera.near = diagonal / 1000;
    camera.far = diagonal * 5;
    camera.zoom = 1;
    camera.lookAt(center);
    controls.target.copy(center);
    controls.update();
    resize();
    const count = selected === -1 ? total : models[selected].userData.triangles;
    return {index: selected, triangles: count, size: box.getSize(new V()).toArray()};
}
function command(action, value) {
    if (!controls) return;
    if (action === 'view') fit(value);
    if (action === 'part' && (value === -1 || models[value])) {
        selected = value;
        models.forEach((item, i) => { item.visible = value === -1 || i === value; });
        report({event:'selection', ...fit(0)});
    }
    if (action === 'style') {
        style = value;
        for (const item of models) {
            item.material.wireframe = style === 1;
            item.material.needsUpdate = true;
        }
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
        camera.up.set(0, 0, 1);
        controls = new OrbitControls(camera, canvas);
        controls.minZoom = 0.2;
        controls.maxZoom = 40;
        controls.addEventListener('change', draw);
        new ResizeObserver(() => {
            if (software) software.setSize(canvas.clientWidth, canvas.clientHeight);
            resize();
        }).observe(canvas);
        if (software) software.setSize(canvas.clientWidth, canvas.clientHeight);
        const details = fit(0);
        let tap;
        canvas.addEventListener('pointerdown', event => {
            tap = event.isPrimary ? [event.clientX, event.clientY] : null;
        });
        canvas.addEventListener('pointerup', event => {
            if (!tap || selected !== -1 || models.length < 2 || Math.hypot(event.clientX-tap[0],event.clientY-tap[1]) > 5) return;
            camera.updateMatrixWorld();
            const ray = new THREE.Raycaster();
            ray.setFromCamera(new THREE.Vector2(event.clientX / canvas.clientWidth*2-1,1-event.clientY / canvas.clientHeight*2),camera);
            const hit = ray.intersectObjects(models, false)[0];
            if (hit) command('part',models.indexOf(hit.object));
        });
        report({event:'loaded', names:models.map(m => m.name), fallback:!!software, ...details});
    } catch (error) {
        const message = /^[\u4e00-\u9fa5]/.test(error.message) ? error.message : '模型无法解析。请检查格式、文件完整性和可用内存。';
        report({event:'error',message});
    } finally {
        buffers.clear();
    }
}
window.cad = {chunk, start, command};
