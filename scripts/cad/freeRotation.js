import { MathUtils, Quaternion, Vector3 } from 'three';

const minZoom = 0.2;
const maxZoom = 40;
const tapTolerance = 5;
const twistTolerance = MathUtils.degToRad(2);
const minimumTwistSeparation = 18;

export function freeRotation(camera, canvas, onChange, onTap) {
    const target = new Vector3();
    const axis = new Vector3();
    const rotation = new Quaternion();
    const translation = new Vector3();
    const nextAnchor = new Vector3();
    const pointers = new Map();
    const doc = canvas.ownerDocument;
    const view = doc.defaultView;
    const previousTouchAction = canvas.style.touchAction;
    let bounds, tap, pair, pairFrame;
    let twistRemainder = 0;

    function rotate(dx, dy) {
        const distance = Math.hypot(dx, dy);
        if (!distance) return;
        // Screen-space trackball rotation, following Three.js TrackballControls.
        // Rotate the eye and its local basis together so neither pole is special.
        axis.set(-dy, -dx, 0).normalize().applyQuaternion(camera.quaternion);
        rotation.setFromAxisAngle(axis, distance * Math.PI / Math.min(bounds.width, bounds.height));
        camera.position.sub(target).applyQuaternion(rotation).add(target);
        camera.quaternion.premultiply(rotation).normalize();
        camera.up.set(0, 1, 0).applyQuaternion(camera.quaternion);
        onChange?.();
    }

    // Keep the world point under the old gesture midpoint under the new one.
    function transformAt(x, y, nextX, nextY, scale, roll = 0) {
        const zoom = camera.zoom;
        const nextZoom = MathUtils.clamp(zoom * scale, minZoom, maxZoom);
        const left = bounds.left + bounds.width / 2;
        const top = bounds.top + bounds.height / 2;
        const horizontal = (camera.right - camera.left) / bounds.width;
        const vertical = (camera.top - camera.bottom) / bounds.height;
        const centerX = (camera.right + camera.left) / 2;
        const centerY = (camera.top + camera.bottom) / 2;
        translation.set(centerX + (x - left) * horizontal / zoom, centerY + (top - y) * vertical / zoom, 0)
            .applyQuaternion(camera.quaternion);
        if (roll) {
            rotation.setFromAxisAngle(axis.set(0, 0, 1), roll);
            camera.quaternion.multiply(rotation).normalize();
            camera.up.set(0, 1, 0).applyQuaternion(camera.quaternion);
        }
        nextAnchor.set(centerX + (nextX - left) * horizontal / nextZoom, centerY + (top - nextY) * vertical / nextZoom, 0)
            .applyQuaternion(camera.quaternion);
        translation.sub(nextAnchor);
        const moved = translation.lengthSq() > 0;
        if (moved) {
            camera.position.add(translation);
            target.add(translation);
        }
        if (nextZoom !== zoom) {
            camera.zoom = nextZoom;
            camera.updateProjectionMatrix();
        }
        if (moved || roll || nextZoom !== zoom) onChange?.();
    }

    function pairPosition() {
        const pointersInOrder = pointers.values();
        const first = pointersInOrder.next().value;
        const second = pointersInOrder.next().value;
        const dx = second.x - first.x;
        const dy = second.y - first.y;
        return { x: (first.x + second.x) / 2, y: (first.y + second.y) / 2, dx, dy, distance: Math.hypot(dx, dy) };
    }

    function resetPair() {
        if (pairFrame !== undefined) view.cancelAnimationFrame(pairFrame);
        pairFrame = undefined;
        pair = pointers.size === 2 ? pairPosition() : undefined;
        twistRemainder = 0;
    }

    function transformPair() {
        pairFrame = undefined;
        if (pointers.size !== 2) return;
        refreshBounds();
        if (bounds.width <= 0 || bounds.height <= 0) return;
        const previous = pair;
        pair = pairPosition();
        if (!previous) return;
        const scale = previous.distance >= 1 && pair.distance >= 1 ? pair.distance / previous.distance : 1;
        let roll = 0;
        if (previous.distance >= minimumTwistSeparation && pair.distance >= minimumTwistSeparation) {
            const cross = previous.dx * pair.dy - previous.dy * pair.dx;
            const dot = previous.dx * pair.dx + previous.dy * pair.dy;
            // The signed angle between the vectors wraps naturally at ±π. Keep a
            // small amount of angular play so parallel pinches do not add roll.
            twistRemainder += Math.atan2(cross, dot);
            const held = MathUtils.clamp(twistRemainder, -twistTolerance, twistTolerance);
            roll = twistRemainder - held;
            twistRemainder = held;
        } else {
            twistRemainder = 0;
        }
        transformAt(previous.x, previous.y, pair.x, pair.y, scale, roll);
    }

    function refreshBounds() {
        const next = canvas.getBoundingClientRect();
        const same = bounds && bounds.left === next.left && bounds.top === next.top &&
            bounds.width === next.width && bounds.height === next.height;
        bounds = next;
        if (!same) {
            tap = undefined;
            pair = undefined;
            twistRemainder = 0;
        }
        return same && bounds.width > 0 && bounds.height > 0;
    }

    function down(event) {
        const { pointerId: id, pointerType: type, button, clientX: x, clientY: y } = event;
        if (pointers.has(id) || button < 0 || button > 2) return;
        if (pointers.size && (type !== 'touch' || pointers.values().next().value.type !== 'touch')) return;
        refreshBounds();
        const mode = button === 1 ? 'zoom' : button === 2 || event.shiftKey || event.ctrlKey || event.metaKey ? 'pan' : 'rotate';
        pointers.set(id, { x, y, type, mode });
        resetPair();
        tap = pointers.size === 1 && event.isPrimary && mode === 'rotate' ? { id, x, y } : undefined;
        // Document listeners still handle the drag if WebKit cannot capture it.
        try { canvas.setPointerCapture(id); } catch {}
        if (event.cancelable) event.preventDefault();
    }

    function move(event) {
        const contact = pointers.get(event.pointerId);
        if (!contact) return;
        let { x, y } = contact;
        const { clientX: nextX, clientY: nextY } = event;
        contact.x = nextX;
        contact.y = nextY;
        const sameBounds = refreshBounds();
        if (event.cancelable) event.preventDefault();

        if (pointers.size === 2) {
            // A browser reports each finger separately. Sample them together so
            // a translation does not briefly look like a twist around one finger.
            pairFrame ??= view.requestAnimationFrame(transformPair);
        } else if (pointers.size === 1 && sameBounds) {
            if (tap) {
                if (Math.hypot(nextX - tap.x, nextY - tap.y) <= tapTolerance) return;
                ({ x, y } = tap);
                tap = undefined;
            }
            if (contact.mode === 'pan') transformAt(x, y, nextX, nextY, 1);
            else if (contact.mode === 'zoom') transformAt(x, y, x, y, Math.exp((y - nextY) / 160));
            else rotate(nextX - x, nextY - y);
        }
    }

    function up(event) {
        if (!pointers.has(event.pointerId)) return;
        move(event);
        if (pairFrame !== undefined) {
            view.cancelAnimationFrame(pairFrame);
            transformPair();
        }
        const { clientX: x, clientY: y } = event;
        const hit = tap?.id === event.pointerId && x >= bounds.left && x < bounds.left + bounds.width &&
            y >= bounds.top && y < bounds.top + bounds.height;
        cancel(event);
        if (hit) onTap?.(event);
    }

    function cancel(event) {
        if (pointers.delete(event.pointerId)) {
            tap = undefined;
            resetPair();
        }
    }

    function clear() {
        const ids = Array.from(pointers.keys());
        pointers.clear();
        tap = undefined;
        resetPair();
        for (const id of ids) {
            if (canvas.hasPointerCapture?.(id)) {
                try { canvas.releasePointerCapture(id); } catch {}
            }
        }
    }

    function wheel(event) {
        event.preventDefault();
        refreshBounds();
        if (bounds.width <= 0 || bounds.height <= 0) return;
        const delta = event.deltaY * (event.deltaMode === 1 ? 16 : event.deltaMode === 2 ? bounds.height : 1);
        const { clientX: x, clientY: y } = event;
        transformAt(x, y, x, y, Math.exp(-delta / 300));
    }

    function contextMenu(event) { event.preventDefault(); }

    canvas.style.touchAction = 'none';
    canvas.addEventListener('pointerdown', down);
    canvas.addEventListener('lostpointercapture', cancel);
    canvas.addEventListener('wheel', wheel, { passive: false });
    canvas.addEventListener('contextmenu', contextMenu);
    doc.addEventListener('pointermove', move);
    doc.addEventListener('pointerup', up);
    doc.addEventListener('pointercancel', cancel);
    view.addEventListener('blur', clear);

    return {
        target,
        update() {
            clear();
            camera.up.set(0, 1, 0).applyQuaternion(camera.quaternion);
            onChange?.();
        },
        dispose() {
            clear();
            canvas.style.touchAction = previousTouchAction;
            canvas.removeEventListener('pointerdown', down);
            canvas.removeEventListener('lostpointercapture', cancel);
            canvas.removeEventListener('wheel', wheel);
            canvas.removeEventListener('contextmenu', contextMenu);
            doc.removeEventListener('pointermove', move);
            doc.removeEventListener('pointerup', up);
            doc.removeEventListener('pointercancel', cancel);
            view.removeEventListener('blur', clear);
        }
    };
}
