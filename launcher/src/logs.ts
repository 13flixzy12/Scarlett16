// Logs: how the last run ended (the launcher's exit-code advice), this PC's check, and the saved logs.
import { invoke } from '@tauri-apps/api/core'
import { $, el, fail, size, toast, when } from './ui'

type Exit = { when: string; code: number; hex: string; offset: string | null }
type Entry = { name: string; bytes: number; modified: number }
type LogView = { lines: string[]; warnings: number; errors: number }
type Pc = { pagefile_auto: boolean | null; pagefile_mb: number | null; package_free_gb: number | null; game_free_gb: number | null }
type Hw = { gpu: string; vram_gb: number | null; driver: string | null; cpu: string; ram_gb: number | null }

const TESTED_DRIVER = 610.88

// The launcher's advice for each exit (Get-ExitReport in bin\scarlett16.ps1).
export function advice(x: Exit): { state: 'ok' | 'err' | 'warn'; text: string; hint?: string } {
  switch (x.hex) {
    case '0x00000000': return { state: 'ok', text: 'The game closed normally.' }
    case '0x0000004F': return { state: 'err', text: 'Damaged game archives: the game was not started.', hint: 'Run Check files from Play.' }
    case '0x887A0005': return { state: 'err', text: 'GPU device removed.', hint: 'Use the NVIDIA fix from Play.' }
    case '0x0000004E': return { state: 'err', text: 'Unsupported card: the game needs a GTX 16xx or RTX card.' }
    case '0x80000003': {
      const o = x.offset ?? ''
      const hint = ['0x1ce6e13', '0x29defb1'].includes(o) ? 'A zero-filled or truncated .rpf: Check files names it.'
        : ['0x2237178', '0x2237320'].includes(o) ? 'appdata0.rpf could not be mounted: missing, renamed, or the exe is not next to the .rpf files.'
        : 'Look the offset up in docs/troubleshooting-and-crashes.md on GitHub.'
      return { state: 'err', text: `The game stopped on an internal assert${o ? ` at +${o}` : ''}.`, hint }
    }
    default: return { state: 'warn', text: 'The game closed with an error; the log has the details.' }
  }
}

let current = ''
let problems = true
let reportText = ''

async function showLog(name: string) {
  current = name
  try {
    const v = await invoke<LogView>('read_log', { name, problems })
    $('#log-counts').textContent = `${v.errors} errors · ${v.warnings} warnings`
    const pre = $('#log-text')
    pre.replaceChildren(...v.lines.map((l) => el('div', { class: l.includes(' ERROR ') ? 'e' : l.includes(' WARN ') ? 'w' : '' }, l)))
    if (!v.lines.length) pre.append(el('div', { text: problems ? 'No warnings or errors in this log.' : 'Empty log.' }))
    pre.scrollTop = pre.scrollHeight
  } catch (e) {
    fail(e)
  }
  document.querySelectorAll<HTMLElement>('#log-list button').forEach((b) => b.setAttribute('aria-current', String(b.dataset.name === name)))
}

export async function loadLogs(hw: Hw) {
  const [x, pc, logs] = await Promise.all([
    invoke<Exit | null>('last_exit').catch(() => null),
    invoke<Pc>('pc_check').catch(() => ({}) as Pc),
    invoke<Entry[]>('logs').catch(() => []),
  ])
  const card = $('#exit-card')
  if (x) {
    const a = advice(x)
    card.className = `card exit ${a.state}`
    card.replaceChildren(
      el('div', { class: 'top' }, el('span', { text: `Last run · ${x.when}` }), el('span', { class: 'code', text: `${x.code} (${x.hex})` })),
      el('b', { text: a.text }),
      a.hint ? el("span", { class: "hint", text: a.hint }) : "",
    )
  } else card.replaceChildren(el('b', { text: 'No game run yet.' }))

  const driver = hw.driver ? Number(hw.driver) : null
  const together = Math.round((hw.ram_gb ?? 0) + (pc.pagefile_mb ?? 0) / 1024)
  const checks: [string, string, 'ok' | 'warn' | 'err'][] = [
    ['Card', `${hw.gpu || 'not found'}${hw.vram_gb ? ` · ${hw.vram_gb} GB` : ''}`, /RTX|GTX 16/.test(hw.gpu) ? 'ok' : hw.gpu ? 'warn' : 'err'],
    ['Driver', driver ? `${hw.driver}${driver < TESTED_DRIVER ? ` (older than the tested ${TESTED_DRIVER})` : ''}` : 'not an NVIDIA driver', driver && driver >= TESTED_DRIVER ? 'ok' : 'warn'],
    ['Memory', hw.ram_gb ? `${hw.ram_gb} GB RAM${hw.ram_gb < 15 ? ' (16 GB is the tested size)' : ''}` : 'unknown', hw.ram_gb && hw.ram_gb >= 15 ? 'ok' : 'warn'],
    ['Page file', `${Math.round((pc.pagefile_mb ?? 0) / 1024)} GB${pc.pagefile_auto ? ' (by Windows)' : ''} · ${together} GB with RAM, 32 advised`, together >= 32 ? 'ok' : 'warn'],
    ['Package drive', pc.package_free_gb != null ? `${pc.package_free_gb} GB free` : 'unknown', (pc.package_free_gb ?? 0) >= 10 ? 'ok' : 'warn'],
    ['Game drive', pc.game_free_gb != null ? `${pc.game_free_gb} GB free` : 'no game folder yet', pc.game_free_gb != null ? 'ok' : 'warn'],
  ]
  $('#pc-checks').replaceChildren(...checks.map(([k, v, s]) => el('div', { class: `check ${s}` }, el('i'), el('span', { text: k }), el('b', { text: v }))))

  reportText = [
    `Scarlett16 report`,
    x ? `Last run: ${x.when}, exit ${x.code} (${x.hex})${x.offset ? `, offset +${x.offset}` : ''}` : 'No run yet',
    ...checks.map(([k, v]) => `${k}: ${v}`),
    `CPU: ${hw.cpu}`,
    logs[0] ? `Newest log: logs\\old\\${logs[0].name}` : '',
  ].filter(Boolean).join('\n')

  $('#log-list').replaceChildren(
    ...logs.slice(0, 12).map((l) => el('button', { 'data-name': l.name, onclick: () => showLog(l.name) }, el('b', { text: when(l.modified) }), el('span', { text: size(l.bytes) }))),
  )
  if (logs[0]) showLog(current && logs.some((l) => l.name === current) ? current : logs[0].name)
}

$('#log-problems').onclick = (e) => {
  problems = !problems
  ;(e.currentTarget as HTMLElement).textContent = problems ? 'Show everything' : 'Only problems'
  if (current) showLog(current)
}
$('#copy-report').onclick = () => navigator.clipboard.writeText(reportText).then(() => toast('Report copied: paste it into a GitHub issue with the log'), fail)
