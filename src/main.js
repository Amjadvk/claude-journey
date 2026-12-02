// Claude — Blue Hour Meadow
// A calm live wallpaper: Claude's mascot sitting on a mossy rock above a moonlit
// valley while wind rolls through the grass.
import * as THREE from 'three';
import { RoundedBoxGeometry } from 'three/addons/geometries/RoundedBoxGeometry.js';

// ---------------------------------------------------------------- settings
const params = new URLSearchParams(location.search);
const QUALITY = params.get('q') || 'high'; // low | med | high
const FPS = Number(params.get('fps')) || 30;
const DEBUG = params.has('debug');
const BENCH = params.get('bench');
const Q0 = {
  low: { blades: 60000, dpr: 0.75 },
  med: { blades: 110000, dpr: 1.0 },
  high: { blades: 160000, dpr: 1.25 },
}[QUALITY] || { blades: 110000, dpr: 1.0 };
const Q = { ...Q0, ...(params.get('dpr') ? { dpr: +params.get('dpr') } : {}), ...(params.get('blades') ? { blades: +params.get('blades') } : {}) };

// ---------------------------------------------------------------- palette
const PAL = {
  skyTop: new THREE.Color('#0d1f3d'),
  skyMid: new THREE.Color('#29507a'),
  skyHorizon: new THREE.Color('#86aebf'),
  horizonGlow: new THREE.Color('#d8a6a0'),
  fog: new THREE.Color('#5d8597'),
  moon: new THREE.Color('#f2f6ff'),
  ground: new THREE.Color('#081a1e'),
  grassTipA: new THREE.Color('#2a5f5c'),
  grassTipB: new THREE.Color('#4d7a66'),
  gust: new THREE.Color('#9fd6cf'),
  lantern: new THREE.Color('#ffb36b'),
  clawd: new THREE.Color('#D97757'),
};
const MOON_DIR = new THREE.Vector3(0.36, 0.2, -1).normalize();
const GLOW_DIR = new THREE.Vector3(-1, 0, -0.55).normalize();
const WIND_DIR = new THREE.Vector2(1, 0.3).normalize();
const WATER_Y = -1.15;
const FOG_DENSITY = 0.022;

// ---------------------------------------------------------------- noise (JS)
function hash2(x, y) {
  const h = Math.sin(x * 127.1 + y * 311.7) * 43758.5453;
  return h - Math.floor(h);
}
function vnoise(x, y) {
  const ix = Math.floor(x), iy = Math.floor(y);
  const fx = x - ix, fy = y - iy;
  const ux = fx * fx * (3 - 2 * fx), uy = fy * fy * (3 - 2 * fy);
  const a = hash2(ix, iy), b = hash2(ix + 1, iy), c = hash2(ix, iy + 1), d = hash2(ix + 1, iy + 1);
  return a + (b - a) * ux + (c - a) * uy + (a - b - c + d) * ux * uy;
}
function fbm(x, y, oct = 4) {
  let s = 0, a = 0.5, f = 1;
  for (let i = 0; i < oct; i++) { s += a * vnoise(x * f, y * f); f *= 2.03; a *= 0.5; }
  return s;
}
const smooth = (e0, e1, x) => { const t = Math.min(1, Math.max(0, (x - e0) / (e1 - e0))); return t * t * (3 - 2 * t); };

// Mascot's knoll
const KNOLL = new THREE.Vector2(-1.75, 4.3);

function terrainHeight(x, z) {
  let h = 0.45 * fbm(x * 0.07 + 10, z * 0.07 + 3) + 0.12 * vnoise(x * 0.35, z * 0.35);
  const dx = x - KNOLL.x, dz = z - KNOLL.y;
  h += 0.75 * Math.exp(-(dx * dx + dz * dz) / (2 * 2.4 * 2.4));
  h -= 1.95 * smooth(-3, -15, z); // slope down into the valley
  h += (0.6 + 1.6 * fbm(x * 0.05, 7.0)) * smooth(-32, -60, z); // far shore rises
  return h;
}

// ---------------------------------------------------------------- GLSL shared
const GLSL_NOISE = /* glsl */ `
float hash21(vec2 p){ return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
float hash31(vec3 p){ return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453); }
float vnoise(vec2 p){
  vec2 i = floor(p), f = fract(p);
  vec2 u = f*f*(3.0-2.0*f);
  float a = hash21(i), b = hash21(i+vec2(1,0)), c = hash21(i+vec2(0,1)), d = hash21(i+vec2(1,1));
  return a + (b-a)*u.x + (c-a)*u.y + (a-b-c+d)*u.x*u.y;
}
float fbm(vec2 p){
  float s = 0.0, a = 0.5;
  for(int i=0;i<5;i++){ s += a*vnoise(p); p = p*2.03 + 17.1; a *= 0.5; }
  return s;
}
`;

const GLSL_FOG = /* glsl */ `
uniform vec3 uFogColor;
uniform float uFogDensity;
vec3 applyFog(vec3 col, float depth){
  float f = 1.0 - exp(-uFogDensity*uFogDensity*depth*depth);
  return mix(col, uFogColor, clamp(f, 0.0, 1.0));
}
`;

