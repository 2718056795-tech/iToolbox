// Independent STEP geometry. Project both WebGL and software views with the same
// camera, so a very thin path stays legible through a barrel at any orientation.
import { Box3, Matrix4, Vector3 } from 'three';

// A curve is not necessarily a ray (alignment rings, guides and paths are common).
const opticalName = /(?:^|[^a-z])(?:(?:light|optical|chief|marginal|principal|field)?rays?|raytrac(?:e|es|ing)|raypaths?|lightbeams?)(?:$|[^a-z])|光线|光線|光路|光束/i;
const axes = [new Vector3(1,0,0), new Vector3(0,1,0), new Vector3(0,0,1)];

export function stepLayers({ groups, skipped, limited = false }) {
    const layers = { rays:[], curves:[], raySegments:0, curveCount:0, skipped, limited, box:new Box3() };
    for (const group of groups) {
        const positions = group.positions;
        if (!positions?.length || positions.length % 6 || positions.some(x => !Number.isFinite(x))) {
            layers.skipped++;
            continue;
        }
        const optical = opticalName.test(group.name);
        const bounds = new Box3().setFromArray(positions);
        if (bounds.isEmpty()) continue;
        group.bounds = bounds;
        layers.box.union(bounds);
        if (optical) {
            layers.rays.push(group);
            layers.raySegments += positions.length / 6;
        } else {
            layers.curves.push(group);
            layers.curveCount += group.curves;
        }
    }
    return layers;
}

function colorFor(rgb, dark, optical) {
    // Unlit line colours are sRGB. Preserve the specified colour unless it
    // disappears against the current system appearance.
    const channel = v => v < 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4;
    const luminance = 0.2126 * channel(((rgb >> 16) & 255) / 255) +
                      0.7152 * channel(((rgb >> 8) & 255) / 255) +
                      0.0722 * channel((rgb & 255) / 255);
    if (dark && luminance < 0.18) return optical ? '#ffcc75' : '#8cded4';
    if (!dark && luminance > 0.52) return optical ? '#9a4811' : '#186b70';
    return '#' + rgb.toString(16).padStart(6,'0');
}

export function annotationViewport(canvas, camera, layers, invalidate) {
    const ctx = canvas.getContext('2d');
    const matrix = new Matrix4();
    const mode = window.matchMedia('(prefers-color-scheme: dark)');
    mode.addEventListener('change', invalidate);
    const hasLines = layers.rays.length || layers.curves.length;
    let width, height, scale;
    function setSize(w,h) {
        width = hasLines ? w : Math.min(w,82);
        height = hasLines ? h : Math.min(h,82);
        scale = Math.min(window.devicePixelRatio || 1, 2, 2048 / Math.max(1,width,height));
        canvas.style.width = width + 'px';
        canvas.style.height = height + 'px';
        canvas.width = Math.max(1, Math.round(width*scale));
        canvas.height = Math.max(1, Math.round(height*scale));
        ctx.setTransform(scale,0,0,scale,0,0);
    }
    function lines(groups, optical) {
        const e = matrix.elements, w = width / 2, h = height / 2;
        // Preserve every segment. Dense ray fans would fill their entire
        // projected silhouette if drawn with the same width as a few guides.
        const dense = optical && layers.raySegments > 300;
        ctx.globalAlpha = dense ? 0.70 : optical ? 0.88 : 0.92;
        ctx.lineWidth = dense ? Math.min(0.8, Math.max(0.34, 0.76/scale, camera.zoom*0.25)) : optical ? 0.9 : 1.3;
        for (const group of groups) {
            if (!group.visible) continue;
            const {positions:p, color} = group;
            ctx.strokeStyle = colorFor(color,mode.matches,optical);
            ctx.beginPath();
            for (let i=0;i<p.length;i+=6) {
                const x = p[i], y = p[i+1], z = p[i+2], u = p[i+3], v = p[i+4], t = p[i+5];
                const ax = (1+e[0]*x+e[4]*y+e[8]*z+e[12])*w;
                const ay = (1-e[1]*x-e[5]*y-e[9]*z-e[13])*h;
                const bx = (1+e[0]*u+e[4]*v+e[8]*t+e[12])*w;
                const by = (1-e[1]*u-e[5]*v-e[9]*t-e[13])*h;
                if ((ax<0 && bx<0) || (ax>width && bx>width) ||
                    (ay<0 && by<0) || (ay>height && by>height)) continue;
                ctx.moveTo(ax,ay);
                ctx.lineTo(bx,by);
                if (i%12288===12282) { ctx.stroke(); ctx.beginPath(); }
            }
            ctx.stroke();
        }
        ctx.globalAlpha = 1;
    }
    function orientation() {
        if (Math.min(width,height)<74) return;
        const inverse = camera.quaternion.clone().invert();
        const dark = mode.matches;
        const colors = dark ? ['#ff8884','#8be9ba','#80bdff'] : ['#c03832','#00734c','#0967c8'];
        ctx.save();
        ctx.translate(41,height-41);
        ctx.fillStyle = dark ? 'rgba(20,24,30,.74)' : 'rgba(250,252,253,.77)';
        ctx.beginPath();ctx.arc(0,0,32,0,Math.PI*2);ctx.fill();
        ctx.textAlign = 'center';
        ctx.textBaseline = 'middle';
        ctx.font = '600 10px -apple-system,system-ui,sans-serif';
        ctx.lineWidth = 1.7;
        ctx.lineCap = 'round';
        const projected = axes.map((axis,i)=>({i,v:axis.clone().applyQuaternion(inverse)}));
        for (const {i,v} of projected.sort((a,b)=>a.v.z-b.v.z)) {
            ctx.strokeStyle = ctx.fillStyle = colors[i];
            ctx.beginPath();ctx.moveTo(0,0);ctx.lineTo(v.x*17,-v.y*17);ctx.stroke();
            ctx.fillText('XYZ'[i],v.x*24,-v.y*24);
        }
        ctx.restore();
    }
    function render(showCurves) {
        ctx.clearRect(0,0,width,height);
        if (hasLines && showCurves) {
            camera.updateMatrixWorld();
            matrix.multiplyMatrices(camera.projectionMatrix,camera.matrixWorldInverse);
            lines(layers.curves,false);
            lines(layers.rays,true);
        }
        orientation();
    }
    return {setSize,render};
}
