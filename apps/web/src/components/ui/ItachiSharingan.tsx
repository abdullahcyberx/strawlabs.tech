import { useEffect, useRef } from 'react';
import './ItachiSharingan.css';

const clamp = (value: number, min: number, max: number) => Math.min(max, Math.max(min, value));

function buildBladePath(): string {
  const cx = 100;
  const cy = 100;
  const steps = 96;
  const startDeg = -90;
  const sweepDeg = 168;
  const radiusTip = 90;
  const radiusTail = 13;
  const maxWidth = 17;

  const outer: Array<[number, number]> = [];
  const inner: Array<[number, number]> = [];

  for (let i = 0; i <= steps; i += 1) {
    const t = i / steps;
    const angle = ((startDeg + sweepDeg * t) * Math.PI) / 180;
    const radius = radiusTip + (radiusTail - radiusTip) * Math.pow(t, 1.12) + Math.sin(Math.PI * t) * 4;
    const width = maxWidth * Math.pow(Math.sin(Math.PI * Math.pow(t, 0.82)), 1.25);
    outer.push([cx + (radius + width / 2) * Math.cos(angle), cy + (radius + width / 2) * Math.sin(angle)]);
    inner.push([cx + (radius - width / 2) * Math.cos(angle), cy + (radius - width / 2) * Math.sin(angle)]);
  }

  const fmt = (value: number) => value.toFixed(2);
  return [
    `M ${fmt(outer[0]![0])} ${fmt(outer[0]![1])}`,
    ...outer.slice(1).map(([x, y]) => `L ${fmt(x)} ${fmt(y)}`),
    ...inner.reverse().map(([x, y]) => `L ${fmt(x)} ${fmt(y)}`),
    'Z',
  ].join(' ');
}

const BLADE_PATH = buildBladePath();
const BLADE_ANGLES = [0, 120, 240];

const FIBERS = Array.from({ length: 84 }, (_, index) => {
  const angle = (index / 84) * Math.PI * 2;
  const inner = 24 + (index % 3) * 3;
  const outer = 84 + (index % 4) * 2;
  return {
    x1: 100 + inner * Math.cos(angle),
    y1: 100 + inner * Math.sin(angle),
    x2: 100 + outer * Math.cos(angle),
    y2: 100 + outer * Math.sin(angle),
    opacity: 0.1 + (index % 5) * 0.035,
  };
});

