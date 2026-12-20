import '@fontsource-variable/inter'
import '@fontsource-variable/jetbrains-mono'
import './styles.css'
import { invoke } from '@tauri-apps/api/core'
import { getCurrentWindow } from '@tauri-apps/api/window'

type Map = Record<string, string>
type Info = { root: string; version: string; game_dir: string | null; package_ok: boolean }
type Hardware = { gpu: string; vram_gb: number | null; driver: string | null; cpu: string; ram_gb: number | null }
type Session = { started: string; ended: string; samples: number; median_fps: number | null; p10_fps: number | null; version: string }

const $ = <T extends HTMLElement = HTMLElement>(sel: string) => document.querySelector(sel) as T
const $$ = <T extends HTMLElement = HTMLElement>(sel: string) => [...document.querySelectorAll(sel)] as T[]

let opts: Map = {}
let game: Map = {}
let hw: Hardware = { gpu: '', vram_gb: null, driver: null, cpu: '', ram_gb: null }

// ---- window and navigation ------------------------------------------------------------------
const win = getCurrentWindow()
$('#w-min').onclick = () => win.minimize()
$('#w-max').onclick = () => win.toggleMaximize()
$('#w-close').onclick = () => win.close()

function placeThumb(group: HTMLElement, on: HTMLElement | null) {
  const thumb = group.querySelector<HTMLElement>('.thumb')
  if (!thumb || !on) return
  thumb.style.left = `${on.offsetLeft}px`
  thumb.style.width = `${on.offsetWidth}px`
}

function go(view: string) {
  $('#app').dataset.view = view
  $$('.pill button').forEach((b) => b.toggleAttribute('aria-current', b.dataset.go === view))
  $$('.pill button').forEach((b) => b.dataset.go === view && b.setAttribute('aria-current', 'page'))
  placeThumb($('.pill'), $(`.pill button[data-go="${view}"]`))
  $$('.view').forEach((v) => v.classList.toggle('on', v.id === `v-${view}`))
  if (view === 'graphics') requestAnimationFrame(() => $$('.seg').forEach(syncSeg))
}
$$('.pill button').forEach((b) => (b.onclick = () => go(b.dataset.go!)))

let toastTimer = 0
function toast(text: string) {
  const t = $('#toast')
  t.textContent = text
  t.classList.add('on')
  clearTimeout(toastTimer)
  toastTimer = window.setTimeout(() => t.classList.remove('on'), 2400)
}

const fail = (e: unknown) => toast(String(e))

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

$('#play').onclick = () => invoke('play', { intro: false }).then(() => toast('Starting the game in its own window…'), fail)
$('#play-intro').onclick = () => invoke('play', { intro: true }).then(() => toast('Starting with the intro…'), fail)
$('#menu').onclick = () => invoke('tool', { name: 'menu' }).catch(fail)
$$('[data-tool]').forEach((b) => (b.onclick = () => invoke('tool', { name: b.dataset.tool }).catch(fail)))
$$('[data-open]').forEach((b) => (b.onclick = () => invoke('open', { what: b.dataset.open }).catch(fail)))

// ---- graphics ------------------------------------------------------------------------------
type Preset = { id: string; title: string; text: string; rtx: boolean; set: Map }
const PRESETS: Preset[] = [
  { id: 'max', title: 'Max FPS', text: 'FSR Performance, XeSS frame generation 2x', rtx: false, set: { upscaler: 'fsr', upscaler_mode: 'performance', frame_generation: '2x', frame_generator: 'xess' } },
  { id: 'gtx', title: 'GTX 16 tuned', text: 'FSR Quality, XeSS frame generation 2x: the measured setup', rtx: false, set: { upscaler: 'fsr', upscaler_mode: 'quality', frame_generation: '2x', frame_generator: 'xess' } },
  { id: 'rtx', title: 'RTX Balanced', text: 'DLSS Quality, DLSS frame generation 2x', rtx: true, set: { upscaler: 'dlss', upscaler_mode: 'quality', frame_generation: '2x', frame_generator: 'dlss' } },
  { id: 'rtxq', title: 'RTX Quality', text: 'DLAA (native), DLSS frame generation 2x', rtx: true, set: { upscaler: 'dlss', upscaler_mode: 'native', frame_generation: '2x', frame_generator: 'dlss' } },
]

