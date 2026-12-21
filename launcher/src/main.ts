import { open as pickFolder } from '@tauri-apps/plugin-dialog'
import '@fontsource-variable/inter'
import '@fontsource-variable/jetbrains-mono'
import './styles.css'
import { invoke } from '@tauri-apps/api/core'
import { getCurrentWindow } from '@tauri-apps/api/window'
import { $, $$, el, fail, placeThumb, toast } from './ui'
import { loadControls } from './controls'
import { loadSaves } from './saves'
import { advice, loadLogs } from './logs'
import { checkFiles, checkUpdate, clearCache, loadSettings, nvidiaFix } from './settings'
import DEFS from './settings-defs.json'

type Map = Record<string, string>
type Info = { root: string; version: string; game_dir: string | null; package_ok: boolean; setup: string | null }
type Hardware = { gpu: string; vram_gb: number | null; driver: string | null; cpu: string; ram_gb: number | null }
type Session = { started: string; ended: string; samples: number; median_fps: number | null; p10_fps: number | null; version: string }
type Def = { key: string; page: string; label: string; about: string; choices: string[]; when: string }

let opts: Map = {}
let game: Map = {}
let hw: Hardware = { gpu: '', vram_gb: null, driver: null, cpu: '', ram_gb: null }

// ---- window and navigation ------------------------------------------------------------------
const win = getCurrentWindow()
$('#w-min').onclick = () => win.minimize()
$('#w-max').onclick = () => win.toggleMaximize()
$('#w-close').onclick = () => win.close()

function go(view: string) {
  $('#app').dataset.view = view
  $$('.pill button').forEach((b) => b.toggleAttribute('aria-current', b.dataset.go === view))
  $$('.pill button').forEach((b) => b.dataset.go === view && b.setAttribute('aria-current', 'page'))
  placeThumb($('.pill'), $(`.pill button[data-go="${view}"]`))
  $$('.view').forEach((v) => v.classList.toggle('on', v.id === `v-${view}`))
  if (view === 'graphics') requestAnimationFrame(() => $$('.seg').forEach(syncSeg))
  if (view === 'controls') loadControls()
  if (view === 'saves') loadSaves()
  if (view === 'logs') loadLogs(hw)
  if (view === 'settings' && lastInfo) loadSettings(lastInfo.version, reloadAll)
}
$$('.pill button').forEach((b) => (b.onclick = () => go(b.dataset.go!)))


// ---- what the card can do ------------------------------------------------------------------
const isRtx = () => /\bRTX\b/.test(hw.gpu)
const rtMode = () => {
  const v = (opts['ray_tracing'] ?? 'auto').toLowerCase()
  if (v === 'hardware' || v === 'software') return v
  return isRtx() ? 'hardware' : 'software'
}
const NAMES: Map = { off: "game's TAAU", fsr: 'FSR', xess: 'XeSS', dlss: 'DLSS' }
const cap = (s: string) => s.replace(/(^|\s)\S/g, (c) => c.toUpperCase())

// ---- home ----------------------------------------------------------------------------------
function renderHome(info: Info) {
  const ready = info.package_ok && !!info.game_dir
  const eyebrow = $('#eyebrow')
  eyebrow.textContent = !info.package_ok ? 'PACKAGE FILES MISSING' : !info.game_dir ? 'SET UP FIRST: NO GAME FOLDER YET' : `READY · v${info.version}`
  eyebrow.classList.toggle('warn', !ready)
  $<HTMLButtonElement>('#play').disabled = !ready
  const fps = opts['frame_rate'] ?? '60'
  const consoleName = (opts['console'] ?? 'series-s') === 'series-x' ? 'Series X' : 'Series S'
  $('#play-sub').textContent = `${consoleName} · ${fps} fps`
  const up = game['upscaler'] ?? 'off'
  const fg = game['frame_generation'] ?? 'off'
  const chips: [string, string][] = [
    [rtMode() === 'hardware' ? 'Hardware RT' : 'Software RT', '#ff5c86'],
    [`${NAMES[up] ?? up}${up !== 'off' && game['upscaler_mode'] ? ' ' + cap(game['upscaler_mode']) : ''}${fg !== 'off' ? ` · ${NAMES[game['frame_generator'] ?? ''] ?? ''} ${fg}` : ''}`, '#b26cff'],
    [`${fps} fps cap`, '#4ade80'],
    [consoleName, '#f5c26b'],
  ]
  if (hw.gpu) chips.push([`${hw.gpu.replace(/^NVIDIA (GeForce )?/, '')}${hw.vram_gb ? ` · ${hw.vram_gb} GB` : ''}`, '#cdb6c6'])
  $('#chips').replaceChildren(
    ...chips.map(([text, color]) => {
      const c = document.createElement('span')
      c.className = 'chip'
      const dot = document.createElement('i')
      dot.style.background = color
      c.append(dot, text)
      return c
    }),
  )
}

