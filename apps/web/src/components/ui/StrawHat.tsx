import { useEffect, useRef } from 'react';
import './StrawHat.css';

type ThreeModule = typeof import('three');

const clamp = (v: number, min: number, max: number) => Math.min(max, Math.max(min, v));

function makeStrawTexture(THREE: ThreeModule) {
  const size = 1024;
  const canvas = document.createElement('canvas');
  canvas.width = size;
  canvas.height = size;
  const ctx = canvas.getContext('2d');
  if (!ctx) return null;

  ctx.fillStyle = '#e2b569';
  ctx.fillRect(0, 0, size, size);

  const rows = 72;
  const rowH = size / rows;
  for (let row = 0; row < rows; row += 1) {
    const y = row * rowH;
    ctx.fillStyle = row % 2 === 0 ? 'rgba(255, 232, 178, 0.28)' : 'rgba(158, 112, 44, 0.2)';
    ctx.fillRect(0, y, size, rowH);

    const dash = 14;
    const offset = row % 2 === 0 ? 0 : dash / 2;
    for (let x = -dash; x < size + dash; x += dash) {
      const dark = Math.random() > 0.5;
      const alpha = 0.08 + Math.random() * 0.16;
      ctx.fillStyle = dark
        ? `rgba(122, 82, 28, ${alpha})`
        : `rgba(255, 244, 208, ${alpha})`;
      ctx.fillRect(x + offset, y + rowH * 0.22, dash * 0.82, rowH * 0.56);
    }

    ctx.fillStyle = 'rgba(96, 62, 18, 0.18)';
    ctx.fillRect(0, y + rowH - 1.5, size, 1.5);
  }

  const texture = new THREE.CanvasTexture(canvas);
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.wrapS = THREE.RepeatWrapping;
  texture.wrapT = THREE.RepeatWrapping;
  texture.anisotropy = 4;
  return texture;
}

function makeRibbonTexture(THREE: ThreeModule) {
  const canvas = document.createElement('canvas');
  canvas.width = 512;
  canvas.height = 64;
  const ctx = canvas.getContext('2d');
  if (!ctx) return null;
  ctx.fillStyle = '#c62030';
  ctx.fillRect(0, 0, 512, 64);
  for (let x = 0; x < 512; x += 4) {
    ctx.fillStyle = `rgba(255, 120, 120, ${0.04 + Math.random() * 0.06})`;
    ctx.fillRect(x, 0, 2, 64);
  }
  const texture = new THREE.CanvasTexture(canvas);
  texture.colorSpace = THREE.SRGBColorSpace;
  texture.wrapS = THREE.RepeatWrapping;
  texture.repeat.set(6, 1);
  return texture;
}

