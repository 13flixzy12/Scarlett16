// Small DOM helpers the pages share.

export const $ = <T extends HTMLElement = HTMLElement>(sel: string) => document.querySelector(sel) as T
export const $$ = <T extends HTMLElement = HTMLElement>(sel: string) => [...document.querySelectorAll(sel)] as T[]

type Props = Record<string, unknown> & { class?: string; text?: string }

/** An element with its properties (`class`, `text`, attributes, `onclick`…) and children. */
export function el<K extends keyof HTMLElementTagNameMap>(tag: K, props: Props = {}, ...children: (Node | string | null | false)[]) {
  const e = document.createElement(tag)
  for (const [k, v] of Object.entries(props)) {
    if (v === undefined || v === null || v === false) continue
    if (k === 'class') e.className = String(v)
    else if (k === 'text') e.textContent = String(v)
    else if (k.startsWith('on') && typeof v === 'function') (e as unknown as Record<string, unknown>)[k] = v
    else if (k in e && typeof v !== 'string') (e as unknown as Record<string, unknown>)[k] = v
    else e.setAttribute(k, v === true ? '' : String(v))
  }
  for (const c of children) if (c !== null && c !== false) e.append(c)
  return e
}

let toastTimer = 0
export function toast(text: string) {
  const t = $('#toast')
  t.textContent = text
  t.classList.add('on')
  clearTimeout(toastTimer)
  toastTimer = window.setTimeout(() => t.classList.remove('on'), 2600)
}
export const fail = (e: unknown) => toast(String(e))

/** A local-time stamp for file names: 20261220-213000. */
export function stamp() {
  const d = new Date()
  const p = (n: number) => String(n).padStart(2, '0')
  return `${d.getFullYear()}${p(d.getMonth() + 1)}${p(d.getDate())}-${p(d.getHours())}${p(d.getMinutes())}${p(d.getSeconds())}`
}

export const size = (bytes: number) => (bytes >= 1 << 20 ? `${(bytes / (1 << 20)).toFixed(1)} MB` : `${Math.max(1, Math.round(bytes / 1024))} KB`)
export const when = (secs: number) => new Date(secs * 1000).toLocaleString('en-GB', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' })

/** Moves a group's highlight under its chosen button. */
export function placeThumb(group: HTMLElement, on: HTMLElement | null) {
  const thumb = group.querySelector<HTMLElement>(':scope > .thumb')
  if (!thumb) return
  thumb.style.opacity = on ? '1' : '0'
  if (!on) return
  thumb.style.left = `${on.offsetLeft}px`
  thumb.style.width = `${on.offsetWidth}px`
}