async function renderReady() {
  const n = await invoke<number | null>('pipelines').catch(() => null)
  $('#ready-text').textContent = n ? `${n.toLocaleString('en-US').replace(/,/g, ' ')} pipelines ready · no compile wait` : 'First start compiles the pipelines, once'
}

async function renderSession() {
  const s = await invoke<Session | null>('last_session').catch(() => null)
  const facts: string[] = []
  if (s && s.started) {
    const day = s.started.slice(0, 10) === new Date().toISOString().slice(0, 10) ? 'today' : s.started.slice(0, 10)
    $('#s-when').textContent = `Last session · ${day} ${s.started.slice(11)}–${s.ended.slice(11)}`
    $('#s-med').textContent = s.median_fps?.toFixed(1) ?? '–'
    $('#s-p10').textContent = s.p10_fps?.toFixed(1) ?? '–'
    $('#s-min').textContent = s.samples ? String(Math.round((s.samples * 5) / 60)) : '0'
    $('#s-ok').textContent = s.samples ? 'IN WORLD' : ''
    facts.push(`Newest log: ${s.started} to ${s.ended}${s.version ? `, version ${s.version}` : ''}`)
    facts.push(s.samples ? `${s.samples} frame-rate samples in the world: median ${s.median_fps?.toFixed(1)} fps, slowest tenth ${s.p10_fps?.toFixed(1)} fps` : 'No time in the world in that run')
  } else facts.push('No saved log yet: play once.')
  $('#log-facts').replaceChildren(...facts.map((f) => Object.assign(document.createElement('div'), { textContent: f })))
}

// ---- playing, inside the app --------------------------------------------------------------
type GameState = { running: boolean; ended: number | null; live: Map }
let watching = 0
let wasRunning = false

async function play(intro: boolean) {
  try {
    await invoke('play_game', { intro })
    toast(intro ? 'Starting with the intro…' : 'Starting the game…')
    watch()
  } catch (e) {
    fail(e)
  }
}

function liveCard(l: Map) {
  const n = (k: string, d = 1) => (l[k] ? Number(l[k]).toFixed(d) : '–')
  $('#s-when').textContent = l['compiling'] && l['compiling'] !== '0' ? `Playing · compiling ${l['compiling']} pipelines` : `Playing · ${Math.round(Number(l['running_s'] ?? 0) / 60)} min`
  $('#s-ok').textContent = 'LIVE'
  $('#s-med').textContent = n('fps')
  $('#s-p10').textContent = n('frame_ms')
  $('#s-min').textContent = l['vram_used_gb'] ? `${n('vram_used_gb')}` : '–'
  $('#s-l1').textContent = 'fps now'
  $('#s-l2').textContent = 'ms a frame'
  $('#s-l3').textContent = l['vram_budget_gb'] ? `GB VRAM of ${n('vram_budget_gb')}` : 'GB VRAM'
}

function showPlaying(on: boolean) {
  const b = $<HTMLButtonElement>('#play')
  b.disabled = on || !(lastInfo?.package_ok && lastInfo?.game_dir)
  b.querySelector('b')!.textContent = on ? 'Playing' : 'Play'
  $<HTMLButtonElement>('#play-intro').disabled = on
  $('#stop').hidden = !on
  $('[data-go-to="settings"].ghost').hidden = on
  $('#app').classList.toggle('playing', on)
}

