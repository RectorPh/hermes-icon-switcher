// Icon switcher (Windows): pick the icon of the Hermes app from inside Hermes.
// The page only writes request.json into this plugin's data folder. The background watcher
// (%LOCALAPPDATA%\HermesIconSwitcher\HermesIcon.ps1) sets the icon and answers in status.json.
// Open: Ctrl+K -> "icon", or Settings -> Icon.
import { useEffect, useRef, useState } from 'react'
import { jsx, jsxs } from 'react/jsx-runtime'
import { Button, host, PALETTE_AREA, ROUTES_AREA } from '@hermes/plugin-sdk'

const ROUTE = '/icon-switcher'
const SIZE = 256
const TEXT = {
  used: 'Đã đổi icon.',
  reset: 'Đã về icon gốc của Hermes.',
  deleted: 'Đã xoá icon.',
  'not-found': 'Không tìm thấy icon này trong thư viện.',
  'bad-image': 'Không đọc được ảnh này. Thử PNG hoặc JPG khác.',
  failed: 'Đổi icon bị lỗi. Xem %LOCALAPPDATA%\\HermesIconSwitcher\\watcher.log.'
}

let files = null
const notify = (kind, message) => host.notify?.({ kind, message })
const sleep = ms => new Promise(r => setTimeout(r, ms))

async function readStatus() {
  const r = await files.readText('data', 'status.json')
  if (!r.ok) return null
  try {
    return JSON.parse(r.text)
  } catch {
    return null
  }
}

async function readLibrary() {
  const r = await files.list('data', '')
  if (!r.ok) return []
  const names = r.entries.map(e => /^lib-(.+)\.png$/.exec(e.name)?.[1]).filter(Boolean).sort()
  const urls = await Promise.all(names.map(n => files.readDataUrl('data', `lib-${n}.png`)))
  return names.map((name, i) => ({ name, url: urls[i].ok ? urls[i].url : null })).filter(it => it.url)
}

const slug = s =>
  String(s || '')
    .toLowerCase()
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .replace(/đ/g, 'd')
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 36)
    .replace(/-+$/, '')

// Centre square crop with rounded corners, like the bundled icons.
function toPng(file) {
  return new Promise((resolve, reject) => {
    const url = URL.createObjectURL(file)
    const img = new Image()
    img.onerror = () => {
      URL.revokeObjectURL(url)
      reject(new Error(TEXT['bad-image']))
    }
    img.onload = () => {
      const c = document.createElement('canvas')
      c.width = SIZE
      c.height = SIZE
      const g = c.getContext('2d')
      g.imageSmoothingQuality = 'high'
      g.beginPath()
      g.roundRect(0, 0, SIZE, SIZE, SIZE * 0.2237)
      g.clip()
      const s = Math.min(img.naturalWidth, img.naturalHeight)
      g.drawImage(img, (img.naturalWidth - s) / 2, (img.naturalHeight - s) / 2, s, s, 0, 0, SIZE, SIZE)
      URL.revokeObjectURL(url)
      resolve(c.toDataURL('image/png'))
    }
    img.src = url
  })
}

const muted = { color: 'var(--ui-text-tertiary)', fontSize: 12 }

