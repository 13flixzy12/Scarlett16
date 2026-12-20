// Settings: the game folder, the tools (all run inside the app), the update and the app's options.
import { invoke } from '@tauri-apps/api/core'
import { open as pickFolder } from '@tauri-apps/plugin-dialog'
import { $, el, fail, placeThumb, size, toast } from './ui'

type Status = { xess: boolean; mfg: boolean; game_dir: string | null }
type FileCheck = { code: number; archives: number; files: number | null; gb: number | null; damaged: { path: string; why: string }[] }
type Freed = { bytes: number; folders: string[] }
type Release = { tag: string; version: string; newer: boolean; zip_url: string; sha_url: string; size: number; notes_url: string }

let opts: Record<string, string> = {}
let version = ''
let onChange: () => void = () => {}

/** A tool's result line under its card: busy, ok, warn or err. */
function result(id: string, state: 'busy' | 'ok' | 'warn' | 'err', text: string, extra: Node[] = []) {
  const box = $(`#r-${id}`)
  box.className = `result ${state}`
  box.replaceChildren(state === 'busy' ? el('span', { class: 'spin' }) : el('i'), el('span', { text }), ...extra)
}

async function run<T>(id: string, busy: string, task: () => Promise<T>, done: (v: T) => void) {
  const button = $<HTMLButtonElement>(`#b-${id}`)
  button.disabled = true
  result(id, 'busy', busy)
  try {
    done(await task())
  } catch (e) {
    result(id, 'err', String(e))
  } finally {
    button.disabled = false
  }
}

export function checkFiles() {
  return run('files', 'Checking every archive and sampling every file…', () => invoke<FileCheck>('check_files'), (c) => {
    const what = `${c.archives} archives${c.files ? `, ${c.files} files, ${c.gb} GB` : ''}`
    if (c.code === 0) result('files', 'ok', `All good: ${what}.`)
    else if (c.damaged.length) result('files', 'err', `${c.damaged.length} damaged — copy these again from your console:`, [el('ul', {}, ...c.damaged.map((d) => el('li', { text: `${d.path}: ${d.why}` })))])
    else result('files', 'warn', `The check ended with code ${c.code} (${what}).`)
  })
}

export function clearCache() {
  return run('cache', 'Deleting the driver’s shader caches…', () => invoke<Freed>('clear_shader_cache'), (f) =>
    result('cache', 'ok', `Freed ${size(f.bytes)}. The driver makes them again when the game needs them; files in use go at the next restart.`))
}

export function nvidiaFix() {
  return run('nvidia', 'Windows asks for administrator rights…', () => invoke<number>('nvidia_fix'), (code) => {
    if (code === 0) result('nvidia', 'ok', 'NVIDIA shader heap set for larp.exe.')
    else if (code === 3) result('nvidia', 'warn', 'Not an NVIDIA card: nothing to do.')
    else if (code === 1223 || code === 2) result('nvidia', 'warn', 'It needs administrator rights: the Windows prompt was cancelled.')
    else result('nvidia', 'err', `It did not work (code ${code}).`)
  })
}

function installXess() {
  return run('xess', 'Downloading Intel XeSS 3.0.2 from Intel and checking it…', () => invoke<string>('install_xess'), () => {
    result('xess', 'ok', 'XeSS 3.0.2 is installed and checked.')
    loadStatus()
  })
}

let release: Release | null = null
export function checkUpdate() {
  return run('update', 'Asking GitHub for the newest version…', () => invoke<Release>('update_check'), (r) => {
    release = r
    if (!r.newer) return result('update', 'ok', `You have the newest version (${version}; GitHub’s latest is ${r.version}).`)
    const go = el('button', { class: 'cta-small inline', text: `Install ${r.version} · ${size(r.size)}` })
    go.onclick = () => installUpdate()
    result('update', 'warn', `Version ${r.version} is out.`, [go])
  })
}

async function installUpdate() {
  if (!release) return
  const r = release
  const bar = el('span', { class: 'bar' }, el('span'))
  result('update', 'busy', `Downloading ${r.version}…`, [bar])
  const timer = window.setInterval(async () => {
    const got = await invoke<number>('update_progress').catch(() => 0)
    ;(bar.firstChild as HTMLElement).style.width = `${Math.min(100, (got / Math.max(1, r.size)) * 100)}%`
  }, 400)
  try {
    const v = await invoke<string>('update_install', { zipUrl: r.zip_url, shaUrl: r.sha_url })
    const restart = el('button', { class: 'cta-small inline', text: 'Restart the app' })
    restart.onclick = () => invoke('restart_app')
    result('update', 'ok', `Updated to ${v || r.version}. Your cache, settings, saves and logs stay.`, [restart])
  } catch (e) {
    result('update', 'err', String(e))
  } finally {
    clearInterval(timer)
  }
}

