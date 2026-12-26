import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { delimiter } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

const require = createRequire(import.meta.url);
const { build } = require('esbuild');
const { outputFiles: [bundle] } = await build({
    stdin: {
        contents: "export { OrthographicCamera, Vector3 } from 'three'; export { freeRotation } from './freeRotation.js';",
        resolveDir: fileURLToPath(new URL('.', import.meta.url))
    },
    bundle: true,
    format: 'esm',
    platform: 'browser',
    target: 'safari17',
    write: false,
    nodePaths: process.env.NODE_PATH?.split(delimiter) ?? []
});
const { freeRotation, OrthographicCamera, Vector3 } = await import(
    `data:text/javascript;base64,${Buffer.from(bundle.contents).toString('base64')}`
);

function viewport() {
    const doc = new EventTarget();
    doc.defaultView = new EventTarget();
    const frames = new Map();
    let frameID = 0;
    doc.defaultView.requestAnimationFrame = callback => {
        frames.set(++frameID, callback);
        return frameID;
    };
    doc.defaultView.cancelAnimationFrame = id => frames.delete(id);
    function frame() {
        for (const [id, callback] of Array.from(frames)) {
            if (frames.delete(id)) callback();
        }
    }
    const canvas = new EventTarget();
    canvas.ownerDocument = doc;
    canvas.style = { touchAction: 'auto' };
    canvas.bounds = { left: 40, top: 25, width: 300, height: 200 };
    canvas.getBoundingClientRect = () => canvas.bounds;
    // The document listener should still work if the browser cannot capture a pointer.
    canvas.setPointerCapture = () => { throw new Error('No active pointer'); };
    const camera = new OrthographicCamera(-3, 3, 2, -2, 0.1, 100);
    camera.position.set(0, 0, 10);
    camera.lookAt(0, 0, 0);
    const taps = [];
    let draws = 0;
    const controls = freeRotation(camera, canvas, () => { draws++; }, event => taps.push(event));

    function pointer(type, x, y, id = 1, properties = {}) {
        const event = Object.assign(new Event(type, { cancelable: true }), {
            pointerId: id, pointerType: 'touch', button: 0, clientX: x, clientY: y, isPrimary: id === 1, ...properties
        });
        (type === 'pointerdown' || type === 'lostpointercapture' ? canvas : doc).dispatchEvent(event);
        return event;
    }

    function wheel(deltaY) {
        const event = Object.assign(new Event('wheel', { cancelable: true }), {
            deltaMode: 0, deltaY, clientX: 190, clientY: 125
        });
        canvas.dispatchEvent(event);
        assert.equal(event.defaultPrevented, true);
    }

    function project(point) {
        camera.updateMatrixWorld();
        const ndc = point.clone().project(camera);
        const { left, top, width, height } = canvas.bounds;
        return [left + (ndc.x + 1) * width / 2, top + (1 - ndc.y) * height / 2];
    }

    return { canvas, camera, controls, doc, frame, pointer, wheel, taps, project, draws: () => draws };
}

function close(actual, expected, tolerance = 1e-9) {
    assert.ok(Math.abs(actual - expected) < tolerance, `${actual} ≠ ${expected}`);
}

function fingers(pointer, type, x, y, radius, degrees) {
    const radians = degrees * Math.PI / 180;
    const dx = radius * Math.cos(radians);
    const dy = radius * Math.sin(radians);
    pointer(type, x - dx, y - dy);
    pointer(type, x + dx, y + dy, 2);
}

function screenAngle(center, other) {
    return Math.atan2(other[1] - center[1], other[0] - center[0]) * 180 / Math.PI;
}

test('every drag direction follows the finger in screen space', () => {
    for (const [dx, dy] of [[16, 0], [-16, 0], [0, 16], [0, -16], [16, 16], [-16, -16], [-16, 16], [16, -16]]) {
        const { camera, controls, pointer, project, taps } = viewport();
        const feature = new Vector3(0, 0, 1);
        const [x, y] = project(feature);
        pointer('pointerdown', x, y);
        pointer('pointermove', x + dx, y + dy);
        pointer('pointerup', x + dx, y + dy);
        const [nextX, nextY] = project(feature);
        if (dx) assert.equal(Math.sign(nextX - x), Math.sign(dx));
        else close(nextX, x);
        if (dy) assert.equal(Math.sign(nextY - y), Math.sign(dy));
        else close(nextY, y);
        close(camera.position.distanceTo(controls.target), 10);
        assert.equal(taps.length, 0);
    }
});

