// Controls: the keys and mouse buttons of engine\bindings.ini, each set by pressing it.
import { invoke } from '@tauri-apps/api/core'
import { $, el, fail, toast } from './ui'

type Action = { key: string; label: string; about: string; def: string }
// The engine's own list (crates/larp-hle/src/modules/gameinput/mnk.rs, ControlMeta), in its order.
const GROUPS: [string, Action[]][] = [
  ['On foot', [
    { key: 'MoveUp', label: 'Move / Gas', about: 'Forward on foot, accelerate in vehicles', def: 'W' },
    { key: 'MoveDown', label: 'Back / Brake', about: 'Backward on foot, brake or reverse', def: 'S' },
    { key: 'MoveLeft', label: 'Strafe / Steer left', about: 'Left stick left', def: 'A' },
    { key: 'MoveRight', label: 'Strafe / Steer right', about: 'Left stick right', def: 'D' },
    { key: 'Sprint', label: 'Sprint', about: 'While moving on foot or swimming', def: 'Shift' },
    { key: 'RT', label: 'Shoot', about: 'Right trigger; throttle up in aircraft', def: 'Mouse1' },
    { key: 'LT', label: 'Aim', about: 'Left trigger; throttle down in aircraft', def: 'Mouse2' },
    { key: 'B', label: 'Reload / Cancel', about: 'Xbox B', def: 'R, Backspace' },
    { key: 'X', label: 'Jump / Melee', about: 'Xbox X: jump, climb, boat jump', def: 'Space, X' },
    { key: 'Y', label: 'Enter / Exit vehicle', about: 'Xbox Y', def: 'F' },
    { key: 'LB', label: 'Weapon wheel', about: 'Left bumper', def: 'Tab' },
    { key: 'RB', label: 'Cover / Car fire', about: 'Right bumper', def: 'Q, Mouse5' },
    { key: 'LS', label: 'Crouch / Horn', about: 'Left stick click', def: 'Ctrl' },
    { key: 'RS', label: 'Look behind', about: 'Right stick click', def: 'C, Mouse3' },
    { key: 'Focus', label: 'Focus / Special', about: 'Both sticks at once', def: 'CapsLock, Mouse4' },
    { key: 'QuickThrow', label: 'Quick throw / Detonate', about: 'While aiming', def: 'G' },
    { key: 'SwitchShoulder', label: 'Switch shoulder', about: 'Camera side while aiming', def: 'X' },
    { key: 'Dive', label: 'Swim dive', about: 'Under water', def: 'Ctrl' },
  ]],
  ['Vehicles', [
    { key: 'Handbrake', label: 'Handbrake', about: 'Land vehicles, with keyboard driving', def: 'Space' },
    { key: 'Headlights', label: 'Headlights', about: 'Without ducking', def: 'H' },
    { key: 'VehicleAim', label: 'Drive-by aim', about: 'Without braking', def: 'Mouse2' },
    { key: 'AircraftYawLeft', label: 'Aircraft yaw left', about: 'With keyboard driving', def: 'Q' },
    { key: 'AircraftYawRight', label: 'Aircraft yaw right', about: 'With keyboard driving', def: 'E' },
  ]],
  ['Menus and pad buttons', [
    { key: 'A', label: 'Confirm / Jog', about: 'Xbox A', def: 'Enter' },
    { key: 'Menu', label: 'Pause / Menu', about: 'Start', def: 'Esc' },
    { key: 'View', label: 'Camera / Map', about: 'View button', def: 'V' },
    { key: 'DpadUp', label: 'D-pad up (phone)', about: 'D-pad up', def: 'Up' },
    { key: 'DpadDown', label: 'D-pad down', about: 'Quick navigation', def: 'Down' },
    { key: 'DpadLeft', label: 'D-pad left', about: 'Vehicle menu', def: 'Left' },
    { key: 'DpadRight', label: 'D-pad right / Interact', about: 'Context interact', def: 'E, Right' },
  ]],
  ['Minigames', [
    { key: 'RightStickMouse', label: 'Mouse as right stick', about: 'Hold: hotwiring, lockpicking, fishing', def: 'Alt' },
    { key: 'LookUp', label: 'Right stick up', about: 'Keyboard fallback', def: 'I' },
    { key: 'LookDown', label: 'Right stick down', about: 'Keyboard fallback', def: 'K' },
    { key: 'LookLeft', label: 'Right stick left', about: 'Keyboard fallback', def: 'J' },
    { key: 'LookRight', label: 'Right stick right', about: 'Keyboard fallback', def: 'L' },
  ]],
]