const GLSL_SKY = /* glsl */ `
uniform vec3 uSkyTop, uSkyMid, uSkyHorizon, uHorizonGlow, uMoonColor;
uniform vec3 uMoonDir, uGlowDir;
uniform float uTime;
uniform vec3 uShootA, uShootB;
uniform float uShootT;

vec3 skyColor(vec3 d, float starAmt){
  float y = d.y;
  vec3 col = mix(uSkyHorizon, uSkyMid, smoothstep(-0.02, 0.28, y));
  col = mix(col, uSkyTop, smoothstep(0.22, 0.85, y));
  // warm afterglow low on the horizon, opposite the moon
  vec3 dh = normalize(vec3(d.x, 0.0, d.z));
  float g = pow(max(dot(dh, uGlowDir), 0.0), 3.0) * exp(-max(y, 0.0) * 7.0);
  col += uHorizonGlow * g * 0.55;

  // clouds — soft, slow, moonlit wisps
  if (y > 0.0) {
    vec2 cuv = d.xz / (y + 0.12);
    float c = fbm(cuv * 0.9 + vec2(uTime * 0.006, uTime * 0.002));
    float c2 = fbm(cuv * 2.3 - vec2(uTime * 0.01, 0.0));
    float cov = smoothstep(0.52, 0.85, c * 0.75 + c2 * 0.35) * smoothstep(0.02, 0.18, y) * (1.0 - smoothstep(0.45, 0.8, y));
    float lit = pow(max(dot(d, uMoonDir), 0.0), 6.0);
    vec3 cloudCol = mix(uSkyMid * 1.15, uMoonColor * 0.75, lit * 0.8);
    col = mix(col, cloudCol, cov * 0.45);
    starAmt *= 1.0 - cov;
  }

  // stars
  if (starAmt > 0.0 && y > 0.0) {
    vec3 p = d * 260.0;
    vec3 cell = floor(p);
    float h = hash31(cell);
    if (h > 0.972) {
      vec3 sp = cell + 0.5 + (vec3(hash31(cell+1.3), hash31(cell+2.7), hash31(cell+4.1)) - 0.5) * 0.6;
      float dist = length(p - sp);
      float tw = 0.65 + 0.35 * sin(uTime * (1.0 + h * 3.0) + h * 80.0);
      float s = smoothstep(0.32, 0.0, dist) * tw * (h - 0.972) / 0.028;
      col += vec3(0.85, 0.92, 1.0) * s * starAmt * smoothstep(0.05, 0.45, y) * 1.4;
    }
  }

  // moon + halo
  float md = dot(d, uMoonDir);
  col += uMoonColor * (pow(max(md, 0.0), 900.0) * 0.5 + pow(max(md, 0.0), 60.0) * 0.12 + pow(max(md, 0.0), 8.0) * 0.05);
  float disc = smoothstep(0.99962, 0.99972, md);
  vec3 tang = normalize(cross(uMoonDir, vec3(0,1,0)));
  vec2 mp = vec2(dot(d, tang), dot(d, cross(tang, uMoonDir))) * 90.0;
  float crater = fbm(mp * 1.7 + 3.0);
  col = mix(col, uMoonColor * (0.86 + 0.14 * crater), disc);

  // shooting star
  if (uShootT > 0.0 && uShootT < 1.0) {
    vec3 head = normalize(mix(uShootA, uShootB, uShootT));
    vec3 tail = normalize(mix(uShootA, uShootB, max(uShootT - 0.22, 0.0)));
    vec3 ab = head - tail;
    float k = clamp(dot(d - tail, ab) / dot(ab, ab), 0.0, 1.0);
    float dist = length(d - (tail + ab * k));
    float fade = sin(uShootT * 3.14159);
    col += vec3(0.85, 0.95, 1.0) * smoothstep(0.0016, 0.0, dist) * k * k * fade * 1.6 * starAmt;
  }
  return col;
}
`;

// ---------------------------------------------------------------- renderer
const canvas = document.getElementById('scene');
const renderer = new THREE.WebGLRenderer({ canvas, antialias: true, powerPreference: 'high-performance' });
renderer.setClearColor(PAL.fog);
renderer.outputColorSpace = THREE.SRGBColorSpace;

const scene = new THREE.Scene();
const skyOnly = new THREE.Scene();
const camera = new THREE.PerspectiveCamera(38, 1, 0.1, 1200);
const CAM_BASE = new THREE.Vector3(0.4, 2.25, 9.6);
const CAM_TARGET = new THREE.Vector3(-0.5, 0.75, -8);
camera.position.copy(CAM_BASE);
camera.lookAt(CAM_TARGET);

const shared = {
  uTime: { value: 0 },
  uFogColor: { value: PAL.fog },
  uFogDensity: { value: FOG_DENSITY },
  uSkyTop: { value: PAL.skyTop },
  uSkyMid: { value: PAL.skyMid },
  uSkyHorizon: { value: PAL.skyHorizon },
  uHorizonGlow: { value: PAL.horizonGlow },
  uMoonColor: { value: PAL.moon },
  uMoonDir: { value: MOON_DIR },
  uGlowDir: { value: GLOW_DIR },
  uShootA: { value: new THREE.Vector3(0, 0.6, -1).normalize() },
  uShootB: { value: new THREE.Vector3(0.3, 0.45, -1).normalize() },
  uShootT: { value: -1 },
  uLanternPos: { value: new THREE.Vector3() },
  uLanternColor: { value: PAL.lantern },
  uLanternI: { value: 1 },
};