async function poll() {
  const st = await invoke<GameState>('game_state').catch(() => null)
  if (!st) return
  if (st.running) {
    wasRunning = true
    showPlaying(true)
    liveCard(st.live)
    return
  }
  clearInterval(watching)
  watching = 0
  showPlaying(false)
  ;['#s-l1', '#s-l2', '#s-l3'].forEach((id, i) => ($(id).textContent = ['median fps', 'slowest tenth', 'min in the world'][i]))
  renderSession()
  if (wasRunning && st.ended !== null) {
    wasRunning = false
    const hex = `0x${(st.ended >>> 0).toString(16).toUpperCase().padStart(8, '0')}`
    const a = advice({ when: '', code: st.ended, hex, offset: null })
    toast(`Game closed: ${a.text}`)
    if (a.state !== 'ok') go('logs')
  }
}

function watch() {
  if (!watching) watching = window.setInterval(poll, 1000)
  poll()
}

$('#play').onclick = () => play(false)
$('#play-intro').onclick = () => play(true)
$('#stop').onclick = () => invoke('stop_game').catch(fail)
$$('[data-go-to]').forEach((b) => (b.onclick = () => go(b.dataset.goTo!)))
const RUN: Record<string, () => unknown> = { nvidia: nvidiaFix, files: checkFiles, cache: clearCache, update: checkUpdate }
$$('[data-run]').forEach((b) => (b.onclick = () => {
  go('settings')
  setTimeout(() => RUN[b.dataset.run!]?.(), 350)
}))
$$('[data-open]').forEach((b) => (b.onclick = () => invoke('open', { what: b.dataset.open }).catch(fail)))

// ---- graphics ------------------------------------------------------------------------------
type Preset = { id: string; title: string; text: string; rtx: boolean; set: Map; opts?: Map }
// Draw distance, crowds, traffic and textures go with the upscaler, as other LarpCity-based apps set them
// (VODKA's Max FPS / Balanced / Quality). GTX 16 tuned stays the measured setup, untouched.
// RTX Ultra adds the full detail set of tequila v0.3.0 (49973e7, GPL-3.0), as VODKA's "PS5 Pro"
// profile sets it, under our engine's key names (lod_scale is object_detail_distance,
// ped_max_texture_quality people_texture_limit, and so on: crates/larp-game RENAMED_KEYS).
const ULTRA_DETAIL: Map = {
  bvh_quality: 'ultra', rt_directional_shadows: 'low', rt_lod_light_shadows: 'on', rt_dynamic_shadows: 'on',
  global_illumination_quality: 'high', reflection_quality: 'high', mirror_quality: 'high',
  directional_shadow_quality: 'high', local_shadow_quality: 'high', shadow_soft_shadows: 'high',
  lighting_quality: 'high', particle_quality: 'high', subsurface_scatter_quality: 'high', tessellation: 'high',
  texture_quality: 'high', volumetrics_quality: 'medium', water_quality: 'high', async_compute_enabled: 'on',
  damage_models_enabled: 'on', decal_quality: 'high', deepsurface_quality: 'high', fur_display_quality: 'high',
  hair_gpu_memory_budget: 'high', hair_simulation_quality: 'high', texture_streaming_quality: 'medium',
  pom_quality: 'high', shadow_alpha_shadow_quality: 'high', shadow_alpha_tinted_shadows: 'on',
  shadow_grass_shadows: 'high', shadow_long_shadows: 'on', shadow_particle_shadows: 'on',
  tree_tessellation_enabled: 'off', volumetrics_lighting_quality: 'medium',
  volumetrics_raymarch_resolution_unclamped: 'on', water_lighting_quality: 'high', water_simulation_quality: 'high',
  water_surface_wave_sim_quality: 'high', map_msaa: 'on', vrs_enabled: 'on', timecycle_quality: 'medium',
  decoration_texture_shift: '0', directional_screen_space_shadow_quality: '2', people_texture_limit: 'high',
  people_props_texture_limit: 'high', vehicle_texture_limit: 'ultra', vehicle_hd_count: '2', weapon_texture_limit: 'medium',
  ray_reconstruction: 'on', reflex: 'boost',
}
const PRESETS: Preset[] = [
  { id: 'max', title: 'Max FPS', text: 'FSR Performance, XeSS frame generation 2x, draw distance 50%, crowds and traffic 40%, textures one level down', rtx: false,
    set: { upscaler: 'fsr', upscaler_mode: 'performance', frame_generation: '2x', frame_generator: 'xess', draw_scale: '50%', object_detail_distance: 'default', crowd_density: '40%', traffic_density: '40%', texture_detail: '1 level down' } },
  { id: 'gtx', title: 'GTX 16 tuned', text: 'FSR Quality, XeSS frame generation 2x: the measured setup', rtx: false, set: { upscaler: 'fsr', upscaler_mode: 'quality', frame_generation: '2x', frame_generator: 'xess' } },
  { id: 'rtx', title: 'RTX Balanced', text: 'DLSS Quality, DLSS frame generation 2x, draw distance 80%, crowds and traffic 75%, full textures', rtx: true,
    set: { upscaler: 'dlss', upscaler_mode: 'quality', frame_generation: '2x', frame_generator: 'dlss', draw_scale: '80%', object_detail_distance: 'default', crowd_density: '75%', traffic_density: '75%', texture_detail: 'full' } },
  { id: 'rtxq', title: 'RTX Quality', text: 'DLAA (native), DLSS frame generation 2x, full draw distance, crowds, traffic and textures', rtx: true,
    set: { upscaler: 'dlss', upscaler_mode: 'native', frame_generation: '2x', frame_generator: 'dlss', draw_scale: '100%', object_detail_distance: 'default', crowd_density: '100%', traffic_density: '100%', texture_detail: 'full' } },
  { id: 'rtxu', title: 'RTX Ultra', text: 'RTX Quality plus high shadows, light, reflections and water, ultra BVH, ray reconstruction, Reflex Boost, Series X', rtx: true,
    set: { upscaler: 'dlss', upscaler_mode: 'native', frame_generation: '2x', frame_generator: 'dlss', draw_scale: '100%', object_detail_distance: 'default', crowd_density: '100%', traffic_density: '100%', texture_detail: 'full', ...ULTRA_DETAIL },
    opts: { console: 'series-x' } },
]