export function ItachiSharingan({ className = '' }: { className?: string }) {
  const hostRef = useRef<HTMLDivElement | null>(null);
  const stageRef = useRef<HTMLDivElement | null>(null);
  const irisRef = useRef<SVGGElement | null>(null);
  const spinRef = useRef<SVGGElement | null>(null);

  useEffect(() => {
    const host = hostRef.current;
    const stage = stageRef.current;
    const iris = irisRef.current;
    const spin = spinRef.current;
    if (!host || !stage || !iris || !spin) return;

    const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    const state = {
      angle: 0,
      speed: reduced ? 0 : 10,
      targetX: 0,
      targetY: 0,
      x: 0,
      y: 0,
      targetTiltX: 0,
      targetTiltY: 0,
      tiltX: 0,
      tiltY: 0,
      active: 0,
      targetActive: 0,
    };

    let frame = 0;
    let last = performance.now();
    let visible = true;

    const onPointerMove = (event: PointerEvent) => {
      const rect = host.getBoundingClientRect();
      if (rect.width === 0) return;
      const nx = clamp((event.clientX - (rect.left + rect.width / 2)) / (rect.width / 2), -1.6, 1.6);
      const ny = clamp((event.clientY - (rect.top + rect.height / 2)) / (rect.height / 2), -1.6, 1.6);
      state.targetX = nx * 11;
      state.targetY = ny * 9;
      state.targetTiltY = nx * 13;
      state.targetTiltX = -ny * 11;
    };

    const resetGaze = () => {
      state.targetX = 0;
      state.targetY = 0;
      state.targetTiltX = 0;
      state.targetTiltY = 0;
    };

    const onPointerDown = () => {
      state.targetActive = 1;
      host.classList.add('is-awake');
    };

    const onPointerUp = () => {
      state.targetActive = 0;
      host.classList.remove('is-awake');
    };

    window.addEventListener('pointermove', onPointerMove, { passive: true });
    window.addEventListener('pointerup', onPointerUp);
    window.addEventListener('pointercancel', onPointerUp);
    host.addEventListener('pointerdown', onPointerDown);
    host.addEventListener('pointerleave', resetGaze);

    const visibility = new IntersectionObserver((entries) => {
      visible = entries[0]?.isIntersecting ?? true;
    });
    visibility.observe(host);

    const loop = (now: number) => {
      frame = requestAnimationFrame(loop);
      const dt = Math.min(64, now - last) / 1000;
      last = now;
      if (!visible) return;

      state.active += (state.targetActive - state.active) * 0.12;

      const idleSpeed = reduced ? 0 : 10;
      const speedTarget = idleSpeed + state.active * 280;
      state.speed += (speedTarget - state.speed) * 0.085;
      state.angle = (state.angle + state.speed * dt) % 360;
      spin.style.transform = `rotate(${state.angle.toFixed(2)}deg)`;

      state.x += (state.targetX - state.x) * 0.1;
      state.y += (state.targetY - state.y) * 0.1;
      iris.style.transform = `translate(${state.x.toFixed(2)}px, ${state.y.toFixed(2)}px)`;

      state.tiltX += (state.targetTiltX - state.tiltX) * 0.08;
      state.tiltY += (state.targetTiltY - state.tiltY) * 0.08;
      const scale = 1 + state.active * 0.05;
      stage.style.transform =
        `perspective(900px) rotateX(${state.tiltX.toFixed(2)}deg) ` +
        `rotateY(${state.tiltY.toFixed(2)}deg) scale(${scale.toFixed(3)})`;
    };

    frame = requestAnimationFrame(loop);

    return () => {
      cancelAnimationFrame(frame);
      visibility.disconnect();
      window.removeEventListener('pointermove', onPointerMove);
      window.removeEventListener('pointerup', onPointerUp);
      window.removeEventListener('pointercancel', onPointerUp);
      host.removeEventListener('pointerdown', onPointerDown);
      host.removeEventListener('pointerleave', resetGaze);
    };
  }, []);

  return (
    <div ref={hostRef} className={`dl-sharingan-eye ${className}`.trim()} aria-hidden="true">
      <span className="dl-sharingan-eye-glow" />
      <div ref={stageRef} className="dl-sharingan-eye-stage">
        <div className="dl-sharingan-eye-disc">
          <svg className="dl-sharingan-eye-svg" viewBox="0 0 200 200" role="presentation" focusable="false">
            <defs>
              <radialGradient id="dl-iris" cx="0.44" cy="0.38" r="0.74">
                <stop offset="0" stopColor="#ff4d57" />
                <stop offset="0.24" stopColor="#e01b2d" />
                <stop offset="0.5" stopColor="#b81022" />
                <stop offset="0.76" stopColor="#7a0714" />
                <stop offset="0.93" stopColor="#3f030b" />
                <stop offset="1" stopColor="#1e0206" />
              </radialGradient>
              <radialGradient id="dl-pupil" cx="0.4" cy="0.35" r="0.75">
                <stop offset="0" stopColor="#2a0509" />
                <stop offset="0.6" stopColor="#120103" />
                <stop offset="1" stopColor="#050001" />
              </radialGradient>
              <linearGradient id="dl-lid" x1="0" y1="0" x2="0" y2="1">
                <stop offset="0" stopColor="#000000" stopOpacity="0.6" />
                <stop offset="0.3" stopColor="#000000" stopOpacity="0" />
                <stop offset="0.72" stopColor="#000000" stopOpacity="0" />
                <stop offset="1" stopColor="#000000" stopOpacity="0.5" />
              </linearGradient>
              <radialGradient id="dl-limbus" cx="0.5" cy="0.5" r="0.5">
                <stop offset="0.82" stopColor="#000000" stopOpacity="0" />
                <stop offset="0.96" stopColor="#000000" stopOpacity="0.55" />
                <stop offset="1" stopColor="#000000" stopOpacity="0.8" />
              </radialGradient>
            </defs>

            <g ref={irisRef}>
              <circle cx="100" cy="100" r="132" fill="url(#dl-iris)" />
              <g ref={spinRef} className="dl-sharingan-eye-spin">
                {FIBERS.map((fiber, index) => (
                  <line
                    key={index}
                    x1={fiber.x1}
                    y1={fiber.y1}
                    x2={fiber.x2}
                    y2={fiber.y2}
                    stroke="#3d0209"
                    strokeOpacity={fiber.opacity}
                    strokeWidth="0.9"
                  />
                ))}
                <g fill="#0d0104">
                  {BLADE_ANGLES.map((angle) => (
                    <path key={angle} d={BLADE_PATH} transform={`rotate(${angle} 100 100)`} />
                  ))}
                </g>
              </g>
              <circle cx="100" cy="100" r="13.5" fill="url(#dl-pupil)" />
              <ellipse cx="95" cy="94" rx="4.6" ry="3" fill="#ffffff" opacity="0.28" transform="rotate(-24 95 94)" />
            </g>

            <circle cx="100" cy="100" r="99" fill="url(#dl-limbus)" />
            <rect x="0" y="0" width="200" height="200" fill="url(#dl-lid)" />
            <circle cx="100" cy="100" r="97" fill="none" stroke="#ff6b6b" strokeOpacity="0.14" strokeWidth="1.4" />
          </svg>
        </div>
        <span className="dl-sharingan-eye-lid" />
        <span className="dl-sharingan-eye-ring" />
        <span className="dl-sharingan-eye-shine" />
      </div>
    </div>
  );
}