// ---------------------------------------------------------------- sky
{
  const geo = new THREE.SphereGeometry(800, 48, 24);
  const mat = new THREE.ShaderMaterial({
    uniforms: shared,
    side: THREE.BackSide,
    depthWrite: false,
    vertexShader: /* glsl */ `
      varying vec3 vDir;
      void main(){
        vDir = normalize(position);
        vec4 p = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
        gl_Position = p.xyww;
      }`,
    fragmentShader: GLSL_NOISE + GLSL_SKY + /* glsl */ `
      varying vec3 vDir;
      void main(){
        vec3 col = skyColor(normalize(vDir), 1.0);
        gl_FragColor = vec4(col, 1.0);
        #include <colorspace_fragment>
      }`,
  });
  const sky = new THREE.Mesh(geo, mat);
  sky.renderOrder = -10;
  sky.frustumCulled = false;
  scene.add(sky);
  sky.onBeforeRender = () => sky.position.copy(camera.position);
}

// ---------------------------------------------------------------- mountains
function makeRidge(z, baseY, amp, freq, seed, colTop, colBottom, mistAmt) {
  const N = 260, X0 = -420, X1 = 420;
  const pos = [], ys = [], idx = [];
  for (let i = 0; i <= N; i++) {
    const x = X0 + (X1 - X0) * (i / N);
    const n = fbm(x * freq + seed, seed * 1.7, 5);
    const peak = Math.pow(Math.max(n - 0.18, 0) / 0.62, 1.9) * amp;
    const top = baseY + peak;
    pos.push(x, baseY - 30, z, x, top, z);
    ys.push(0, 1);
    if (i < N) { const a = i * 2; idx.push(a, a + 1, a + 2, a + 1, a + 3, a + 2); }
  }
  const geo = new THREE.BufferGeometry();
  geo.setAttribute('position', new THREE.Float32BufferAttribute(pos, 3));
  geo.setIndex(idx);
  const mat = new THREE.ShaderMaterial({
    uniforms: {
      uTop: { value: new THREE.Color(colTop) },
      uBottom: { value: new THREE.Color(colBottom) },
      uMist: { value: PAL.skyHorizon },
      uBase: { value: baseY },
      uMistAmt: { value: mistAmt },
      uTime: shared.uTime,
    },
    side: THREE.DoubleSide,
    depthWrite: true,
    vertexShader: /* glsl */ `
      varying vec3 vW;
      void main(){ vW = (modelMatrix*vec4(position,1.0)).xyz; gl_Position = projectionMatrix*viewMatrix*vec4(vW,1.0); }`,
    fragmentShader: GLSL_NOISE + /* glsl */ `
      uniform vec3 uTop, uBottom, uMist; uniform float uBase, uMistAmt, uTime;
      varying vec3 vW;
      void main(){
        float h = vW.y - uBase;
        vec3 col = mix(uBottom, uTop, smoothstep(-2.0, 30.0, h));
        float m = 1.0 - smoothstep(-4.0, 9.0 + 3.0*sin(vW.x*0.02 + uTime*0.05), h + fbm(vec2(vW.x*0.03 + uTime*0.01, 0.0))*6.0);
        col = mix(col, uMist, m * uMistAmt);
        gl_FragColor = vec4(col, 1.0);
        #include <colorspace_fragment>
      }`,
  });
  const mesh = new THREE.Mesh(geo, mat);
  mesh.frustumCulled = false;
  scene.add(mesh);
}
makeRidge(-420, -4, 95, 0.0045, 3.3, '#6f95ad', '#86a9ba', 0.85);
makeRidge(-290, -5, 62, 0.0065, 9.1, '#4d7892', '#739cb0', 0.8);
makeRidge(-190, -6, 36, 0.010, 21.7, '#30566f', '#5b8499', 0.75);
makeRidge(-120, -6, 16, 0.017, 41.2, '#1c3a4f', '#47718a', 0.7);

// ---------------------------------------------------------------- terrain
{
  const W = 220, D = 130, SX = 260, SZ = 170;
  const geo = new THREE.PlaneGeometry(W, D, SX, SZ);
  geo.rotateX(-Math.PI / 2);
  geo.translate(0, 0, -D / 2 + 14);
  const p = geo.attributes.position;
  for (let i = 0; i < p.count; i++) p.setY(i, terrainHeight(p.getX(i), p.getZ(i)));
  geo.computeVertexNormals();
  const mat = new THREE.ShaderMaterial({
    uniforms: { ...shared, uGround: { value: PAL.ground }, uTip: { value: PAL.grassTipA } },
    vertexShader: /* glsl */ `
      varying vec3 vW; varying vec3 vN; varying float vDepth;
      void main(){
        vW = (modelMatrix*vec4(position,1.0)).xyz; vN = normal;
        vec4 mv = viewMatrix*vec4(vW,1.0); vDepth = -mv.z;
        gl_Position = projectionMatrix*mv;
      }`,
    fragmentShader: GLSL_NOISE + GLSL_FOG + /* glsl */ `
      uniform vec3 uGround, uTip, uMoonDir, uMoonColor, uLanternPos, uLanternColor; uniform float uLanternI, uTime;
      varying vec3 vW; varying vec3 vN; varying float vDepth;
      void main(){
        float n = fbm(vW.xz*0.25);
        // past the blades the ground fakes grass: blend toward a mid-blade tone
        float far = smoothstep(-9.0, -16.0, vW.z);
        vec3 col = mix(uGround, mix(uGround, uTip, 0.42), far) * (0.8 + 0.4*n);
        // shore: darker, wet
        col = mix(col*0.55, col, smoothstep(${WATER_Y.toFixed(2)}, ${WATER_Y.toFixed(2)} + 0.35, vW.y));
        float diff = max(dot(normalize(vN), uMoonDir), 0.0);
        col *= 0.75 + 0.45*diff;
        float ld = length(vW - uLanternPos);
        col += uLanternColor * uLanternI * 0.5 / (1.0 + ld*ld*3.0);
        col = applyFog(col, vDepth);
        gl_FragColor = vec4(col, 1.0);
        #include <colorspace_fragment>
      }`,
  });
  scene.add(new THREE.Mesh(geo, mat));
}

