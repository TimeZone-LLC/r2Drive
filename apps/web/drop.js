// Capture entries during the drop event. Browsers clear the DataTransfer
// store as soon as the event handler returns.
export function droppedEntries(transfer) {
  const items = Array.from(transfer.items || []).filter(item => item.kind === 'file')
  if (!items.length) return Array.from(transfer.files)
  return items.map(item => item.webkitGetAsEntry?.() || item.getAsFile())
}

export async function* walkEntries(entries, prefix = '') {
  for (const entry of entries) {
    if (!entry || !entry.name || ['.', '..'].includes(entry.name) || /[/\\\x00-\x1f]/.test(entry.name)) {
      throw Error('Invalid file name')
    }
    const path = prefix + entry.name
    if (entry.isDirectory) {
      const reader = entry.createReader()
      let empty = true
      while (true) {
        const batch = await new Promise((resolve, reject) => reader.readEntries(resolve, reject))
        if (!batch.length) break
        empty = false
        yield* walkEntries(batch, path + '/')
      }
      if (empty) yield {path: path + '/', file: new Blob([])}
    } else {
      const file = entry.isFile
        ? await new Promise((resolve, reject) => entry.file(resolve, reject))
        : entry
      yield {path, file}
    }
  }
}

let pending
export function takeDrop() {
  if (!pending) throw Error('No active drop')
  const entries = pending
  pending = undefined
  return entries
}

export function installDrops() {
  let active
  function highlight(target) {
    if (active === target) return
    active?.classList.remove('drop-active')
    active = target
    active?.classList.add('drop-active')
  }
  function target(event) {
    if (!event.dataTransfer?.types.includes('Files')) return
    event.preventDefault()
    return event.target.closest?.('[data-drop-path]')
  }
  document.addEventListener('dragover', event => {
    const area = target(event)
    highlight(area)
    if (area) event.dataTransfer.dropEffect = 'copy'
  })
  document.addEventListener('dragleave', event => {
    if (!event.relatedTarget) highlight()
  })
  document.addEventListener('dragend', () => highlight())
  document.addEventListener('drop', event => {
    const area = target(event)
    highlight()
    if (!area) return
    try {
      pending = droppedEntries(event.dataTransfer)
      if (pending.length) window.onDriveDrop(area.dataset.dropPath)
    } finally {
      pending = undefined
    }
  })
}
