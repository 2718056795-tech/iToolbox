// Orthographic fallback for systems without WebGL 2. Per-pixel depth keeps
// overlapping surfaces occluded on assemblies with intersecting triangles.
import { Matrix4, Vector3 } from 'three';
export function softwareViewport(canvas, models) {
    const ctx = canvas.getContext('2d');
    const matrix = new Matrix4(), point = new Vector3(), normal = new Vector3(), edge = new Vector3();
    const light = new Vector3(-0.35, 0.6, 0.74).normalize();
    let image, depth, surface, shading, covered;
    const hasAlpha = models.some(m => m.userData.opacity < 1);
    function setSize(w, h) {
        const scale = Math.min(devicePixelRatio, 1.5, 960 / Math.max(w, h));
        const width = Math.max(1, Math.round(w * scale)), height = Math.max(1, Math.round(h * scale));
        if (image && canvas.width === width && canvas.height === height) return;
        canvas.width = width;
        canvas.height = height;
        image = ctx.createImageData(canvas.width, canvas.height);
        depth = new Float32Array(canvas.width * canvas.height);
        if (hasAlpha) {
            surface = new Float32Array(depth.length).fill(Infinity);
            shading = new Float32Array(depth.length);
            covered = new Uint32Array(depth.length);
        }
    }
    function render(scene, camera) {
        const w = canvas.width, h = canvas.height;
        image.data.fill(0);
        depth.fill(Infinity);
        camera.updateMatrixWorld();
        matrix.multiplyMatrices(camera.projectionMatrix, camera.matrixWorldInverse);
        const ordered = models.filter(m => m.visible && m.material.opacity > 0);
        if (hasAlpha) {
            // Opaque surfaces first. Sort translucent parts back-to-front, then
            // composite their closest surface once per pixel, not once per face.
            for (const mesh of ordered) {
                mesh.userData.sortZ = mesh.material.transparent
                    ? mesh.geometry.boundingBox.getCenter(point).applyMatrix4(matrix).z : Infinity;
            }
            ordered.sort((a,b) => b.userData.sortZ-a.userData.sortZ);
        }
        for (const mesh of ordered) {
            const g = mesh.geometry, wire = mesh.material.wireframe;
            const opacity = mesh.material.opacity;
            let count = 0;
            const pos = g.getAttribute('position'), indices = g.index?.array;
            const rgb = mesh.material.color.clone().convertLinearToSRGB();
            const vertices = mesh.userData.points ??= Array.from({length:pos.count},()=>new Vector3());
            for (let i=0; i<pos.count; i++) {
                point.fromBufferAttribute(pos,i).applyMatrix4(matrix);
                vertices[i].set(0.5*w*(1+point.x),0.5*h*(1-point.y),point.z*w);
            }
            const length = indices ? indices.length : pos.count;
            for (let i=0; i<length; i+=3) {
                const a = vertices[indices ? indices[i] : i];
                const b = vertices[indices ? indices[i+1] : i+1];
                const c = vertices[indices ? indices[i+2] : i+2];
                const det = (b.y-c.y)*(a.x-c.x)+(c.x-b.x)*(a.y-c.y);
                if (Math.abs(det) < 0.001) continue;
                const minX = Math.max(0, Math.floor(Math.min(a.x,b.x,c.x)));
                const maxX = Math.min(w-1, Math.ceil(Math.max(a.x,b.x,c.x)));
                const minY = Math.max(0, Math.floor(Math.min(a.y,b.y,c.y)));
                const maxY = Math.min(h-1, Math.ceil(Math.max(a.y,b.y,c.y)));
                if (minX>maxX || minY>maxY) continue;
                normal.subVectors(b,a).cross(edge.subVectors(c,a)).normalize();
                normal.z *= camera.top * 0.8 / camera.far / camera.zoom;
                normal.normalize();
                const f = wire ? 1 : 0.65 + Math.max(0, normal.dot(light) * Math.sign(det)) * 0.55;
                for (let y=minY; y<=maxY; ++y) for (let x=minX; x<=maxX; ++x) {
                    const dx=x+.5-c.x, dy=y+.5-c.y;
                    const s=((b.y-c.y)*dx+(c.x-b.x)*dy)/det;
                    const t=((c.y-a.y)*dx+(a.x-c.x)*dy)/det;
                    const u=1-s-t;
                    if (s<0 || t<0 || u<0 || (wire && Math.min(s,t,u)>.03)) continue;
                    const z=s*a.z+t*b.z+u*c.z, j=y*w+x;
                    if (z>=depth[j]) continue;
                    if (opacity < 1) {
                        if (z>=surface[j]) continue;
                        if (surface[j]===Infinity) covered[count++]=j;
                        surface[j]=z;
                        shading[j]=f;
                        continue;
                    }
                    depth[j]=z;
                    image.data[j*4]=rgb.r*f*255;
                    image.data[j*4+1]=rgb.g*f*255;
                    image.data[j*4+2]=rgb.b*f*255;
                    image.data[j*4+3]=255;
                }
            }
            for (let i=0;i<count;i++) {
                const j=covered[i], p=j*4, dst=image.data;
                const bg=dst[p+3]*(1-opacity)/255;
                const alpha=opacity+bg, fg=opacity*255*shading[j];
                dst[p]=(rgb.r*fg+dst[p]*bg)/alpha;
                dst[p+1]=(rgb.g*fg+dst[p+1]*bg)/alpha;
                dst[p+2]=(rgb.b*fg+dst[p+2]*bg)/alpha;
                dst[p+3]=alpha*255;
                surface[j]=Infinity;
            }
        }
        ctx.putImageData(image,0,0);
    }
    return {render,setSize};
}