// ---------------------------------------------------------------- water
{
  const geo = new THREE.PlaneGeometry(260, 60, 1, 1);
  geo.rotateX(-Math.PI / 2);
  geo.translate(0, WATER_Y, -36);
  const mat = new THREE.ShaderMaterial({
    uniforms: shared,
    vertexShader: /* glsl */ `
      varying vec3 vW; varying float vDepth;
      void main(){
        vW = (modelMatrix*vec4(position,1.0)).xyz;
        vec4 mv = viewMatrix*vec4(vW,1.0); vDepth = -mv.z;
        gl_Position = projectionMatrix*mv;
      }`,
    fragmentShader: GLSL_NOISE + GLSL_FOG + GLSL_SKY + /* glsl */ `
      varying vec3 vW; varying float vDepth;
      void main(){
        vec2 q = vW.xz;
        float t = uTime;
        vec2 e = vec2(0.15, 0.0);
        float h0 = fbm(q*vec2(0.35, 1.4) + vec2(t*0.08, t*0.03));
        float hx = fbm((q+e.xy)*vec2(0.35, 1.4) + vec2(t*0.08, t*0.03));
        float hz = fbm((q+e.yx)*vec2(0.35, 1.4) + vec2(t*0.08, t*0.03));
        vec3 n = normalize(vec3((h0-hx)*0.9, 1.0, (h0-hz)*0.35));
        vec3 v = normalize(vW - cameraPosition);
        vec3 r = reflect(v, n);
        r.y = abs(r.y);
        vec3 refl = skyColor(normalize(r), 0.35);
        float fres = 0.25 + 0.75*pow(1.0 - max(dot(-v, n), 0.0), 4.0);
        vec3 deep = uSkyTop * 0.6;
        vec3 col = mix(deep, refl, fres);
        col = applyFog(col, vDepth);
        gl_FragColor = vec4(col, 1.0);
        #include <colorspace_fragment>
      }`,
  });
  scene.add(new THREE.Mesh(geo, mat));
}

// ---------------------------------------------------------------- mascot
// A chunky, blocky Claude-style critter: coral body, two tall dark eyes,
// stubby side arms and four little legs. Tweak CLAWD_COLOR / scale here.
const CLAWD_COLOR = PAL.clawd;
function createMascot() {
  const group = new THREE.Group();
  const body = new THREE.Group();
  group.add(body);
  const mat = new THREE.MeshStandardMaterial({ color: CLAWD_COLOR, roughness: 0.78, metalness: 0.0, emissive: CLAWD_COLOR, emissiveIntensity: 0.22 });
  const dark = new THREE.MeshStandardMaterial({ color: '#1b1411', roughness: 0.45 });

  const W = 1.0, H = 0.66, D = 0.6;
  const torso = new THREE.Mesh(new RoundedBoxGeometry(W, H, D, 3, 0.05), mat);
  torso.position.y = H / 2;
  body.add(torso);

  const eyes = [];
  for (const sx of [-1, 1]) {
    const eye = new THREE.Mesh(new RoundedBoxGeometry(0.085, 0.17, 0.04, 2, 0.015), dark);
    eye.position.set(sx * 0.2, H * 0.58, D / 2 + 0.005);
    body.add(eye);
    eyes.push(eye);
  }
  const arms = [];
  for (const sx of [-1, 1]) {
    const arm = new THREE.Mesh(new RoundedBoxGeometry(0.17, 0.2, 0.26, 2, 0.035), mat);
    arm.position.set(sx * (W / 2 + 0.07), H * 0.42, 0.02);
    body.add(arm);
    arms.push(arm);
  }
  const legs = [];
  const legGeo = new RoundedBoxGeometry(0.12, 0.26, 0.13, 2, 0.03);
  legGeo.translate(0, -0.13, 0); // pivot at hip
  for (const lx of [-0.37, -0.13, 0.13, 0.37]) {
    const pivot = new THREE.Group();
    pivot.position.set(lx, 0.03, 0.12);
    const leg = new THREE.Mesh(legGeo, mat);
    pivot.add(leg);
    body.add(pivot);
    legs.push(pivot);
  }
  group.traverse((o) => { if (o.isMesh) { o.castShadow = false; } });
  return { group, body, eyes, arms, legs, torso };
}