function renderPresets() {
  const mine = isRtx() ? 'rtx' : 'gtx'
  $('#presets').replaceChildren(
    ...PRESETS.map((p) => {
      const b = document.createElement('button')
      b.className = 'preset'
      const on = Object.entries(p.set).every(([k, v]) => (game[k] ?? '') === v)
      b.setAttribute('aria-pressed', String(on))
      const title = document.createElement('b')
      title.textContent = p.title
      if (p.id === mine) title.append(Object.assign(document.createElement('em'), { className: 'tag', textContent: 'THIS CARD' }))
      b.append(title, Object.assign(document.createElement('span'), { textContent: p.text }))
      b.onclick = () => saveGame(p.set, `${p.title} set`)
      return b
    }),
  )
}

type Choice = { v: string; label: string; disabled?: boolean; mono?: boolean }
type Row = { key: string; file: 'game' | 'options'; title: string; about: string; choices?: Choice[]; select?: string[]; show?: () => boolean }

function rows(): Row[] {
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

function syncSeg(seg: HTMLElement) {
  placeThumb(seg, seg.querySelector('button[aria-pressed="true"]'))
  const thumb = seg.querySelector<HTMLElement>('.thumb')
  if (thumb) thumb.style.opacity = seg.querySelector('button[aria-pressed="true"]') ? '1' : '0'
}

function renderRows() {
  const filter = $<HTMLInputElement>('#search').value.trim().toLowerCase()
  $('#rows').replaceChildren(
    ...rows().map((r) => {
      const value = (r.file === 'game' ? game[r.key] : opts[r.key]) ?? (r.key === 'ray_tracing' ? 'auto' : '')
      const el = document.createElement('div')
      el.className = 'setting'
      const hidden = (r.show && !r.show()) || (filter && !`${r.title} ${r.about}`.toLowerCase().includes(filter))
      el.classList.toggle('hide', !!hidden)
      const what = document.createElement('div')
      what.className = 'what'
      what.append(Object.assign(document.createElement('b'), { textContent: r.title }), Object.assign(document.createElement('span'), { textContent: r.about }))
      el.append(what)
      const save = (v: string) => (r.file === 'game' ? saveGame({ [r.key]: v }, `${r.title}: saved`) : saveOptions({ [r.key]: v }, `${r.title}: saved`))
      if (r.select) {
        const s = document.createElement('select')
        s.setAttribute('aria-label', r.title)
        for (const v of r.select) s.append(new Option(v.replace('x', ' × '), v, false, v === value))
        s.onchange = () => save(s.value)
        el.append(s)
      } else if (r.choices) {
        const seg = document.createElement('div')
        seg.className = 'seg'
        seg.setAttribute('role', 'group')
        seg.setAttribute('aria-label', r.title)
        seg.append(Object.assign(document.createElement('span'), { className: 'thumb' }))
        for (const c of r.choices) {
          const b = document.createElement('button')
          b.textContent = c.label
          if (c.mono) b.className = 'mono'
          b.disabled = !!c.disabled
          b.setAttribute('aria-pressed', String(c.v === value))
          b.onclick = () => save(c.v)
          seg.append(b)
        }
        el.append(seg)
      }
      return el
    }),
  )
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
async function start() {
  go('play')
  const [info, o, g] = await Promise.all([invoke<Info>('info'), invoke<Map>('options'), invoke<Map>('game_settings')])
  lastInfo = info
  opts = o
  game = g
  renderHome(info)
  renderGraphics()
  renderReady()
  renderSession()
  hw = await invoke<Hardware>('hardware')
  renderHome(info)
  renderGraphics()
}
document.fonts.ready.then(() => placeThumb($('.pill'), $('.pill button[aria-current="page"]')))
start().catch(fail)