function IconPage() {
  const [status, setStatus] = useState(undefined) // undefined: loading, null: watcher missing
  const [library, setLibrary] = useState([])
  const [busy, setBusy] = useState(false)
  const fileRef = useRef(null)

  const refresh = async () => {
    setStatus(await readStatus())
    setLibrary(await readLibrary())
  }
  useEffect(() => {
    refresh()
  }, [])

  const send = async req => {
    setBusy(true)
    try {
      const id = `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`
      const w = await files.writeText('data', 'request.json', JSON.stringify({ id, ...req }))
      if (!w.ok) return notify('error', w.message || 'Không ghi được yêu cầu.')
      for (let i = 0; i < 40; i++) {
        await sleep(300)
        const s = await readStatus()
        if (s?.id !== id) continue
        notify(s.ok ? 'success' : 'error', TEXT[s.code] || `Lỗi: ${s.code}`)
        return await refresh()
      }
      notify('error', 'Phần chạy nền không trả lời. Đăng xuất Windows rồi đăng nhập lại, hoặc chạy lại install.ps1.')
    } finally {
      setBusy(false)
    }
  }

  const pickFile = async file => {
    if (!file) return
    try {
      const name = `my-${slug(file.name.replace(/\.[^.]+$/, '')) || 'icon'}`
      await send({ action: 'add', name, png: await toPng(file) })
    } catch (e) {
      notify('error', String(e?.message || e))
    }
  }

  const custom = status?.mode === 'custom'
  const current = custom ? library.find(it => it.name === status.current) : null
  const groups = []
  for (const it of library) {
    const mine = it.name.startsWith('my-')
    const key = mine ? 'của tôi' : it.name.split('-')[0]
    let g = groups.find(x => x.key === key)
    if (!g) groups.push((g = { key, mine, items: [] }))
    g.items.push({ ...it, label: mine ? it.name.slice(3) : it.name.split('-').slice(1).join('-') || it.name })
  }
  groups.sort((a, b) => Number(b.mine) - Number(a.mine))

  const tile = it => {
    const on = custom && status.current === it.name
    return jsxs(
      'button',
      {
        type: 'button',
        title: it.name,
        'data-icon': it.name,
        'aria-pressed': on,
        disabled: busy || !status,
        onClick: () => send({ action: 'use', name: it.name }),
        style: {
          display: 'flex',
          flexDirection: 'column',
          alignItems: 'center',
          gap: 4,
          width: 92,
          padding: 6,
          borderRadius: 8,
          cursor: busy ? 'progress' : 'pointer',
          background: on ? 'var(--ui-bg-tertiary)' : 'transparent',
          border: `1px solid ${on ? 'var(--ui-accent)' : 'transparent'}`
        },
        children: [
          jsx('img', { src: it.url, alt: '', width: 72, height: 72, draggable: false, style: { display: 'block' } }),
          jsx('span', {
            style: {
              fontSize: 11,
              maxWidth: 80,
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
              color: on ? 'var(--ui-accent)' : 'var(--ui-text-secondary)'
            },
            children: it.label
          })
        ]
      },
      it.name
    )
  }

  return jsx('div', {
    style: { height: '100%', overflow: 'auto' },
    children: jsxs('div', {
      style: { maxWidth: 820, margin: '0 auto', padding: '28px 28px 48px', color: 'var(--ui-text-primary)' },
      children: [
        jsx('div', { style: { fontSize: 18, fontWeight: 600 }, children: 'Icon của Hermes' }),
        jsx('div', {
          style: { ...muted, marginTop: 4 },
          children: 'Bấm một icon để dùng ngay trên taskbar và shortcut ngoài Desktop. Icon trong Start menu giữ nguyên.'
        }),
        status === null &&
          jsx('div', {
            style: { marginTop: 14, padding: 10, border: '1px solid var(--ui-stroke-secondary)', borderRadius: 6, fontSize: 12 },
            children: 'Chưa thấy phần chạy nền, nên chưa đổi được icon. Chạy lại install.ps1 của hermes-icon-switcher.'
          }),
        jsxs('div', {
          style: { display: 'flex', alignItems: 'center', gap: 18, margin: '20px 0' },
          children: [
            current
              ? jsx('img', { src: current.url, alt: '', width: 96, height: 96, draggable: false })
              : jsx('div', {
                  style: {
                    width: 96,
                    height: 96,
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                    borderRadius: 22,
                    border: '1px dashed var(--ui-stroke-secondary)',
                    ...muted
                  },
                  children: 'icon gốc'
                }),
            jsxs('div', {
              style: { display: 'flex', flexDirection: 'column', gap: 8 },
              children: [
                jsx('div', { style: { fontSize: 13 }, children: custom ? `Đang dùng: ${status.current}` : 'Đang dùng icon gốc của Hermes' }),
                jsxs('div', {
                  style: { display: 'flex', gap: 8 },
                  children: [
                    jsx(Button, {
                      size: 'sm',
                      variant: 'outline',
                      disabled: busy || !status,
                      onClick: () => fileRef.current?.click(),
                      children: 'Chọn ảnh từ máy…'
                    }),
                    custom &&
                      jsx(Button, {
                        size: 'sm',
                        variant: 'ghost',
                        disabled: busy,
                        onClick: () => send({ action: 'reset' }),
                        children: 'Về icon gốc'
                      }),
                    custom &&
                      status.current.startsWith('my-') &&
                      jsx(Button, {
                        size: 'sm',
                        variant: 'ghost',
                        disabled: busy,
                        onClick: () =>
                          window.confirm(`Xoá "${status.current.slice(3)}" khỏi thư viện?`) &&
                          send({ action: 'delete', name: status.current }),
                        children: 'Xoá icon này'
                      })
                  ]
                }),
                jsx('input', {
                  ref: fileRef,
                  type: 'file',
                  accept: 'image/png,image/jpeg,image/webp',
                  style: { display: 'none' },
                  onChange: e => {
                    pickFile(e.target.files?.[0])
                    e.target.value = ''
                  }
                })
              ]
            })
          ]
        }),
        ...groups.map(g =>
          jsxs(
            'div',
            {
              style: { marginBottom: 14 },
              children: [
                jsx('div', { style: { ...muted, marginBottom: 4 }, children: g.key[0].toUpperCase() + g.key.slice(1) }),
                jsx('div', { style: { display: 'flex', flexWrap: 'wrap', gap: 8 }, children: g.items.map(tile) })
              ]
            },
            g.key
          )
        )
      ]
    })
  })
}

export default {
  id: 'icon-switcher',
  name: 'Icon switcher',
  description: 'Change the Hermes app icon on the Windows taskbar and Desktop shortcut.',
  register(ctx) {
    files = ctx.files
    ctx.register({ id: 'page', area: ROUTES_AREA, data: { path: ROUTE }, render: () => jsx(IconPage, {}) })
    ctx.register({
      id: 'open',
      area: PALETTE_AREA,
      data: {
        id: 'icon-switcher.open',
        label: 'Đổi icon Hermes…',
        keywords: ['icon', 'taskbar', 'doi icon', 'logo'],
        run: () => host.navigate(ROUTE)
      }
    })
    ctx.registerSettingsPage?.({ id: 'icon-switcher', title: 'Icon', icon: 'file-media', order: 5, render: () => jsx(IconPage, {}) })
  }
}