// Rock + mascot + lantern on the knoll
const knollY = terrainHeight(KNOLL.x, KNOLL.y);
const ROCK_TOP = knollY + 0.42;
const mascotYaw = 0.5; // facing a little toward the moon / lake
{
  const geo = new THREE.CylinderGeometry(0.62, 0.8, 0.9, 11, 3);
  const p = geo.attributes.position;
  for (let i = 0; i < p.count; i++) {
    const x = p.getX(i), y = p.getY(i), z = p.getZ(i);
    const a = Math.atan2(z, x);
    const r = 1 + 0.12 * Math.sin(a * 3 + 1.3) + 0.07 * Math.sin(a * 7 + y * 4) ;
    p.setXYZ(i, x * r, y + (y > 0.4 ? 0.04 * Math.sin(a * 5) : 0), z * r * 0.85);
  }
  geo.computeVertexNormals();
  const rockMat = new THREE.MeshStandardMaterial({ color: '#3b4a52', roughness: 0.95, flatShading: true });
  rockMat.onBeforeCompile = (s) => {
    s.vertexShader = s.vertexShader.replace('#include <common>', '#include <common>\nvarying vec3 vRockP;').replace('#include <begin_vertex>', '#include <begin_vertex>\nvRockP = position;');
    s.fragmentShader = s.fragmentShader.replace('#include <common>', '#include <common>\nvarying vec3 vRockP;').replace(
      '#include <color_fragment>',
      `#include <color_fragment>
       float moss = smoothstep(0.15, 0.45, vRockP.y + 0.08*sin(vRockP.x*9.0)*sin(vRockP.z*7.0));
       diffuseColor.rgb = mix(diffuseColor.rgb, vec3(0.12, 0.26, 0.22), moss*0.8);`);
  };
  const rock = new THREE.Mesh(geo, rockMat);
  rock.position.set(KNOLL.x, ROCK_TOP - 0.45, KNOLL.y);
  rock.rotation.y = 0.4;
  scene.add(rock);
}

const mascot = createMascot();
const MASCOT_SCALE = 0.6;
mascot.group.scale.setScalar(MASCOT_SCALE);
const fwd = new THREE.Vector3(Math.sin(mascotYaw), 0, Math.cos(mascotYaw));
mascot.group.position.set(KNOLL.x, ROCK_TOP, KNOLL.y).addScaledVector(fwd, 0.36);
mascot.group.rotation.y = mascotYaw;
scene.add(mascot.group);

// lantern beside the mascot
const lantern = new THREE.Group();
{
  const frame = new THREE.MeshStandardMaterial({ color: '#2a2622', roughness: 0.6, metalness: 0.4 });
  const glass = new THREE.MeshBasicMaterial({ color: '#ffcf96' });
  const base = new THREE.Mesh(new THREE.BoxGeometry(0.16, 0.03, 0.16), frame); base.position.y = 0.015;
  const cap = new THREE.Mesh(new THREE.ConeGeometry(0.12, 0.08, 4), frame); cap.position.y = 0.25; cap.rotation.y = Math.PI / 4;
  const core = new THREE.Mesh(new THREE.BoxGeometry(0.11, 0.18, 0.11), glass); core.position.y = 0.12;
  const ring = new THREE.Mesh(new THREE.TorusGeometry(0.035, 0.008, 6, 12), frame); ring.position.y = 0.31;
  lantern.add(base, cap, core, ring);
  const right = new THREE.Vector3(Math.cos(mascotYaw), 0, -Math.sin(mascotYaw));
  lantern.position.set(KNOLL.x, ROCK_TOP, KNOLL.y).addScaledVector(right, 0.5).addScaledVector(fwd, -0.05);
  scene.add(lantern);
}
const lanternLight = new THREE.PointLight(PAL.lantern, 2.2, 6, 1.6);
lanternLight.position.copy(lantern.position).add(new THREE.Vector3(0, 0.15, 0));
scene.add(lanternLight);
shared.uLanternPos.value.copy(lanternLight.position);

// scene lighting for standard materials (mascot, rock)
scene.add(new THREE.HemisphereLight('#9cc3dc', '#1a2f33', 1.35));
const moonLight = new THREE.DirectionalLight('#cfe0ff', 1.3);
moonLight.position.copy(MOON_DIR).multiplyScalar(50);
scene.add(moonLight);
const rimLight = new THREE.DirectionalLight('#8fd0ff', 0.9);
rimLight.position.set(-4, 3, -6);
scene.add(rimLight);
const fillLight = new THREE.DirectionalLight('#ffe2d0', 1.1);
fillLight.position.set(2, 3, 8);
scene.add(fillLight);
scene.fog = new THREE.FogExp2(PAL.fog, FOG_DENSITY);