// Browser key codes to the engine's names (vk_name in mnk.rs).
const CODES: Record<string, string> = {
  ShiftLeft: 'Shift', ShiftRight: 'Shift', ControlLeft: 'Ctrl', ControlRight: 'Ctrl', AltLeft: 'Alt', AltRight: 'Alt',
  Space: 'Space', Enter: 'Enter', NumpadEnter: 'Enter', Escape: 'Esc', Tab: 'Tab', Backspace: 'Backspace', CapsLock: 'CapsLock',
  ArrowUp: 'Up', ArrowDown: 'Down', ArrowLeft: 'Left', ArrowRight: 'Right', PageUp: 'PageUp', PageDown: 'PageDown', End: 'End',
  Home: 'Home', Insert: 'Insert', Delete: 'Delete', Semicolon: 'Semicolon', Equal: 'Equals', Comma: 'Comma', Minus: 'Minus',
  Period: 'Period', Slash: 'Slash', Backquote: 'Grave', BracketLeft: 'LBracket', Backslash: 'Backslash', BracketRight: 'RBracket', Quote: 'Quote',
}
function keyName(e: KeyboardEvent): string | null {
  if (/^Key[A-Z]$/.test(e.code)) return e.code.slice(3)
  if (/^Digit\d$/.test(e.code)) return e.code.slice(5)
  if (/^Numpad\d$/.test(e.code)) return `Num${e.code.slice(6)}`
  if (/^F([1-9]|1[0-2])$/.test(e.code)) return e.code
  return CODES[e.code] ?? null
}
const MOUSE = ['Mouse1', 'Mouse3', 'Mouse2', 'Mouse4', 'Mouse5']

let binds: Record<string, string> = {}
let filter = ''

const list = (v: string) => v.split(',').map((s) => s.trim()).filter(Boolean)

async function save(action: Action, keys: string[]) {
  const value = keys.join(', ')
  try {
    await invoke('set_bindings', { changes: { [action.key]: value } })
    binds[action.key.toLowerCase()] = value
    render()
    toast(`${action.label}: ${value || 'no key'} · the game reloads it while playing`)
  } catch (e) {
    fail(e)
  }
}

/** Waits for one key, mouse button or wheel turn; Esc cancels. */
function capture(button: HTMLElement, done: (name: string | null) => void) {
  button.textContent = 'Press a key…'
  button.classList.add('listening')
  const finish = (name: string | null) => {
    window.removeEventListener('keydown', onKey, true)
    window.removeEventListener('mousedown', onMouse, true)
    window.removeEventListener('wheel', onWheel, true)
    window.removeEventListener('contextmenu', stop, true)
    setTimeout(() => done(name), 0)
  }
  const stop = (e: Event) => e.preventDefault()
  const onKey = (e: KeyboardEvent) => {
    e.preventDefault()
    e.stopPropagation()
    finish(e.code === 'Escape' && !e.shiftKey ? null : keyName(e))
  }
  const onMouse = (e: MouseEvent) => {
    e.preventDefault()
    e.stopPropagation()
    finish(MOUSE[e.button] ?? null)
  }
  const onWheel = (e: WheelEvent) => {
    e.preventDefault()
    finish(e.deltaY < 0 ? 'WheelUp' : 'WheelDown')
  }
  window.addEventListener('keydown', onKey, true)
  window.addEventListener('mousedown', onMouse, true)
  window.addEventListener('wheel', onWheel, { capture: true, passive: false })
  window.addEventListener('contextmenu', stop, true)
}

function row(a: Action) {
  const keys = list(binds[a.key.toLowerCase()] ?? a.def)
  const changed = keys.join(', ') !== a.def
  const caps = keys.map((k) =>
    el('button', { class: 'keycap', title: `Remove ${k}`, 'aria-label': `Remove ${k} from ${a.label}`, onclick: () => save(a, keys.filter((x) => x !== k)) }, k),
  )
  const add = el('button', { class: 'keycap add', 'aria-label': `Add a key to ${a.label}` }, '+')
  add.onclick = () => capture(add, (name) => (name && !keys.includes(name) ? save(a, [...keys, name]) : render()))
  return el('div', { class: 'bind' },
    el('div', { class: 'what' }, el('b', { text: a.label }), el('span', { text: a.about })),
    el('div', { class: 'caps' }, ...caps, add),
    el('button', { class: 'reset', disabled: !changed, title: `Default: ${a.def}`, onclick: () => save(a, list(a.def)) }, 'Default'),
  )
}

function render() {
  const f = filter.toLowerCase()
  $('#binds').replaceChildren(
    ...GROUPS.map(([title, actions]) => {
      const shown = actions.filter((a) => !f || `${a.label} ${a.about} ${binds[a.key.toLowerCase()] ?? a.def}`.toLowerCase().includes(f))
      if (!shown.length) return el('span')
      return el('section', { class: 'bind-group' }, el('h2', { text: title }), el('div', { class: 'rows' }, ...shown.map(row)))
    }),
  )
  const aim = binds['nativeaim'] ?? '1'
  $('#aim-note').textContent = aim === '0' ? 'Mouse aiming goes through the right stick (NativeAim = 0).' : `Mouse aiming is 1:1 (NativeAim = 1), sensitivity ${binds['aimsensitivity'] ?? '0.0015'}.`
}

export async function loadControls() {
  binds = await invoke<Record<string, string>>('bindings').catch(() => ({}))
  render()
}

$<HTMLInputElement>('#bind-search').oninput = (e) => {
  filter = (e.target as HTMLInputElement).value
  render()
}