function mount(THREE: ThreeModule, host: HTMLElement): () => void {
  const width = host.clientWidth || 520;
  const height = host.clientHeight || Math.round(width * 0.75);

  const renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true });
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
  renderer.setSize(width, height);
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  renderer.toneMapping = THREE.ACESFilmicToneMapping;
  renderer.toneMappingExposure = 1.12;
  renderer.domElement.className = 'dl-hat3d-canvas';

  const scene = new THREE.Scene();
  const camera = new THREE.PerspectiveCamera(30, width / height, 0.1, 100);
  camera.position.set(0, 1.55, 4.55);
  camera.lookAt(0, 0.14, 0);

  const hemi = new THREE.HemisphereLight(0xffe9c4, 0x2a1006, 1.15);
  scene.add(hemi);

  const key = new THREE.DirectionalLight(0xfff3da, 2.1);
  key.position.set(2.8, 4.2, 3.4);
  scene.add(key);

  const rim = new THREE.DirectionalLight(0xff3a2f, 1.7);
  rim.position.set(-3.4, 1.6, -2.4);
  scene.add(rim);

  const fill = new THREE.DirectionalLight(0xffb27a, 0.75);
  fill.position.set(-1.8, -0.6, 3);
  scene.add(fill);

  const straw = makeStrawTexture(THREE);
  const ribbonTex = makeRibbonTexture(THREE);

  const strawMaterial = new THREE.MeshStandardMaterial({
    map: straw ?? undefined,
    bumpMap: straw ?? undefined,
    bumpScale: 0.22,
    color: 0xffffff,
    roughness: 0.92,
    metalness: 0,
    side: THREE.DoubleSide,
  });

  const ribbonMaterial = new THREE.MeshStandardMaterial({
    map: ribbonTex ?? undefined,
    color: 0xffffff,
    roughness: 0.58,
    metalness: 0.04,
    side: THREE.DoubleSide,
  });

  const rig = new THREE.Group();
  rig.position.y = 0.24;
  scene.add(rig);

  const hat = new THREE.Group();
  hat.position.y = -0.24;
  rig.add(hat);

  const crownProfile = [
    new THREE.Vector2(0.628, 0),
    new THREE.Vector2(0.643, 0.06),
    new THREE.Vector2(0.649, 0.13),
    new THREE.Vector2(0.646, 0.2),
    new THREE.Vector2(0.634, 0.28),
    new THREE.Vector2(0.607, 0.36),
    new THREE.Vector2(0.562, 0.43),
    new THREE.Vector2(0.492, 0.492),
    new THREE.Vector2(0.39, 0.537),
    new THREE.Vector2(0.238, 0.561),
    new THREE.Vector2(0, 0.566),
  ];
  const crown = new THREE.Mesh(new THREE.LatheGeometry(crownProfile, 160), strawMaterial);
  hat.add(crown);

  const brimProfile = [
    new THREE.Vector2(0.6, 0.05),
    new THREE.Vector2(0.86, 0.02),
    new THREE.Vector2(1.12, -0.024),
    new THREE.Vector2(1.3, -0.062),
    new THREE.Vector2(1.33, -0.072),
    new THREE.Vector2(1.33, -0.1),
    new THREE.Vector2(1.3, -0.092),
    new THREE.Vector2(1.12, -0.054),
    new THREE.Vector2(0.86, -0.012),
    new THREE.Vector2(0.6, 0.006),
  ];
  const brimGeometry = new THREE.LatheGeometry(brimProfile, 200);
  const brimPos = brimGeometry.attributes.position as import('three').BufferAttribute;
  for (let i = 0; i < brimPos.count; i += 1) {
    const x = brimPos.getX(i);
    const z = brimPos.getZ(i);
    const radius = Math.hypot(x, z);
    if (radius > 0.95) {
      const angle = Math.atan2(z, x);
      const ripple = Math.sin(angle * 7) * 0.012 + Math.sin(angle * 3 + 1.1) * 0.008;
      brimPos.setY(i, brimPos.getY(i) + ripple * (radius - 0.95));
    }
  }
  brimPos.needsUpdate = true;
  brimGeometry.computeVertexNormals();
  const brim = new THREE.Mesh(brimGeometry, strawMaterial);
  hat.add(brim);

  const ribbon = new THREE.Mesh(
    new THREE.CylinderGeometry(0.657, 0.652, 0.175, 160, 1, true),
    ribbonMaterial,
  );
  ribbon.position.y = 0.09;
  hat.add(ribbon);

  host.appendChild(renderer.domElement);

  const state = {
    userYaw: 0,
    userPitch: 0.02,
    targetYaw: 0,
    targetPitch: 0.02,
    hoverYaw: 0,
    hoverPitch: 0,
    idle: 1,
    lastTouch: 0,
    dragging: false,
    pointerId: -1,
    pointerX: 0,
    pointerY: 0,
  };

  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  const canvas = renderer.domElement;
  canvas.style.touchAction = 'pan-y';

  const onPointerDown = (event: PointerEvent) => {
    state.dragging = true;
    state.pointerId = event.pointerId;
    state.pointerX = event.clientX;
    state.pointerY = event.clientY;
    state.lastTouch = performance.now();
    host.classList.add('is-dragging');
    canvas.setPointerCapture(event.pointerId);
  };

  const onPointerMove = (event: PointerEvent) => {
    if (state.dragging && event.pointerId === state.pointerId) {
      const dx = event.clientX - state.pointerX;
      const dy = event.clientY - state.pointerY;
      state.pointerX = event.clientX;
      state.pointerY = event.clientY;
      state.targetYaw += dx * 0.011;
      state.targetPitch = clamp(state.targetPitch + dy * 0.006, -0.4, 0.42);
      state.lastTouch = performance.now();
      state.idle = 0;
      return;
    }
    const rect = canvas.getBoundingClientRect();
    const nx = ((event.clientX - rect.left) / rect.width) * 2 - 1;
    const ny = ((event.clientY - rect.top) / rect.height) * 2 - 1;
    state.hoverYaw = clamp(nx, -1.2, 1.2) * 0.34;
    state.hoverPitch = clamp(ny, -1.2, 1.2) * 0.16;
  };

  const endDrag = (event: PointerEvent) => {
    if (!state.dragging || event.pointerId !== state.pointerId) return;
    state.dragging = false;
    state.pointerId = -1;
    state.lastTouch = performance.now();
    host.classList.remove('is-dragging');
  };

  const onPointerLeave = () => {
    state.hoverYaw = 0;
    state.hoverPitch = 0;
  };

  canvas.addEventListener('pointerdown', onPointerDown);
  canvas.addEventListener('pointermove', onPointerMove);
  canvas.addEventListener('pointerup', endDrag);
  canvas.addEventListener('pointercancel', endDrag);
  canvas.addEventListener('pointerleave', onPointerLeave);

  const resize = () => {
    const w = host.clientWidth || width;
    const h = host.clientHeight || height;
    renderer.setSize(w, h, false);
    camera.aspect = w / h;
    camera.updateProjectionMatrix();
  };
  const observer = new ResizeObserver(resize);
  observer.observe(host);

  const start = performance.now();
  const shadow = host.querySelector<HTMLElement>('.dl-hat3d-shadow');
  let frame = 0;
  let visible = true;
  const visibility = new IntersectionObserver((entries) => {
    visible = entries[0]?.isIntersecting ?? true;
  });
  visibility.observe(host);

  const render = () => {
    frame = requestAnimationFrame(render);
    if (!visible) return;

    const t = (performance.now() - start) / 1000;
    if (state.idle < 1 && performance.now() - state.lastTouch > 2600) {
      state.idle = Math.min(1, state.idle + 0.012);
    }

    const idle = reduced ? 0 : state.idle;
    const yawTarget = state.targetYaw + (state.dragging ? 0 : state.hoverYaw) + Math.sin(t * 0.42) * 0.62 * idle;
    const pitchTarget =
      state.targetPitch +
      (state.dragging ? 0 : state.hoverPitch) +
      (0.1 + Math.sin(t * 0.63) * 0.07) * idle;
    const roll = Math.sin(t * 0.5) * 0.06 * idle;

    rig.rotation.y += (yawTarget - rig.rotation.y) * 0.075;
    rig.rotation.x += (pitchTarget - rig.rotation.x) * 0.075;
    rig.rotation.z += (roll - rig.rotation.z) * 0.06;
    const lift = Math.sin(t * 0.75) * 0.045 * idle;
    rig.position.y += (0.24 + lift - rig.position.y) * 0.08;

    if (shadow) {
      const scale = 1 - (rig.position.y - 0.24) * 1.6;
      shadow.style.transform = `translateX(-50%) scale(${scale.toFixed(3)})`;
      shadow.style.opacity = (0.72 - (rig.position.y - 0.24) * 1.2).toFixed(3);
    }

    renderer.render(scene, camera);
  };

  renderer.render(scene, camera);
  host.classList.add('is-webgl');
  render();

  return () => {
    cancelAnimationFrame(frame);
    visibility.disconnect();
    observer.disconnect();
    canvas.removeEventListener('pointerdown', onPointerDown);
    canvas.removeEventListener('pointermove', onPointerMove);
    canvas.removeEventListener('pointerup', endDrag);
    canvas.removeEventListener('pointercancel', endDrag);
    canvas.removeEventListener('pointerleave', onPointerLeave);
    crown.geometry.dispose();
    brimGeometry.dispose();
    ribbon.geometry.dispose();
    strawMaterial.dispose();
    ribbonMaterial.dispose();
    straw?.dispose();
    ribbonTex?.dispose();
    renderer.dispose();
    canvas.remove();
    host.classList.remove('is-webgl');
  };
}