// ---------------------------------------------------------------- grass
{
  const SEG = 5;
  const bp = [], bi = [];
  for (let i = 0; i < SEG; i++) {
    const y = i / SEG;
    const w = 0.5 * (1 - Math.pow(y, 1.35));
    bp.push(-w, y, 0, w, y, 0);
  }
  bp.push(0, 1, 0);
  for (let i = 0; i < SEG - 1; i++) {
    const a = i * 2;
    bi.push(a, a + 1, a + 2, a + 1, a + 3, a + 2);
  }
  const lastRow = (SEG - 1) * 2;
  bi.push(lastRow, lastRow + 1, SEG * 2);

  const geo = new THREE.InstancedBufferGeometry();
  geo.setAttribute('position', new THREE.Float32BufferAttribute(bp, 3));
  geo.setIndex(bi);

  const N = Q.blades;
  const offsets = new Float32Array(N * 3);
  const prm = new Float32Array(N * 4);
  const mascotXZ = new THREE.Vector2(mascot.group.position.x, mascot.group.position.z);
  let n = 0, guard = 0;
  while (n < N && guard++ < N * 6) {
    const u = Math.random();
    const z = 8.4 - 22.5 * Math.pow(u, 0.82);
    const halfW = 3.5 + (9.2 - z) * 0.48;
    const x = (Math.random() * 2 - 1) * halfW;
    const h = terrainHeight(x, z);
    if (h < WATER_Y + 0.25) continue;
    const dk = Math.hypot(x - KNOLL.x, z - KNOLL.y);
    if (dk < 0.72) continue; // under the rock
    const patch = fbm(x * 0.18 + 4, z * 0.18, 3);
    const thin = vnoise(x * 0.6, z * 0.6);
    if (thin < 0.18 && Math.random() < 0.6) continue; // little clearings
    offsets[n * 3] = x; offsets[n * 3 + 1] = h - 0.02; offsets[n * 3 + 2] = z;
    const tall = (0.2 + 0.5 * patch * patch + Math.random() * 0.14) * (z > 5 ? 0.75 : 1);
    prm[n * 4] = tall * (dk < 2.2 ? 0.75 : 1);
    prm[n * 4 + 1] = 0.028 + Math.random() * 0.03;
    prm[n * 4 + 2] = Math.random() * Math.PI * 2;
    prm[n * 4 + 3] = Math.random();
    n++;
  }
  geo.setAttribute('aOffset', new THREE.InstancedBufferAttribute(offsets, 3));
  geo.setAttribute('aParams', new THREE.InstancedBufferAttribute(prm, 4));
  geo.instanceCount = n;

  const mat = new THREE.ShaderMaterial({
    side: THREE.DoubleSide,
    uniforms: {
      ...shared,
      uWindDir: { value: WIND_DIR },
      uMascot: { value: mascotXZ },
      uGround: { value: PAL.ground },
      uTipA: { value: PAL.grassTipA },
      uTipB: { value: PAL.grassTipB },
      uGust: { value: PAL.gust },
    },
    vertexShader: GLSL_NOISE + /* glsl */ `
      attribute vec3 aOffset; attribute vec4 aParams;
      uniform float uTime; uniform vec2 uWindDir; uniform vec2 uMascot;
      varying float vH; varying float vRand; varying float vGust; varying vec3 vW; varying float vDepth; varying float vSide;
      void main(){
        float h = position.y;
        float height = aParams.x, width = aParams.y, ang = aParams.z, rnd = aParams.w;
        vec3 p = vec3(position.x * width, h * height, 0.0);
        float c = cos(ang), s = sin(ang);
        p.xz = vec2(c*p.x - s*p.z, s*p.x + c*p.z);
        vec2 wp = aOffset.xz;
        float t = uTime;
        // large slow pressure field + rolling gust fronts
        float large = vnoise(wp*0.09 - uWindDir*t*0.32);
        float front = sin(dot(wp, uWindDir)*0.32 - t*0.95 + large*2.5);
        float gust = smoothstep(0.25, 1.0, front) * (0.45 + 0.55*vnoise(wp*0.12 + vec2(t*0.07, 0.0)));
        float flutter = sin(t*2.1 + rnd*40.0 + wp.x*0.8)*0.05 + sin(t*3.6 + rnd*13.0 + wp.y)*0.025;
        float bend = 0.10 + large*0.22 + gust*0.5 + flutter;
        vec2 lean = vec2(cos(ang*1.7), sin(ang*1.7)) * (rnd - 0.5) * 0.35;
        vec2 off = (uWindDir + lean) * bend;
        // grass parts around the mascot
        vec2 away = wp - uMascot; float d = length(away);
        off += (away / max(d, 1e-3)) * (1.0 - smoothstep(0.35, 0.9, d)) * 0.5;
        float hh = h*h;
        p.xz += off * hh * height;
        p.y -= dot(off, off) * 0.4 * hh * height;
        vec3 w = aOffset + p;
        vH = h; vRand = rnd; vGust = gust; vW = w;
        vSide = c;
        vec4 mv = viewMatrix * vec4(w, 1.0);
        vDepth = -mv.z;
        gl_Position = projectionMatrix * mv;
      }`,
    fragmentShader: GLSL_FOG + /* glsl */ `
      uniform vec3 uGround, uTipA, uTipB, uGust, uMoonColor, uLanternPos, uLanternColor; uniform float uLanternI;
      varying float vH; varying float vRand; varying float vGust; varying vec3 vW; varying float vDepth; varying float vSide;
      void main(){
        vec3 tip = mix(uTipA, uTipB, vRand);
        vec3 col = mix(uGround, tip, smoothstep(0.0, 1.0, vH));
        col *= 0.72 + 0.4*vRand + 0.08*vSide;
        col *= mix(0.45, 1.0, smoothstep(0.0, 0.6, vH));
        col += uGust * vGust * vH * vH * 0.32;
        col += uMoonColor * 0.05 * vH;
        float ld = length(vW - uLanternPos);
        col += uLanternColor * uLanternI * (0.25 + 0.75*vH) * 0.8 / (1.0 + ld*ld*3.0);
        col = applyFog(col, vDepth);
        gl_FragColor = vec4(col, 1.0);
        #include <colorspace_fragment>
      }`,
  });
  const grass = new THREE.Mesh(geo, mat);
  grass.frustumCulled = false;
  scene.add(grass);
}