// What the last preset changed: each key's value before it and the one it set. The next preset first
// puts back those still as the last one left them, so RTX Ultra's shadows or Max FPS's draw distance
// do not stay under a preset that does not name them; what the player changed since is kept.
type Undo = Record<string, [before: string, set: string]>
const UNDO_KEY = 'preset-undo'

function presetChanges(p: Preset): { game: Map; opts: Map; undo: { game: Undo; opts: Undo } } {
  let last: { game: Undo; opts: Undo } = { game: {}, opts: {} }
  try {
    last = JSON.parse(localStorage.getItem(UNDO_KEY) ?? '') ?? last
  } catch {
    // No preset used yet.
  }
  const one = (now: Map, old: Undo, set: Map, none: string): [Map, Undo] => {
    const base: Map = {}
    for (const [k, [before, was]] of Object.entries(old)) if ((now[k] ?? none) === was) base[k] = before
    const undo: Undo = {}
    for (const [k, v] of Object.entries(set)) undo[k] = [base[k] ?? now[k] ?? none, v]
    return [{ ...base, ...set }, undo]
  }
  const [g, gu] = one(game, last.game, p.set, 'default')
  const [o, ou] = one(opts, last.opts, p.opts ?? {}, 'series-s')
  return { game: g, opts: o, undo: { game: gu, opts: ou } }
}

async function applyPreset(p: Preset) {
  const c = presetChanges(p)
  try {
    if (Object.keys(c.opts).length) await invoke('set_options', { changes: c.opts })
    Object.assign(opts, c.opts)
    await invoke('set_game_settings', { changes: c.game })
    Object.assign(game, c.game)
    localStorage.setItem(UNDO_KEY, JSON.stringify(c.undo))
    renderGraphics()
    if (lastInfo) renderHome(lastInfo)
    toast(`${p.title} set · applies at the next start`)
  } catch (e) {
    fail(e)
  }
}