export function StrawHat({ className = '' }: { className?: string }) {
  const hostRef = useRef<HTMLDivElement | null>(null);

  useEffect(() => {
    const host = hostRef.current;
    if (!host) return;
    let disposed = false;
    let teardown: (() => void) | undefined;

    const boot = async () => {
      try {
        const THREE = await import('three');
        if (disposed) return;
        teardown = mount(THREE, host);
      } catch {
        host.dataset.fallback = 'true';
      }
    };
    void boot();

    return () => {
      disposed = true;
      teardown?.();
    };
  }, []);

  return (
    <div ref={hostRef} className={`dl-hat3d ${className}`.trim()} aria-hidden="true">
      <span className="dl-hat3d-glow" />
      <span className="dl-hat3d-shadow" />
      <svg className="dl-hat3d-fallback" viewBox="0 0 580 430" role="presentation" focusable="false">
        <defs>
          <linearGradient id="dl-hat-fallback-crown" x1="0.15" y1="0" x2="0.72" y2="1">
            <stop offset="0" stopColor="#ffe0b0" />
            <stop offset="0.35" stopColor="#e8c079" />
            <stop offset="1" stopColor="#b98c43" />
          </linearGradient>
          <linearGradient id="dl-hat-fallback-brim" x1="0.08" y1="0" x2="0.88" y2="1">
            <stop offset="0" stopColor="#f3d79f" />
            <stop offset="0.5" stopColor="#e0b96e" />
            <stop offset="1" stopColor="#b3873c" />
          </linearGradient>
        </defs>
        <ellipse cx="290" cy="318" rx="250" ry="57" fill="#8a6626" />
        <ellipse cx="290" cy="300" rx="250" ry="57" fill="url(#dl-hat-fallback-brim)" />
        <path
          d="M 168 300 C 163 224 208 172 290 172 C 372 172 417 224 412 300 C 352 324 228 324 168 300 Z"
          fill="url(#dl-hat-fallback-crown)"
        />
        <path
          d="M 168 272 C 228 292 352 292 412 272 L 412 300 C 352 324 228 324 168 300 Z"
          fill="#c62030"
        />
      </svg>
    </div>
  );
}