// ---------------------------------------------------------------- fireflies + motes
function makeParticles(count, opts) {
  const geo = new THREE.BufferGeometry();
  const base = new Float32Array(count * 3);
  const seed = new Float32Array(count);
  for (let i = 0; i < count; i++) {
    const [x, y, z] = opts.place(i);
    base.set([x, y, z], i * 3);
    seed[i] = Math.random();
  }
  geo.setAttribute('position', new THREE.BufferAttribute(base, 3));
  geo.setAttribute('aSeed', new THREE.BufferAttribute(seed, 1));
  const mat = new THREE.ShaderMaterial({
    transparent: true,
    depthWrite: false,
    blending: THREE.AdditiveBlending,
    uniforms: { uTime: shared.uTime, uColor: { value: new THREE.Color(opts.color) }, uSize: { value: opts.size }, uPR: { value: 1 }, uWind: { value: WIND_DIR } },
    vertexShader: /* glsl */ `
      attribute float aSeed; uniform float uTime, uSize, uPR; uniform vec2 uWind;
      varying float vA;
      void main(){
        vec3 p = position;
        float t = uTime * ${opts.speed.toFixed(3)} + aSeed * 100.0;
        ${opts.motion}
        vec4 mv = modelViewMatrix * vec4(p, 1.0);
        gl_PointSize = uSize * uPR * (0.6 + 0.8*aSeed) / max(-mv.z, 0.5);
        gl_Position = projectionMatrix * mv;
      }`,
    fragmentShader: /* glsl */ `
      uniform vec3 uColor; varying float vA;
      void main(){
        float d = length(gl_PointCoord - 0.5);
        float core = smoothstep(0.5, 0.0, d);
        float a = core*core * vA;
        gl_FragColor = vec4(uColor * a, a);
        #include <colorspace_fragment>
      }`,
  });
  const pts = new THREE.Points(geo, mat);
  pts.frustumCulled = false;
  scene.add(pts);
  return mat;
}

const particleMats = [];
particleMats.push(makeParticles(46, {
  color: '#e9ffb0', size: 160, speed: 0.22,
  place: () => {
    const near = Math.random() < 0.5;
    const x = near ? KNOLL.x + (Math.random() - 0.5) * 5 : (Math.random() - 0.5) * 22;
    const z = near ? KNOLL.y + (Math.random() - 0.5) * 4 : 4 - Math.random() * 14;
    return [x, terrainHeight(x, z) + 0.3 + Math.random() * 0.9, z];
  },
  motion: `
    p.x += sin(t*0.9) * 0.6 + sin(t*0.37) * 0.4;
    p.y += sin(t*1.3 + 1.0) * 0.18;
    p.z += cos(t*0.7) * 0.5;
    float blink = sin(uTime * (0.8 + aSeed) + aSeed * 30.0);
    vA = smoothstep(0.1, 0.9, blink) * 0.95;`,
}));
particleMats.push(makeParticles(260, {
  color: '#bfe3ff', size: 16, speed: 1.0,
  place: () => [(Math.random() - 0.5) * 30, Math.random() * 4.0 - 0.3, 6 - Math.random() * 20],
  motion: `
    vec2 drift = uWind * uTime * (0.35 + aSeed*0.3);
    p.x = mod(p.x + drift.x + 15.0, 30.0) - 15.0;
    p.z = mod(p.z + drift.y - 6.0, 20.0) - 14.0 + 0.0;
    p.y += sin(t*0.5) * 0.25;
    vA = 0.22 + 0.18*sin(t*1.7);`,
}));

// ---------------------------------------------------------------- mascot animation
const anim = {
  nextBlink: 2.5, blinkT: -1, doubleBlink: false,
  lookTarget: 0, look: 0, nextLook: 6,
  tilt: 0, tiltTarget: 0,
};
function updateMascot(t, dt) {
  const m = mascot;
  // breathing
  const br = Math.sin(t * 1.25);
  m.body.scale.set(1 - br * 0.008, 1 + br * 0.018, 1 - br * 0.008);

  // blink
  if (t > anim.nextBlink && anim.blinkT < 0) { anim.blinkT = 0; anim.doubleBlink = Math.random() < 0.25; }
  let eyeY = 1;
  if (anim.blinkT >= 0) {
    anim.blinkT += dt;
    const dur = 0.16;
    const k = anim.blinkT / dur;
    eyeY = k < 1 ? Math.max(0.08, Math.abs(1 - 2 * k)) : 1;
    if (k >= 1) {
      if (anim.doubleBlink) { anim.doubleBlink = false; anim.blinkT = -1; anim.nextBlink = t + 0.12; }
      else { anim.blinkT = -1; anim.nextBlink = t + 2.5 + Math.random() * 4.5; }
    }
  }

  // look around: gaze at the moon, the valley, occasionally toward you
  if (t > anim.nextLook) {
    const r = Math.random();
    anim.lookTarget = r < 0.45 ? 0 : r < 0.7 ? -0.55 : r < 0.88 ? 0.35 : -0.9;
    anim.tiltTarget = (Math.random() - 0.5) * 0.12;
    anim.nextLook = t + 6 + Math.random() * 9;
  }
  const ease = 1 - Math.exp(-dt * 1.4);
  anim.look += (anim.lookTarget - anim.look) * ease;
  anim.tilt += (anim.tiltTarget - anim.tilt) * ease;
  m.body.rotation.y = anim.look * 0.28;
  m.body.rotation.z = anim.tilt + Math.sin(t * 0.6) * 0.012;
  m.body.rotation.x = -0.05 + Math.sin(t * 0.45) * 0.015;
  const eyeShift = -anim.look * 0.045;
  m.eyes.forEach((e, i) => {
    e.scale.y = eyeY;
    e.position.x = (i ? 1 : -1) * 0.2 + eyeShift;
  });

  // dangling legs & idle arms
  m.legs.forEach((l, i) => { l.rotation.x = -0.35 + Math.sin(t * 1.15 + i * 1.7) * 0.22; });
  m.arms.forEach((a, i) => { a.position.y = 0.66 * 0.42 + Math.sin(t * 1.25 + i * 0.4) * 0.012; a.rotation.z = (i ? -1 : 1) * Math.sin(t * 0.8 + i) * 0.05; });
}