function renderPresets() {
  const mine = isRtx() ? 'rtx' : 'gtx'
  $('#presets').replaceChildren(
    ...PRESETS.map((p) => {
      const b = document.createElement('button')
      b.className = 'preset'
      const on = Object.entries(p.set).every(([k, v]) => (game[k] ?? 'default') === v) && Object.entries(p.opts ?? {}).every(([k, v]) => (opts[k] ?? '') === v)
      b.setAttribute('aria-pressed', String(on))
      const title = document.createElement('b')
      title.textContent = p.title
      if (p.id === mine) title.append(Object.assign(document.createElement('em'), { className: 'tag', textContent: 'THIS CARD' }))
      b.append(title, Object.assign(document.createElement('span'), { textContent: p.text }))
      b.onclick = () => applyPreset(p)
      return b
    }),
  )
}

type Choice = { v: string; label: string; disabled?: boolean; mono?: boolean }
type Row = { key: string; file: 'game' | 'options'; title: string; about: string; choices?: Choice[]; select?: string[]; show?: () => boolean; untested?: boolean }

const SECTIONS: [string, string][] = [
  ['display', 'Display'],
  ['light', 'Shadows and light'],
  ['detail', 'Detail and effects'],
  ['textures', 'Textures'],
  ['advanced', 'Advanced'],
]
let section = 'display'

// Where an engine setting is shown; the curated rows below cover the first ones of Display.
const CURATED = ['resolution', 'upscaler', 'upscaler_mode', 'frame_generation', 'frame_generator', 'frame_rate']
function sectionOf(key: string) {
  if (['display_mode', 'hdr', 'upscaler_sharpening', 'upscaler_sharpener', 'ray_reconstruction', 'reflex', 'frame_warp', 'taa', 'sync_interval'].includes(key)) return 'display'
  if (/texture|people_|vehicle_texture|weapon_texture/.test(key)) return 'textures'
  if (/shadow|light|illumination|^rt_|bvh|volumetric|reflection|mirror|ssr|timecycle/.test(key)) return 'light'
  if (/async_compute|transfer_queues|scaling_mode|gamma|first_person/.test(key)) return 'advanced'
  return 'detail'
}

function curated(): Row[] {
  const rtx = isRtx()
  return [
    { key: 'resolution', file: 'game', title: 'Resolution', about: 'The picture the game outputs', select: ['3840x2160', '2560x1440', '1920x1080', '1664x936', '1280x720'] },
    { key: 'upscaler', file: 'game', title: 'Upscaler', about: rtx ? 'DLSS on this RTX card; FSR and XeSS run everywhere' : 'FSR and XeSS run on GTX 16; DLSS needs an RTX card', choices: [{ v: 'off', label: 'TAAU' }, { v: 'fsr', label: 'FSR' }, { v: 'xess', label: 'XeSS' }, { v: 'dlss', label: 'DLSS', disabled: !rtx }] },
    { key: 'upscaler_mode', file: 'game', title: 'Upscaler mode', about: 'At 1920 × 1080, Quality renders 1280 × 720; Native is DLAA with DLSS', choices: [{ v: 'performance', label: 'Performance' }, { v: 'balanced', label: 'Balanced' }, { v: 'quality', label: 'Quality' }, { v: 'native', label: 'Native' }], show: () => (game['upscaler'] ?? 'off') !== 'off' },
    { key: 'frame_generation', file: 'game', title: 'Frame generation', about: 'Pictures made between the game’s frames; it needs an upscaler', choices: [{ v: 'off', label: 'Off' }, { v: '2x', label: '2x', mono: true }] },
    { key: 'frame_generator', file: 'game', title: 'Frame generator', about: rtx ? 'DLSS on RTX (RTX 20/30 through the MFG Unlocker)' : 'FSR or XeSS on GTX 16', choices: [{ v: 'fsr', label: 'FSR' }, { v: 'xess', label: 'XeSS' }, { v: 'dlss', label: 'DLSS', disabled: !rtx }], show: () => (game['frame_generation'] ?? 'off') !== 'off' },
    { key: 'frame_rate', file: 'options', title: 'Frame-rate cap', about: 'Frames a second the game aims for, before frame generation', choices: ['20', '30', '40', '60'].map((v) => ({ v, label: v, mono: true })) },
    { key: 'ray_tracing', file: 'options', title: 'Ray tracing', about: `Auto picks ${rtx ? 'hardware on this RTX card' : 'software on this GTX card'}`, choices: [{ v: 'auto', label: 'Auto' }, { v: 'software', label: 'Software' }, { v: 'hardware', label: 'Hardware', disabled: !rtx }] },
  ]
}