test('continuous movement passes both poles without roll snaps', () => {
    const { camera, controls, pointer } = viewport();
    pointer('pointerdown', 190, 40);
    let previous = camera.quaternion.clone();
    for (let step = 1; step <= 40; step++) {
        pointer('pointermove', 190, 40 + step * 10);
        const theta = step * Math.PI / 20;
        close(camera.position.y, 10 * Math.sin(theta));
        close(camera.position.z, 10 * Math.cos(theta));
        close(camera.position.clone().sub(controls.target).dot(camera.up), 0);
        assert.ok(previous.dot(camera.quaternion) > 0.99);
        previous = camera.quaternion.clone();
    }
    pointer('pointerup', 190, 440);
    close(camera.position.z, 10);
});

test('the point under a pinch midpoint follows both translation and zoom', () => {
    const { camera, controls, frame, pointer, project, taps } = viewport();
    const feature = new Vector3(0, 0.7, 0);
    const [x, y] = project(feature);
    pointer('pointerdown', x - 50, y);
    pointer('pointerdown', x + 50, y, 2);
    pointer('pointermove', x - 60, y + 40);
    pointer('pointermove', x + 80, y + 40, 2);
    frame();
    close(camera.zoom, 1.4);
    const [nextX, nextY] = project(feature);
    close(nextX, x + 10);
    close(nextY, y + 40);
    close(camera.position.distanceTo(controls.target), 10);
    const rotation = camera.quaternion.clone();
    pointer('pointerup', x + 80, y + 40, 2);
    pointer('pointermove', x - 59, y + 40);
    assert.ok(rotation.angleTo(camera.quaternion) > 0);
    pointer('pointerup', x - 59, y + 40);
    assert.equal(taps.length, 0);
});

test('the midpoint anchors simultaneous twist, pan and pinch in both directions', () => {
    for (const direction of [-1, 1]) {
        const { camera, controls, frame, pointer, project } = viewport();
        const anchor = new Vector3(0.8, 0.7, 0);
        const nearby = new Vector3(1.8, 0.7, 0);
        const [x, y] = project(anchor);
        fingers(pointer, 'pointerdown', x, y, 45, 0);
        fingers(pointer, 'pointermove', x + 14, y + 23, 72, direction * 24);
        frame();
        close(camera.zoom, 1.6);
        const center = project(anchor);
        const other = project(nearby);
        close(center[0], x + 14);
        close(center[1], y + 23);
        close(Math.hypot(other[0] - center[0], other[1] - center[1]), 50 * 1.6);
        close(screenAngle(center, other), direction * 22);
        close(camera.position.distanceTo(controls.target), 10);
    }
});

test('coalescing touch updates and a small deadband avoid pinch and pan jitter', () => {
    const { camera, frame, pointer, project, draws } = viewport();
    const anchor = new Vector3(0, 0, 0);
    const nearby = new Vector3(1, 0, 0);
    const [x, y] = project(anchor);
    fingers(pointer, 'pointerdown', x, y, 45, 0);
    for (const [dy, radius, jitter] of [[40, 45, 0], [45, 60, 1.8], [50, 70, -1.6], [55, 75, 0]]) {
        fingers(pointer, 'pointermove', x, y + dy, radius, jitter);
        frame();
        close(screenAngle(project(anchor), project(nearby)), 0);
        close(project(anchor)[1], y + dy);
    }
    assert.equal(draws(), 4);
    close(camera.zoom, 75 / 45);
});

test('twist crosses the ±180 degree boundary without a jump', () => {
    const { frame, pointer, project } = viewport();
    const anchor = new Vector3(0.2, -0.3, 0);
    const nearby = new Vector3(1.2, -0.3, 0);
    const [x, y] = project(anchor);
    fingers(pointer, 'pointerdown', x, y, 55, 170);
    for (const degrees of [174, 179, 181, 186, 190]) {
        fingers(pointer, 'pointermove', x, y, 55, degrees);
        frame();
        close(screenAngle(project(anchor), project(nearby)), degrees - 172);
    }
});