async function chooseFolder() {
  const dir = await pickFolder({ directory: true, title: 'The game folder (with game_scarlett_master.exe)' }).catch(() => null)
  if (!dir || Array.isArray(dir)) return
  try {
    const set = await invoke<string>('set_game_dir', { path: dir })
    toast(`Game folder: ${set}`)
    loadStatus()
    onChange()
  } catch (e) {
    fail(e)
  }
}

async function loadStatus() {
  const s = await invoke<Status>('tool_status')
  $('#game-dir').textContent = s.game_dir ?? 'Not set yet: choose the folder with game_scarlett_master.exe'
  $('#game-dir').classList.toggle('missing', !s.game_dir)
  $('#b-xess').textContent = s.xess ? 'Installed' : 'Download'
  $<HTMLButtonElement>('#b-xess').disabled = s.xess
  $('#mfg-state').textContent = s.mfg ? 'MFG Unlocker installed: DLSS frame generation on RTX 20/30.' : 'MFG Unlocker: downloaded by itself at the first start on an RTX card.'
}

type Opt = { key: string; title: string; about: string; values: [string, string][] }
const OPTIONS: Opt[] = [
  { key: 'game_language', title: 'Game language', about: 'Subtitles and menus, where the game has them', values: [['en-US', 'English'], ['pl-PL', 'Polski'], ['system', 'As Windows']] },
  { key: 'console', title: 'Console profile', about: 'Series S is tested on 6 GB cards; Series X gives the game more memory', values: [['series-s', 'Series S'], ['series-x', 'Series X']] },
  { key: 'stream_budget', title: 'Streaming budget', about: 'Auto: 1700 MB on cards up to 6 GB, the game’s own on bigger ones', values: [['auto', 'Auto'], ['default', 'Game'], ['1200', '1200'], ['1700', '1700'], ['2200', '2200']] },
  { key: 'pipeline_workers', title: 'Compile workers', about: 'Auto: 8 with 16 GB RAM, 12 with more', values: [['auto', 'Auto'], ['4', '4'], ['6', '6'], ['8', '8'], ['12', '12']] },
  { key: 'check_updates', title: 'Check for updates', about: 'Ask GitHub at every start', values: [['yes', 'Yes'], ['no', 'No']] },
]

function renderOptions() {
  $('#app-options').replaceChildren(
    ...OPTIONS.map((o) => {
      const value = opts[o.key] ?? o.values[0][0]
      const seg = el('div', { class: 'seg', role: 'group', 'aria-label': o.title }, el('span', { class: 'thumb' }),
        ...o.values.map(([v, label]) => el('button', { class: /^\d+$/.test(v) ? 'mono' : '', 'aria-pressed': String(v === value), onclick: async () => {
          try {
            await invoke('set_options', { changes: { [o.key]: v } })
            opts[o.key] = v
            renderOptions()
            onChange()
            toast(`${o.title}: saved · applies at the next start`)
          } catch (e) {
            fail(e)
          }
        } }, label)))
      return el('div', { class: 'setting' }, el('div', { class: 'what' }, el('b', { text: o.title }), el('span', { text: o.about })), seg)
    }),
  )
  requestAnimationFrame(() => document.querySelectorAll<HTMLElement>('#app-options .seg').forEach((s) => placeThumb(s, s.querySelector('button[aria-pressed="true"]'))))
}

export async function loadSettings(appVersion: string, changed: () => void) {
  version = appVersion
  onChange = changed
  $('#app-version').textContent = `This version: ${appVersion}`
  opts = await invoke<Record<string, string>>('options').catch(() => ({}))
  renderOptions()
  loadStatus()
}

$('#b-files').onclick = () => checkFiles()
$('#b-cache').onclick = () => clearCache()
$('#b-nvidia').onclick = () => nvidiaFix()
$('#b-xess').onclick = () => installXess()
$('#b-update').onclick = () => checkUpdate()
$('#b-folder').onclick = () => chooseFolder()