const RTX_ONLY = ['ray_reconstruction', 'reflex', 'frame_warp', 'upscaler_sharpener']
function fromDef(d: Def): Row {
  const NAMED: Map = { on: 'On', off: 'Off', rcas: 'RCAS', cas: 'CAS', dlss: 'DLSS', fsr: 'FSR', xess: 'XeSS' }
  const label = (v: string) => NAMED[v] ?? (/^[\d.%/]+$/.test(v) ? v : cap(v))
  const rtxOnly = RTX_ONLY.includes(d.key) && !isRtx()
  const short = d.choices.length <= 5 && d.choices.join('').length <= 36
  return {
    key: d.key, file: 'game', title: d.label, about: rtxOnly ? `${d.about} NVIDIA RTX only.` : d.about, untested: d.page === 'untested',
    ...(short ? { choices: d.choices.map((v) => ({ v, label: label(v), disabled: rtxOnly, mono: /^[\d.%/]+$/.test(v) })) } : { select: d.choices }),
  }
}

function rowsOf(sec: string): Row[] {
  const defs = (DEFS as Def[]).filter((d) => !CURATED.includes(d.key) && sectionOf(d.key) === sec).map(fromDef)
  return sec === 'display' ? [...curated(), ...defs] : defs
}

function syncSeg(seg: HTMLElement) {
  placeThumb(seg, seg.querySelector('button[aria-pressed="true"]'))
}

function rowEl(r: Row) {
  const value = (r.file === 'game' ? game[r.key] : opts[r.key]) ?? (r.key === 'ray_tracing' ? 'auto' : '')
  const save = (v: string) => (r.file === 'game' ? saveGame({ [r.key]: v }, `${r.title}: saved`) : saveOptions({ [r.key]: v }, `${r.title}: saved`))
  const what = el('div', { class: 'what' }, el('b', {}, r.title, r.untested ? el('em', { class: 'untested', title: 'The game reads it; what it changes on a PC is not tested yet', text: 'not tested' }) : null), el('span', { text: r.about }))
  let control: HTMLElement
  if (r.select) {
    const s = el('select', { 'aria-label': r.title }) as HTMLSelectElement
    if (!value) s.append(new Option('Game default', '', true, true))
    for (const v of r.select) s.append(new Option(r.key === 'resolution' ? v.replace('x', ' × ') : v, v, false, v === value))
    s.onchange = () => s.value && save(s.value)
    control = s
  } else {
    control = el('div', { class: 'seg', role: 'group', 'aria-label': r.title }, el('span', { class: 'thumb' }),
      ...(r.choices ?? []).map((c) => el('button', { class: c.mono ? 'mono' : '', disabled: !!c.disabled, 'aria-pressed': String(c.v === value), onclick: () => save(c.v) }, c.label)))
  }
  return el('div', { class: 'setting' }, what, control)
}

function renderRows() {
  const filter = $<HTMLInputElement>('#search').value.trim().toLowerCase()
  $('#sections').replaceChildren(
    el('span', { class: 'label', text: 'GRAPHICS' }),
    ...SECTIONS.map(([id, name]) => el('button', { 'aria-current': String(!filter && id === section), onclick: () => { section = id; $<HTMLInputElement>('#search').value = ''; renderRows() } }, name, el('em', { text: String(rowsOf(id).length) }))),
  )
  const visible = (r: Row) => !(r.show && !r.show())
  if (filter) {
    const groups = SECTIONS.map(([id, name]) => [name, rowsOf(id).filter((r) => visible(r) && `${r.title} ${r.about} ${r.key}`.toLowerCase().includes(filter))] as const).filter(([, rs]) => rs.length)
    $('#gfx-title').textContent = `Search: ${filter}`
    $('#rows').replaceChildren(...(groups.length ? groups.flatMap(([name, rs]) => [el('div', { class: 'rows-head', text: name }), ...rs.map(rowEl)]) : [el('div', { class: 'setting', text: 'No setting matches.' })]))
  } else {
    $('#gfx-title').textContent = SECTIONS.find(([id]) => id === section)?.[1] ?? 'Graphics'
    $('#rows').replaceChildren(...rowsOf(section).filter(visible).map(rowEl))
  }
  $('#presets').classList.toggle('hide', !!filter || section !== 'display')
  requestAnimationFrame(() => $$('.seg').forEach(syncSeg))
}

