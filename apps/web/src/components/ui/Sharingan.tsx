import { useEffect, useRef } from 'react';
import './Sharingan.css';

const clamp = (value: number, min: number, max: number) => Math.min(max, Math.max(min, value));

function buildTomoe() {
  const cx = 100;
  const cy = 100;
  const steps = 64;
  const startDeg = -90;
  const sweepDeg = 110;
  const rHead = 61;
  const rTail = 16;
  const headR = 11.5;

  const outer: Array<[number, number]> = [];
  const inner: Array<[number, number]> = [];

  for (let i = 0; i <= steps; i += 1) {
    const t = i / steps;
    const angle = ((startDeg + sweepDeg * t) * Math.PI) / 180;
    const radius = rHead + (rTail - rHead) * Math.pow(t, 1.05);
    const half = headR * Math.pow(1 - t, 1.85);
    const cos = Math.cos(angle);
    const sin = Math.sin(angle);
    outer.push([cx + (radius + half) * cos, cy + (radius + half) * sin]);
    inner.push([cx + (radius - half) * cos, cy + (radius - half) * sin]);
  }

  const fmt = (value: number) => value.toFixed(2);
  const headAngle = (startDeg * Math.PI) / 180;

  return {
    path: [
      `M ${fmt(outer[0]![0])} ${fmt(outer[0]![1])}`,
      ...outer.slice(1).map(([x, y]) => `L ${fmt(x)} ${fmt(y)}`),
      ...inner.reverse().map(([x, y]) => `L ${fmt(x)} ${fmt(y)}`),
      'Z',
    ].join(' '),
    headX: cx + rHead * Math.cos(headAngle),
    headY: cy + rHead * Math.sin(headAngle),
    headR,
  };
}

const TOMOE = buildTomoe();
const TOMOE_ANGLES = [0, 120, 240];

const FIBERS = Array.from({ length: 96 }, (_, index) => {
  const angle = (index / 96) * Math.PI * 2;
  const inner = 22 + (index % 4) * 2.5;
  const outer = 86 + (index % 3) * 3;
  return {
    x1: 100 + inner * Math.cos(angle),
    y1: 100 + inner * Math.sin(angle),
    x2: 100 + outer * Math.cos(angle),
    y2: 100 + outer * Math.sin(angle),
    opacity: 0.05 + (index % 4) * 0.028,
  };
});

export function Sharingan({ className = '' }: { className?: string }) {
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
      speed: reduced ? 0 : 12,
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
      state.targetX = nx * 8;
      state.targetY = ny * 6.5;
      state.targetTiltY = nx * 11;
      state.targetTiltX = -ny * 9;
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

      const idleSpeed = reduced ? 0 : 12;
      const speedTarget = idleSpeed + state.active * 300;
      state.speed += (speedTarget - state.speed) * 0.085;
      state.angle = (state.angle + state.speed * dt) % 360;
      spin.style.transform = `rotate(${state.angle.toFixed(2)}deg)`;

      state.x += (state.targetX - state.x) * 0.09;
      state.y += (state.targetY - state.y) * 0.09;
      iris.style.transform = `translate(${state.x.toFixed(2)}px, ${state.y.toFixed(2)}px)`;

      state.tiltX += (state.targetTiltX - state.tiltX) * 0.07;
      state.tiltY += (state.targetTiltY - state.tiltY) * 0.07;
      const scale = 1 + state.active * 0.045;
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
    <div ref={hostRef} className={`dl-sharingan ${className}`.trim()} aria-hidden="true">
      <span className="dl-sharingan-glow" />
      <div ref={stageRef} className="dl-sharingan-stage">
        <div className="dl-sharingan-disc">
          <svg className="dl-sharingan-svg" viewBox="0 0 200 200" role="presentation" focusable="false">
            <defs>
              <radialGradient id="dl-sharingan-iris" cx="0.42" cy="0.36" r="0.78">
                <stop offset="0" stopColor="#ff4a54" />
                <stop offset="0.24" stopColor="#e01b2d" />
                <stop offset="0.5" stopColor="#b81022" />
                <stop offset="0.76" stopColor="#7a0714" />
                <stop offset="0.93" stopColor="#3f030b" />
                <stop offset="1" stopColor="#1e0206" />
              </radialGradient>
              <radialGradient id="dl-sharingan-pupil" cx="0.4" cy="0.35" r="0.75">
                <stop offset="0" stopColor="#2a0509" />
                <stop offset="0.6" stopColor="#120103" />
                <stop offset="1" stopColor="#050001" />
              </radialGradient>
              <radialGradient id="dl-sharingan-rim" cx="0.5" cy="0.5" r="0.5">
                <stop offset="0.8" stopColor="#000000" stopOpacity="0" />
                <stop offset="0.96" stopColor="#000000" stopOpacity="0.5" />
                <stop offset="1" stopColor="#000000" stopOpacity="0.78" />
              </radialGradient>
            </defs>

            <g ref={irisRef}>
              <circle cx="100" cy="100" r="134" fill="url(#dl-sharingan-iris)" />

              <g ref={spinRef} className="dl-sharingan-spin">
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

                <g fill="#12030a">
                  {TOMOE_ANGLES.map((angle) => (
                    <g key={angle} transform={`rotate(${angle} 100 100)`}>
                      <path d={TOMOE.path} />
                      <circle cx={TOMOE.headX} cy={TOMOE.headY} r={TOMOE.headR} />
                    </g>
                  ))}
                </g>
              </g>

              <circle cx="100" cy="100" r="11" fill="url(#dl-sharingan-pupil)" />
            </g>

            <circle cx="100" cy="100" r="99" fill="url(#dl-sharingan-rim)" />
            <circle cx="100" cy="100" r="97.5" fill="none" stroke="#ff6b6b" strokeOpacity="0.12" strokeWidth="1.2" />
          </svg>
        </div>
        <span className="dl-sharingan-shine" />
      </div>
    </div>
  );
}