// ---------------------------------------------------------------- shooting stars
const shoot = { next: 25 + Math.random() * 30, start: -1, dur: 1.4 };
function updateShootingStar(t) {
  if (shoot.start < 0 && t > shoot.next) {
    const yaw = (Math.random() - 0.5) * 1.6;
    const pitch = 0.35 + Math.random() * 0.35;
    const a = new THREE.Vector3(Math.sin(yaw), pitch, -Math.cos(yaw)).normalize();
    const dir = Math.random() < 0.5 ? 1 : -1;
    const b = new THREE.Vector3(Math.sin(yaw + dir * 0.35), pitch - 0.16, -Math.cos(yaw + dir * 0.35)).normalize();
    shared.uShootA.value.copy(a); shared.uShootB.value.copy(b);
    shoot.start = t;
  }
  if (shoot.start >= 0) {
    const k = (t - shoot.start) / shoot.dur;
    shared.uShootT.value = k;
    if (k >= 1) { shoot.start = -1; shared.uShootT.value = -1; shoot.next = t + 40 + Math.random() * 70; }
  }
}

// ---------------------------------------------------------------- loop
let paused = false;
window.setPaused = (v) => { paused = !!v; if (!paused) last = performance.now(); };

function resize() {
  const w = window.innerWidth, h = window.innerHeight;
  const pr = Math.min(window.devicePixelRatio || 1, Q.dpr);
  renderer.setPixelRatio(pr);
  renderer.setSize(w, h, false);
  camera.aspect = w / h;
  // keep the composition on ultra-wide and tall screens
  camera.fov = w / h < 1.4 ? 46 : 38;
  camera.updateProjectionMatrix();
  particleMats.forEach((m) => (m.uniforms.uPR.value = pr * (h / 1000)));
}
window.addEventListener('resize', resize);
resize();

let fpsEl = null;
if (DEBUG) { fpsEl = document.createElement('div'); fpsEl.className = 'fps'; document.body.appendChild(fpsEl); }

const startTime = performance.now();
let last = performance.now();
let simT = 0, frames = 0, fpsClock = performance.now();
const frameInterval = 1000 / FPS;

function frame(now) {
  requestAnimationFrame(frame);
  if (paused || document.hidden) return;
  const elapsed = now - last;
  if (elapsed < frameInterval - 2) return;
  last = now;
  const dt = Math.min(elapsed / 1000, 0.1);
  simT += dt;
  shared.uTime.value = simT;

  // slow breathing camera drift
  camera.position.set(
    CAM_BASE.x + Math.sin(simT * 0.045) * 0.22,
    CAM_BASE.y + Math.sin(simT * 0.07) * 0.05,
    CAM_BASE.z + Math.sin(simT * 0.03) * 0.15,
  );
  camera.lookAt(CAM_TARGET);

  const flick = 1 + Math.sin(simT * 7.3) * 0.03 + Math.sin(simT * 13.1) * 0.02;
  lanternLight.intensity = 2.2 * flick;
  shared.uLanternI.value = flick;

  updateMascot(simT, dt);
  updateShootingStar(simT);
  if (BENCH === 'clear') renderer.clear(); else if (BENCH === 'sky') renderer.render(skyOnly, camera); else if (BENCH !== 'empty') renderer.render(scene, camera);

  if (fpsEl) {
    frames++;
    if (now - fpsClock > 1000) { fpsEl.textContent = `${frames} fps · ${Q.blades / 1000}k blades`; frames = 0; fpsClock = now; }
  }
}
requestAnimationFrame(frame);
let rendered = 0;
const _render = renderer.render.bind(renderer);
renderer.render = (s, c) => { rendered++; _render(s, c); };
console.log('meadow start', innerWidth + 'x' + innerHeight, 'dpr', devicePixelRatio, 'q', QUALITY, 'fps', FPS);
if (params.has('log') || window.webkit) setInterval(() => console.log('frames', rendered, 'hidden', document.hidden, 'paused', paused), 5000);
document.addEventListener('visibilitychange', () => { last = performance.now(); });

// test hook: jump time (used for screenshots)
window.__scene = { renderer, scene, camera, setTime: (t) => { simT = t; }, shootNow: () => { shoot.next = simT; }, render: () => renderer.render(scene, camera) };