test('lifting a finger commits pending roll and a new partner starts without a jump', () => {
    const { camera, frame, pointer, project, taps } = viewport();
    const anchor = new Vector3(0, 0, 0);
    const nearby = new Vector3(1, 0, 0);
    const [x, y] = project(anchor);
    fingers(pointer, 'pointerdown', x, y, 45, 0);
    fingers(pointer, 'pointermove', x, y, 45, 30);
    pointer('pointerup', x + 45 * Math.cos(Math.PI / 6), y + 45 * Math.sin(Math.PI / 6), 2);
    close(screenAngle(project(anchor), project(nearby)), 28);
    const remainingX = x - 45 * Math.cos(Math.PI / 6);
    const remainingY = y - 45 * Math.sin(Math.PI / 6);
    pointer('pointerdown', remainingX, remainingY - 65, 3);
    frame();
    close(screenAngle(project(anchor), project(nearby)), 28);
    pointer('pointercancel', remainingX, remainingY - 65, 3);
    const before = camera.quaternion.clone();
    pointer('pointermove', remainingX + 8, remainingY);
    assert.ok(before.angleTo(camera.quaternion) > 0);
    pointer('pointerup', remainingX + 8, remainingY);
    assert.equal(taps.length, 0);
});

test('a resized viewport rebases both touches together before resuming twist', () => {
    const { canvas, camera, frame, pointer, project, draws } = viewport();
    const anchor = new Vector3(0, 0, 0);
    const nearby = new Vector3(1, 0, 0);
    fingers(pointer, 'pointerdown', 190, 125, 45, 0);
    fingers(pointer, 'pointermove', 190, 125, 45, 25);
    canvas.bounds = { left: 0, top: 0, width: 450, height: 300 };
    fingers(pointer, 'pointermove', 225, 150, 65, 45);
    frame();
    assert.equal(draws(), 0);
    close(camera.zoom, 1);
    fingers(pointer, 'pointermove', 225, 150, 65, 60);
    frame();
    close(screenAngle(project(anchor), project(nearby)), 13);
});

test('light taps preserve the view and dragging back or canceling never selects', () => {
    const { camera, pointer, taps, draws } = viewport();
    pointer('pointerdown', 190, 100);
    pointer('pointermove', 192, 101);
    const tap = pointer('pointerup', 191, 101);
    assert.deepEqual(taps, [tap]);
    assert.equal(draws(), 0);
    close(camera.position.z, 10);
    pointer('pointerdown', 190, 100);
    pointer('pointermove', 209, 100);
    pointer('pointermove', 190, 100);
    pointer('pointerup', 190, 100);
    for (const event of ['pointercancel', 'lostpointercapture']) {
        pointer('pointerdown', 190, 100);
        pointer(event, 190, 100);
        pointer('pointerup', 190, 100);
    }
    assert.deepEqual(taps, [tap]);
});

test('an additional finger pauses the gesture without a change on lift', () => {
    const { camera, frame, pointer, taps, draws } = viewport();
    pointer('pointerdown', 90, 100);
    pointer('pointerdown', 150, 100, 2);
    pointer('pointerdown', 210, 110, 3);
    pointer('pointermove', 230, 100, 3);
    pointer('pointerup', 230, 100, 3);
    assert.equal(draws(), 0);
    pointer('pointermove', 75, 100);
    frame();
    close(camera.zoom, 1.25);
    pointer('pointerup', 150, 100, 2);
    pointer('pointerup', 75, 100);
    assert.equal(taps.length, 0);
});

test('resizing and resetting clear the previous drag baseline', () => {
    const { canvas, camera, controls, pointer, taps } = viewport();
    pointer('pointerdown', 130, 60);
    pointer('pointermove', 140, 76);
    const beforeResize = camera.quaternion.clone();
    canvas.bounds = { left: 0, top: 0, width: 350, height: 420 };
    pointer('pointermove', 110, 50);
    assert.deepEqual(camera.quaternion.toArray(), beforeResize.toArray());
    pointer('pointermove', 112, 50);
    assert.ok(beforeResize.angleTo(camera.quaternion) > 0);
    camera.position.set(0, 10, 0);
    camera.up.set(0, 0, -1);
    camera.lookAt(controls.target);
    controls.update();
    pointer('pointerup', 112, 50);
    assert.equal(taps.length, 0);
    close(camera.position.y, 10);
    close(camera.up.z, -1);
});

test('wheel zoom respects limits and disposal detaches input handlers', () => {
    const { canvas, camera, controls, pointer, wheel, taps, draws } = viewport();
    wheel(-5000);
    close(camera.zoom, 40);
    wheel(5000);
    close(camera.zoom, 0.2);
    camera.zoom = 1.4;
    camera.updateProjectionMatrix();
    controls.update();
    close(camera.zoom, 1.4);
    const before = draws();
    controls.dispose();
    assert.equal(canvas.style.touchAction, 'auto');
    pointer('pointerdown', 190, 100);
    pointer('pointermove', 240, 100);
    pointer('pointerup', 240, 100);
    assert.equal(draws(), before);
    assert.equal(taps.length, 0);
});
