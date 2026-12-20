// Saves: what is in data\7952987A\saves, backups of it, and putting a backup back.
import { invoke } from '@tauri-apps/api/core'
import { $, el, fail, size, stamp, toast, when } from './ui'

type Entry = { name: string; bytes: number; modified: number }
type Saves = { saves: Entry[]; backups: Entry[] }

let confirmFor = ''

async function render() {
  const s = await invoke<Saves>('saves').catch(() => ({ saves: [], backups: [] }) as Saves)
  const total = s.saves.reduce((n, e) => n + e.bytes, 0)
  $('#saves-now').replaceChildren(
    el('div', { class: 'stat' }, el('b', { text: String(s.saves.length) }), el('span', { text: s.saves.length === 1 ? 'profile folder' : 'profile folders' })),
    el('div', { class: 'stat' }, el('b', { text: total ? size(total) : '–' }), el('span', { text: 'on disk' })),
    el('div', { class: 'stat' }, el('b', { text: s.saves[0] ? when(s.saves[0].modified) : '–' }), el('span', { text: 'last saved' })),
  )
  $('#backups').replaceChildren(
    ...(s.backups.length
      ? s.backups.map((b) => {
          const asking = confirmFor === b.name
          const restore = el('button', { class: asking ? 'danger' : 'ghost small', text: asking ? 'Replace my saves' : 'Restore' })
          restore.onclick = async () => {
            if (!asking) {
              confirmFor = b.name
              return render()
            }
            confirmFor = ''
            try {
              const kept = await invoke<string>('restore_saves', { name: b.name, stamp: stamp() })
              toast(kept ? `Restored. Your saves before it are in ${kept}` : 'Restored')
            } catch (e) {
              fail(e)
            }
            render()
          }
          return el('div', { class: 'backup' },
            el('div', { class: 'what' }, el('b', { text: b.name.replace(/^saves-/, '') }), el('span', { text: `${when(b.modified)} · ${size(b.bytes)}${asking ? ' · your current saves are backed up first' : ''}` })),
            restore,
          )
        })
      : [el('div', { class: 'empty', text: 'No backups yet.' })]),
  )
}

$('#backup-now').onclick = async () => {
  try {
    const name = await invoke<string>('backup_saves', { stamp: stamp() })
    toast(`Backed up as ${name}`)
    render()
  } catch (e) {
    fail(e)
  }
}

export const loadSaves = render