async function saveGame(changes: Map, said: string) {
  try {
    await invoke('set_game_settings', { changes })
    Object.assign(game, changes)
    renderGraphics()
    toast(`${said} · applies at the next start`)
  } catch (e) {
    fail(e)
  }
}
async function saveOptions(changes: Map, said: string) {
  try {
    await invoke('set_options', { changes })
    Object.assign(opts, changes)
    renderGraphics()
    toast(`${said} · applies at the next start`)
  } catch (e) {
    fail(e)
  }
}

let lastInfo: Info | null = null
async function reloadAll() {
  const [info, o] = await Promise.all([invoke<Info>('info'), invoke<Map>('options')])
  lastInfo = info
  opts = o
  renderHome(info)
  renderGraphics()
}
function renderGraphics() {
  renderPresets()
  renderRows()
  if (lastInfo) renderHome(lastInfo)
}

$('#search').oninput = () => renderRows()
window.addEventListener('keydown', (e) => {
  if (e.ctrlKey && e.key.toLowerCase() === 'k') {
    e.preventDefault()
    go('graphics')
    $<HTMLInputElement>('#search').focus()
  }
})
window.addEventListener('resize', () => {
  placeThumb($('.pill'), $('.pill button[aria-current="page"]'))
  $$('.seg').forEach(syncSeg)
})

// ---- start ---------------------------------------------------------------------------------
// ---- the installer: this program started outside a Scarlett16 folder ---------------------------
async function setup(version: string) {
  document.body.classList.add('installing')
  $('#setup').hidden = false
  $('#su-ver').textContent = version
  const dir = $<HTMLInputElement>('#su-dir')
  dir.value = await invoke<string>('setup_default_dir')
  $('#su-pick').onclick = async () => {
    const d = await pickFolder({ directory: true, title: 'Where to install Scarlett16' }).catch(() => null)
    if (d && !Array.isArray(d)) dir.value = d.toLowerCase().endsWith('scarlett16') ? d : `${d.replace(/[\\/]$/, '')}\\Scarlett16`
  }
  const go_ = $<HTMLButtonElement>('#su-go')
  go_.onclick = async () => {
    go_.disabled = true
    const box = $('#r-setup')
    const bar = el('span', { class: 'bar' }, el('span'))
    box.className = 'result busy'
    box.replaceChildren(el('span', { class: 'spin' }), el('span', { text: `Downloading Scarlett16 ${version} and installing it…` }), bar)
    const timer = window.setInterval(async () => {
      const got = await invoke<number>('update_progress').catch(() => 0)
      ;(bar.firstChild as HTMLElement).style.width = `${Math.min(100, got / 1.9e6)}%`
    }, 400)
    try {
      const exe = await invoke<string>('setup_install', { dir: dir.value, desktop: $<HTMLInputElement>('#su-desk').checked })
      const open = el('button', { class: 'cta-small inline', text: 'Open Scarlett16' })
      open.onclick = () => invoke('setup_finish', { exe })
      box.className = 'result ok'
      box.replaceChildren(el('i'), el('span', { text: `Installed in ${dir.value}, with shortcuts. You can delete this setup file.` }), open)
    } catch (e) {
      box.className = 'result err'
      box.replaceChildren(el('i'), el('span', { text: String(e) }))
      go_.disabled = false
    } finally {
      clearInterval(timer)
    }
  }
}

async function start() {
  const first_ = await invoke<Info>('info')
  if (first_.setup) return setup(first_.setup)
  go('play')
  const [info, o, g] = await Promise.all([invoke<Info>('info'), invoke<Map>('options'), invoke<Map>('game_settings')])
  lastInfo = info
  opts = o
  game = g
  renderHome(info)
  renderGraphics()
  renderReady()
  renderSession()
  watch()
  hw = await invoke<Hardware>('hardware')
  renderHome(info)
  renderGraphics()
  const first = await invoke<string | null>('first_view').catch(() => null)
  if (first) go(first)
}
document.fonts.ready.then(() => placeThumb($('.pill'), $('.pill button[aria-current="page"]')))
start().catch(fail)
